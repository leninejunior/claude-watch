#!/usr/bin/env bash
# external-watcher.sh — Monitora o filesystem do projeto e emite eventos pra
# qualquer mudança não originada do Claude Code. Cobre Codex CLI, Cursor,
# Windsurf, Antigravity, edição manual no editor, etc.
#
# Uso: external-watcher.sh <project_dir> <project_key>
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

PROJECT_DIR="${1:?project_dir requerido}"
KEY="${2:?project_key requerido}"

# Resolve symlinks (no macOS /tmp é symlink pra /private/tmp e fswatch retorna o real path)
PROJECT_DIR_REAL=$(cd "$PROJECT_DIR" && pwd -P)

LOG_DIR="${CLAUDE_WATCH_DIR:-$HOME/.claude/watch-logs}"
PROJ="$LOG_DIR/$KEY"
TOUCHED="$PROJ/touched.log"
DIFFS="$PROJ/diffs.log"
STATS="$PROJ/stats.json"
RECENT="$PROJ/recent-files.txt"   # populado pelo Claude hook pra dedup

mkdir -p "$PROJ"
touch "$TOUCHED" "$DIFFS" "$RECENT"

# Cores ANSI (ecoam ao gravar — bat/delta interpretam)
C_RESET='\033[0m'
C_DIM='\033[2m'
C_BOLD='\033[1m'
C_BLUE='\033[1;38;5;75m'   # azul claro pra distinguir de eventos Claude

# Janela de dedup: se Claude marcou esse arquivo nos últimos N segundos, skip.
DEDUP_WINDOW=3

# Verifica se o arquivo foi tocado pelo Claude recentemente
was_recent_claude_touch() {
  local file="$1"
  [ -s "$RECENT" ] || return 1
  local now
  now=$(date +%s)
  # formato: <epoch>|<abs_path>
  awk -F'|' -v file="$file" -v now="$now" -v win="$DEDUP_WINDOW" '
    $2 == file && (now - $1) <= win { found=1; exit }
    END { exit !found }
  ' "$RECENT"
}

# Atualiza stats
update_stats() {
  local tmp="$STATS.tmp.$$"
  if [ -s "$STATS" ]; then
    jq --arg ts "$(date +%s)" '
      .events += 1
      | .by_tool["External"] = ((.by_tool["External"] // 0) + 1)
      | .last_event = ($ts | tonumber)
    ' "$STATS" > "$tmp" 2>/dev/null && mv "$tmp" "$STATS" || true
  else
    jq -n --arg ts "$(date +%s)" '
      { events: 1, added: 0, removed: 0, by_tool: { External: 1 }, last_event: ($ts | tonumber) }
    ' > "$STATS"
  fi
}

# Roda fswatch se disponível, senão fallback simples
if ! command -v fswatch >/dev/null 2>&1; then
  printf "${C_DIM}[external-watcher] fswatch não instalado — \`brew install fswatch\`. desativado.${C_RESET}\n" >> "$TOUCHED"
  exit 0
fi

cleanup() {
  exit 0
}
trap cleanup SIGTERM SIGINT

# fswatch monitorando o projeto, ignorando paths comuns de ruído
fswatch -r \
  --event Created --event Updated --event Renamed --event Removed \
  --exclude '/\.git/' --exclude 'node_modules/' --exclude '\.next/' \
  --exclude '\.DS_Store' --exclude 'dist/' --exclude 'build/' \
  --exclude '\.cache/' --exclude 'target/' --exclude '\.turbo/' \
  --exclude '\.vercel/' --exclude '\.swp$' --exclude '~$' \
  --exclude 'watch-logs/' \
  --latency 0.3 \
  "$PROJECT_DIR" 2>/dev/null | while read -r file; do
  # Skip arquivos que não existem mais (delete já reportado)
  [ -e "$file" ] || continue
  # Skip se foi o Claude
  if was_recent_claude_touch "$file"; then continue; fi
  # Skip diretórios e binários muito grandes
  [ -d "$file" ] && continue
  size=$(stat -f '%z' "$file" 2>/dev/null || stat -c '%s' "$file" 2>/dev/null || echo 0)
  [ "$size" -gt 1048576 ] && continue  # >1MB pula

  # Tenta path relativo primeiro pelo real (symlinks resolvidos), depois pelo nominal
  rel="${file#$PROJECT_DIR_REAL/}"
  [ "$rel" = "$file" ] && rel="${file#$PROJECT_DIR/}"
  ts=$(date +'%H:%M:%S')

  printf "${C_DIM}[%s]${C_RESET} ${C_BOLD}${C_BLUE}✦ External${C_RESET}  %s\n" "$ts" "$rel" >> "$TOUCHED"

  # Tenta puxar git diff pra ver o que mudou
  if git -C "$PROJECT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    git_diff=$(git -C "$PROJECT_DIR" diff --no-color -- "$file" 2>/dev/null)
    if [ -n "$git_diff" ]; then
      {
        echo ""
        echo "diff --git a/$rel b/$rel"
        echo "$git_diff" | tail -n +1
      } >> "$DIFFS"
    fi
  fi

  update_stats
done
