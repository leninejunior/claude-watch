#!/usr/bin/env bash
# claude-watch installer — copies scripts to $HOME/bin and $HOME/.claude/hooks,
# patches $HOME/.claude/settings.json to register the PreToolUse/PostToolUse hooks.
#
# Run from the repo root:
#   ./install.sh
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
BIN_DIR="$HOME/bin"
HOOK_DIR="$HOME/.claude/hooks"
SETTINGS="$HOME/.claude/settings.json"

# ── colors ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[1;36m'; NC='\033[0m'
info()  { printf "${CYAN}▶${NC} %s\n" "$*"; }
ok()    { printf "${GREEN}✓${NC} %s\n" "$*"; }
warn()  { printf "${YELLOW}⚠${NC} %s\n" "$*"; }
err()   { printf "${RED}✖${NC} %s\n" "$*" >&2; exit 1; }

# ── dependency check ─────────────────────────────────────────────────────────
info "Checking dependencies..."

missing=()
for cmd in tmux jq delta bat fswatch; do
  command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done

if [ "${#missing[@]}" -gt 0 ]; then
  warn "Missing: ${missing[*]}"
  echo ""
  echo "On macOS:"
  echo "  brew install ${missing[*]}"
  echo ""
  echo "On Debian/Ubuntu:"
  echo "  sudo apt install -y tmux jq bat fswatch"
  echo "  # delta: download from https://github.com/dandavison/delta/releases"
  echo ""
  read -r -p "Continue anyway? [y/N] " resp
  [[ "$resp" =~ ^[Yy]$ ]] || exit 1
fi

# ── copy scripts ─────────────────────────────────────────────────────────────
info "Installing CLI scripts to $BIN_DIR..."
mkdir -p "$BIN_DIR"
install -m 0755 "$REPO_DIR/bin/claude-watch"            "$BIN_DIR/claude-watch"
install -m 0755 "$REPO_DIR/bin/claude-watch-spinner"    "$BIN_DIR/claude-watch-spinner"
install -m 0755 "$REPO_DIR/bin/claude-watch-statusline" "$BIN_DIR/claude-watch-statusline"
ok "Scripts installed."

info "Installing hooks to $HOOK_DIR..."
mkdir -p "$HOOK_DIR"
install -m 0755 "$REPO_DIR/hooks/pre-tool-tracker.sh"  "$HOOK_DIR/pre-tool-tracker.sh"
install -m 0755 "$REPO_DIR/hooks/post-tool-tracker.sh" "$HOOK_DIR/post-tool-tracker.sh"
install -m 0755 "$REPO_DIR/hooks/external-watcher.sh"  "$HOOK_DIR/external-watcher.sh"
ok "Hooks installed."

# ── check $HOME/bin on PATH ──────────────────────────────────────────────────
case ":$PATH:" in
  *":$BIN_DIR:"*) ok "$BIN_DIR is on PATH." ;;
  *) warn "$BIN_DIR is NOT on PATH. Add this line to your shell config:"
     echo "    export PATH=\"\$HOME/bin:\$PATH\"" ;;
esac

# ── patch settings.json ──────────────────────────────────────────────────────
info "Patching $SETTINGS..."
mkdir -p "$(dirname "$SETTINGS")"

# create empty settings.json if it doesn't exist
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

# Backup before patching
cp "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d-%H%M%S)"

# Merge hooks via jq. Idempotent: replaces previous claude-watch hooks if present.
PRE_HOOK="$HOOK_DIR/pre-tool-tracker.sh"
POST_HOOK="$HOOK_DIR/post-tool-tracker.sh"

# Use jq to add/replace the hooks for claude-watch
jq --arg pre "$PRE_HOOK" --arg post "$POST_HOOK" '
  .hooks //= {}
  | .hooks.PreToolUse  = ((.hooks.PreToolUse  // []) | map(select(.matcher != "claude-watch")))
  | .hooks.PostToolUse = ((.hooks.PostToolUse // []) | map(select(.matcher != "claude-watch")))
  | .hooks.PreToolUse += [{
      matcher: "Edit|MultiEdit|Write|NotebookEdit|Bash",
      hooks: [{ type: "command", command: $pre }]
    }]
  | .hooks.PostToolUse += [{
      matcher: "Edit|MultiEdit|Write|NotebookEdit|Bash",
      hooks: [{ type: "command", command: $post }]
    }]
' "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"

ok "Hooks registered in settings.json."

# ── done ─────────────────────────────────────────────────────────────────────
echo ""
ok "Install complete."
echo ""
echo "Usage:"
echo "  cd ~/your-project"
echo "  claude-watch            # open the live panels for this project"
echo "  claude-watch list       # show all tracked projects"
echo "  claude-watch --help     # show all commands"
echo ""
echo "Open a new terminal tab (so Claude Code reloads settings.json) and start"
echo "your Claude session. Then in another tab, run 'claude-watch' inside your"
echo "project directory to see live updates."
