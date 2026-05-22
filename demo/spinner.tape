# vhs tape for the spinner demo. Renders demo/overview.gif.
# Run with:  cd demo && vhs spinner.tape

Output overview.gif
Set FontSize 18
Set Width 1000
Set Height 80
Set TypingSpeed 0ms
Set PlaybackSpeed 1.0
Set Theme "Catppuccin Mocha"
Set Padding 0

# Setup
Hide
Type "mkdir -p /tmp/cw-demo/.claude/watch-logs/proj-demo01"
Enter
Type "export CLAUDE_WATCH_DIR=/tmp/cw-demo/.claude/watch-logs"
Enter
Type "clear"
Enter
Show

# Frame 1: Editing
Hide
Type "echo 'Edit|src/components/Button.tsx|"
Type@0 "$"
Type "(date +%s)"
Type "' > /tmp/cw-demo/.claude/watch-logs/proj-demo01/current.txt && claude-watch-spinner proj-demo01 &"
Enter
Show

Sleep 4s

# Transition: tool changes to Write
Hide
Type "echo 'Write|src/utils/format.ts|"
Type@0 "$"
Type "(date +%s)"
Type "' > /tmp/cw-demo/.claude/watch-logs/proj-demo01/current.txt"
Enter
Show

Sleep 3s

# Done — clear current.txt
Hide
Type ": > /tmp/cw-demo/.claude/watch-logs/proj-demo01/current.txt"
Enter
Show

Sleep 3s

# Cleanup
Hide
Type "kill %1 2>/dev/null; rm -rf /tmp/cw-demo"
Enter
Show

Sleep 0.5s
