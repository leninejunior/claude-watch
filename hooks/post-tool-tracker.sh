#!/usr/bin/env bash
# file-tracker.sh — Hook PostToolUse do Claude Code que registra mudanças por projeto.
# Lê JSON do tool call via stdin, identifica o projeto pelo cwd da sessão e anexa
# eventos em logs sob $CLAUDE_WATCH_DIR/<project-key>/.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

LOG_DIR="${CLAUDE_WATCH_DIR:-$HOME/.claude/watch-logs}"
mkdir -p "$LOG_DIR"

payload=$(cat)
[ -z "$payload" ] && exit 0

tool=$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null || true)
[ -z "$tool" ] && exit 0

# Identifica o projeto: cwd do payload > CLAUDE_PROJECT_DIR > pwd do hook
project_dir=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null || true)
[ -z "$project_dir" ] && project_dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"

# Chave do projeto: <basename-saneado>-<hash8>
project_key() {
  local dir="$1"
  local base
  base=$(basename "$dir")
  base=$(printf '%s' "$base" | tr -c 'A-Za-z0-9._-' '_')
  local hash
  hash=$(printf '%s' "$dir" | shasum 2>/dev/null | cut -c1-8)
  printf '%s-%s' "$base" "$hash"
}

key=$(project_key "$project_dir")
PROJ_DIR="$LOG_DIR/$key"
mkdir -p "$PROJ_DIR"
printf '%s\n' "$project_dir" > "$PROJ_DIR/.path"

TOUCHED="$PROJ_DIR/touched.log"
DIFFS="$PROJ_DIR/diffs.log"
BUILDS="$PROJ_DIR/builds.log"
STATS="$PROJ_DIR/stats.json"
CURRENT="$PROJ_DIR/current.txt"
RECENT="$PROJ_DIR/recent-files.txt"

# Limpa indicador "em curso" — esta tool acabou
> "$CURRENT"

# Marca arquivo como "tocado pelo Claude" pra dedup do external-watcher
mark_recent() {
  local file="$1"
  [ -z "$file" ] && return
  printf '%s|%s\n' "$(date +%s)" "$file" >> "$RECENT"
  # Mantém só últimos 50 (rotação simples)
  if [ "$(wc -l < "$RECENT" 2>/dev/null || echo 0)" -gt 50 ]; then
    tail -50 "$RECENT" > "$RECENT.tmp" && mv "$RECENT.tmp" "$RECENT"
  fi
}

ts=$(date +'%H:%M:%S')

# Cores ANSI
C_RESET='\033[0m'
C_DIM='\033[2m'
C_BOLD='\033[1m'
C_YELLOW='\033[33m'
C_GREEN='\033[32m'
C_CYAN='\033[36m'
C_RED='\033[31m'
C_MAGENTA='\033[35m'

count_lines() {
  local s="$1"
  [ -z "$s" ] && echo 0 && return
  printf '%s' "$s" | awk 'END{print NR}'
}

emit_diff_header() {
  local file="$1"
  {
    echo ""
    echo "diff --git a/$file b/$file"
  } >> "$DIFFS"
}

