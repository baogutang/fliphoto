#!/bin/bash
# 让 Codex 出图（或改图），只用于美术。
#
# 用法：tools/codex-art.sh <工作文件夹> <任务文件> [参考图...]
#   工作文件夹：Codex 只能写这里（出的图让它存进这里）
#   任务文件：写给 Codex 的要求（Markdown）
#   参考图：可选，附在任务里（改图时传原图）
#
# 为什么不直接 codex exec：~/.codex/config.toml 是完全访问，还挂着公司的 MCP 服务。
# 这里一律：
#   - 不读 ~/.codex/config.toml 和 .rules（--ignore-user-config --ignore-rules），只用登录信息
#   - 沙箱只能写工作文件夹，命令不能联网
#   - 关掉账号连接器、插件、浏览器、操控电脑、hooks、记忆
#   - 不落会话文件（--ephemeral）
# 运行记录在 ~/.local/state/agent-team/codex-art/<时间>/（task.md、events.jsonl、last.md、err.log）
set -euo pipefail

# CODEX: the codex CLI (default: codex on PATH, else the copy bundled with the ChatGPT app)
CODEX="${CODEX:-$(command -v codex || echo /Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex)}"
if [ $# -lt 2 ]; then
  sed -n '2,8p' "$0"; exit 2
fi
WORK=$(cd "$1" && pwd)
TASK=$2
shift 2

imgs=()
for f in "$@"; do imgs+=(-i "$f"); done

STAMP=$(date +%Y%m%d-%H%M%S)-$$
LOG_DIR="$HOME/.local/state/agent-team/codex-art/$STAMP"
mkdir -p "$LOG_DIR"
cp "$TASK" "$LOG_DIR/task.md"
printf '{"work":"%s","task":"%s","refs":%d,"started":"%s"}\n' "$WORK" "$TASK" $# "$(date -Iseconds)" > "$LOG_DIR/meta.json"

set +e
"$CODEX" exec \
  --ignore-user-config --ignore-rules --ephemeral --skip-git-repo-check \
  -s workspace-write -C "$WORK" \
  -c sandbox_workspace_write.network_access=false \
  -c model_reasoning_effort='"medium"' \
  --disable apps --disable plugins --disable remote_plugin \
  --disable browser_use --disable browser_use_external --disable in_app_browser \
  --disable computer_use --disable hooks --disable memories --disable tool_suggest \
  --enable image_generation \
  ${imgs[@]+"${imgs[@]}"} \
  --json -o "$LOG_DIR/last.md" - < "$TASK" > "$LOG_DIR/events.jsonl" 2> "$LOG_DIR/err.log"
code=$?
set -e
printf '{"exit":%d,"finished":"%s"}\n' $code "$(date -Iseconds)" >> "$LOG_DIR/meta.json"
echo "log: $LOG_DIR"
echo "exit: $code"
exit $code
