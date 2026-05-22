#!/usr/bin/env bash
# claude-watch uninstaller — removes scripts, hooks, and unregisters from settings.json.
# Optionally removes the watch-logs directory.
set -euo pipefail

BIN_DIR="$HOME/bin"
HOOK_DIR="$HOME/.claude/hooks"
LOG_DIR="$HOME/.claude/watch-logs"
SETTINGS="$HOME/.claude/settings.json"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
ok()   { printf "${GREEN}✓${NC} %s\n" "$*"; }
warn() { printf "${YELLOW}⚠${NC} %s\n" "$*"; }

rm -f "$BIN_DIR/claude-watch" "$BIN_DIR/claude-watch-spinner" "$BIN_DIR/claude-watch-statusline" && ok "Removed CLI scripts."
rm -f "$HOOK_DIR/pre-tool-tracker.sh" "$HOOK_DIR/post-tool-tracker.sh" "$HOOK_DIR/external-watcher.sh" && ok "Removed hooks."

# Stop any running watchers
if [ -d "$LOG_DIR" ]; then
  for pidfile in "$LOG_DIR"/*/watcher.pid; do
    [ -f "$pidfile" ] || continue
    pid=$(cat "$pidfile" 2>/dev/null || echo "")
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
    rm -f "$pidfile"
  done
fi

# Kill any tmux sessions
if command -v tmux >/dev/null 2>&1; then
  tmux list-sessions 2>/dev/null | grep '^cw-' | cut -d: -f1 | while read -r s; do
    tmux kill-session -t "$s" 2>/dev/null && echo "  killed tmux session: $s"
  done
fi

# Unregister hooks from settings.json
if [ -f "$SETTINGS" ] && command -v jq >/dev/null 2>&1; then
  cp "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d-%H%M%S)"
  jq '
    if .hooks then
      .hooks.PreToolUse  = ((.hooks.PreToolUse  // []) | map(select(.hooks[0].command | test("pre-tool-tracker") | not)))
      | .hooks.PostToolUse = ((.hooks.PostToolUse // []) | map(select(.hooks[0].command | test("post-tool-tracker|file-tracker") | not)))
    else . end
  ' "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
  ok "Unregistered hooks from settings.json."
fi

read -r -p "Remove watch logs in $LOG_DIR? [y/N] " resp
if [[ "$resp" =~ ^[Yy]$ ]]; then
  rm -rf "$LOG_DIR" && ok "Logs removed."
else
  warn "Logs kept at $LOG_DIR"
fi

echo ""
ok "Uninstall complete."