rel_path() {
  local file="$1"
  case "$file" in
    "$project_dir"/*) echo "${file#$project_dir/}" ;;
    *) echo "$file" ;;
  esac
}

# Atualiza stats.json de forma atômica
update_stats() {
  local added="${1:-0}" removed="${2:-0}" tool_label="${3:-}"
  local tmp="$STATS.tmp.$$"
  if [ -f "$STATS" ] && [ -s "$STATS" ]; then
    jq --argjson a "$added" --argjson r "$removed" --arg t "$tool_label" --arg ts "$(date +%s)" '
      .events += 1
      | .added += $a
      | .removed += $r
      | .by_tool[$t] = ((.by_tool[$t] // 0) + 1)
      | .last_event = ($ts | tonumber)
    ' "$STATS" > "$tmp" 2>/dev/null && mv "$tmp" "$STATS" || true
  else
    jq -n --argjson a "$added" --argjson r "$removed" --arg t "$tool_label" --arg ts "$(date +%s)" '
      { events: 1, added: $a, removed: $r, by_tool: { ($t): 1 }, last_event: ($ts | tonumber) }
    ' > "$STATS"
  fi
}

case "$tool" in
  Edit)
    file=$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty')
    [ -z "$file" ] && exit 0
    mark_recent "$file"
    rel=$(rel_path "$file")
    old=$(printf '%s' "$payload" | jq -r '.tool_input.old_string // ""')
    new=$(printf '%s' "$payload" | jq -r '.tool_input.new_string // ""')
    added=$(count_lines "$new")
    removed=$(count_lines "$old")
    printf "${C_DIM}[%s]${C_RESET} ${C_BOLD}${C_YELLOW}✎ Edit${C_RESET}      %s ${C_GREEN}+%s${C_RESET} ${C_RED}-%s${C_RESET}\n" \
      "$ts" "$rel" "$added" "$removed" >> "$TOUCHED"
    emit_diff_header "$rel"
    diff -u --label "a/$rel" --label "b/$rel" \
      <(printf '%s\n' "$old") <(printf '%s\n' "$new") >> "$DIFFS" 2>/dev/null || true
    update_stats "$added" "$removed" "Edit"
    ;;

  MultiEdit)
    file=$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty')
    [ -z "$file" ] && exit 0
    mark_recent "$file"
    rel=$(rel_path "$file")
    n=$(printf '%s' "$payload" | jq -r '.tool_input.edits | length')
    total_added=0; total_removed=0
    emit_diff_header "$rel"
    for i in $(seq 0 $((n-1))); do
      old=$(printf '%s' "$payload" | jq -r ".tool_input.edits[$i].old_string // \"\"")
      new=$(printf '%s' "$payload" | jq -r ".tool_input.edits[$i].new_string // \"\"")
      total_added=$((total_added + $(count_lines "$new")))
      total_removed=$((total_removed + $(count_lines "$old")))
      diff -u --label "a/$rel" --label "b/$rel" \
        <(printf '%s\n' "$old") <(printf '%s\n' "$new") >> "$DIFFS" 2>/dev/null || true
    done
    printf "${C_DIM}[%s]${C_RESET} ${C_BOLD}${C_CYAN}⟳ MultiEdit${C_RESET} %s ${C_DIM}(%s edits)${C_RESET} ${C_GREEN}+%s${C_RESET} ${C_RED}-%s${C_RESET}\n" \
      "$ts" "$rel" "$n" "$total_added" "$total_removed" >> "$TOUCHED"
    update_stats "$total_added" "$total_removed" "MultiEdit"
    ;;

  Write)
    file=$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty')
    [ -z "$file" ] && exit 0
    mark_recent "$file"
    rel=$(rel_path "$file")
    content=$(printf '%s' "$payload" | jq -r '.tool_input.content // ""')
    lines=$(count_lines "$content")
    printf "${C_DIM}[%s]${C_RESET} ${C_BOLD}${C_GREEN}✚ Write${C_RESET}     %s ${C_GREEN}+%s${C_RESET}\n" \
      "$ts" "$rel" "$lines" >> "$TOUCHED"
    emit_diff_header "$rel"
    diff -u --label "/dev/null" --label "b/$rel" \
      /dev/null <(printf '%s\n' "$content") >> "$DIFFS" 2>/dev/null || true
    update_stats "$lines" 0 "Write"
    ;;

  NotebookEdit)
    file=$(printf '%s' "$payload" | jq -r '.tool_input.notebook_path // empty')
    [ -z "$file" ] && exit 0
    mark_recent "$file"
    rel=$(rel_path "$file")
    printf "${C_DIM}[%s]${C_RESET} ${C_BOLD}${C_MAGENTA}♪ Notebook${C_RESET}  %s\n" "$ts" "$rel" >> "$TOUCHED"
    update_stats 0 0 "Notebook"
    ;;

  Bash)
    cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // ""' | head -1 | cut -c1-120)
    if echo "$cmd" | grep -qiE '(build|test|deploy|compile|pnpm|npm run|yarn run|docker build|cargo|make|tsc|next build|vite build)'; then
      out=$(printf '%s' "$payload" | jq -r '.tool_response // empty' 2>/dev/null | head -c 4000)
      {
        echo ""
        printf "${C_BOLD}${C_RED}⚡ ${C_DIM}[%s]${C_RESET} ${C_BOLD}%s${C_RESET}\n" "$ts" "$cmd"
        echo "$out"
      } >> "$BUILDS"
      printf "${C_DIM}[%s]${C_RESET} ${C_BOLD}${C_RED}⚡ Bash${C_RESET}      ${C_DIM}%s${C_RESET}\n" "$ts" "$cmd" >> "$TOUCHED"
      update_stats 0 0 "Bash"
    fi
    ;;
esac

exit 0
