#!/bin/bash
# Hand a self-contained coding task to Codex inside one working tree.
#
# Usage: scripts/dev/codex-worker.sh <worktree> <task.md>
#   worktree: the only folder Codex may write to
#   task.md:  the full brief (interfaces, files, acceptance, test commands)
#
# Codex runs with the user's config ignored: workspace-write sandbox, no network,
# no account connectors, no browser or computer control. It never commits or pushes.
set -euo pipefail

MODEL="${CODEX_MODEL:-gpt-6.2-sol}"
EFFORT="${CODEX_EFFORT:-high}"
CODEX="${CODEX:-$(command -v codex || echo /Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex)}"

if [ $# -lt 2 ]; then
  sed -n '2,9p' "$0"; exit 2
fi
WORK=$(cd "$1" && pwd)
TASK=$2

STAMP=$(date +%Y%m%d-%H%M%S)-$$
LOG_DIR="$HOME/.local/state/agent-team/codex-worker/$STAMP"
mkdir -p "$LOG_DIR"
cp "$TASK" "$LOG_DIR/task.md"
printf '{"work":"%s","started":"%s"}\n' "$WORK" "$(date -Iseconds)" > "$LOG_DIR/meta.json"

set +e
"$CODEX" exec \
  --ignore-user-config --ignore-rules --ephemeral --skip-git-repo-check \
  -s workspace-write -C "$WORK" \
  -c sandbox_workspace_write.network_access=false \
  -m "$MODEL" -c model_reasoning_effort="\"$EFFORT\"" \
  --disable apps --disable plugins --disable remote_plugin \
  --disable browser_use --disable browser_use_external --disable in_app_browser \
  --disable computer_use --disable hooks --disable memories --disable tool_suggest \
  --json -o "$LOG_DIR/last.md" - < "$TASK" > "$LOG_DIR/events.jsonl" 2> "$LOG_DIR/err.log"
code=$?
set -e
printf '{"exit":%d,"finished":"%s"}\n' $code "$(date -Iseconds)" >> "$LOG_DIR/meta.json"
echo "log: $LOG_DIR"
echo "exit: $code"
echo "--- last message ---"
tail -c 6000 "$LOG_DIR/last.md" 2>/dev/null || true
exit $code
