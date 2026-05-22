#!/usr/bin/env bash
# pre-tool-tracker.sh — Hook PreToolUse: marca "atividade em curso" no projeto.
# Escreve em $PROJ_DIR/current.txt no formato: tool|file|epoch_seconds
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

LOG_DIR="${CLAUDE_WATCH_DIR:-$HOME/.claude/watch-logs}"
mkdir -p "$LOG_DIR"

payload=$(cat)
[ -z "$payload" ] && exit 0

tool=$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null || true)
[ -z "$tool" ] && exit 0

project_dir=$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null || true)
[ -z "$project_dir" ] && project_dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"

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

rel_path() {
  local file="$1"
  case "$file" in
    "$project_dir"/*) echo "${file#$project_dir/}" ;;
    *) echo "$file" ;;
  esac
}

case "$tool" in
  Edit|MultiEdit|Write)
    file=$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty')
    [ -z "$file" ] && exit 0
    rel=$(rel_path "$file")
    printf '%s|%s|%s\n' "$tool" "$rel" "$(date +%s)" > "$PROJ_DIR/current.txt"
    ;;
  Bash)
    cmd=$(printf '%s' "$payload" | jq -r '.tool_input.command // ""' | head -1 | cut -c1-60)
    printf 'Bash|%s|%s\n' "$cmd" "$(date +%s)" > "$PROJ_DIR/current.txt"
    ;;
  NotebookEdit)
    file=$(printf '%s' "$payload" | jq -r '.tool_input.notebook_path // empty')
    rel=$(rel_path "$file")
    printf 'Notebook|%s|%s\n' "$rel" "$(date +%s)" > "$PROJ_DIR/current.txt"
    ;;
esac

exit 0
