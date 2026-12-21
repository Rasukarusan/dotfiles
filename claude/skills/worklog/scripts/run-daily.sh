#!/usr/bin/env bash
# launchd から呼ばれ、その日まだ成功していなければ /worklog を 1 回実行する。
# アーティファクトの DB のツールは対話モードの claude にしか無いので、見えない tmux セッションで対話モードを起動し、
# スキルが書く結果のファイル (result-<日付>) を待って閉じる。
# 手で動かすときは --force でその日の成功済みを無視する。
set -euo pipefail

STATE_DIR="$HOME/.local/state/worklog"
mkdir -p "$STATE_DIR"
TODAY="$(date +%F)"
STAMP="$STATE_DIR/last-success"
RESULT="$STATE_DIR/result-$TODAY"
LOG="$STATE_DIR/$TODAY.log"
SESSION="worklog"
TIMEOUT_MIN="${WORKLOG_TIMEOUT_MIN:-40}"

if [[ "${1:-}" != "--force" && -f "$STAMP" && "$(cat "$STAMP")" == "$TODAY" ]]; then
  exit 0
fi
# 前の実行が動いていれば何もしない。
if tmux has-session -t "$SESSION" 2>/dev/null; then
  exit 0
fi

# 起動直後はネットワークがまだのことがあるので、少し待つ。
for _ in $(seq 1 30); do
  curl -s -o /dev/null --max-time 5 https://api.anthropic.com && break
  sleep 10
done

CLAUDE_BIN="${WORKLOG_CLAUDE_BIN:-$(command -v claude)}"
# 起動する場所は、フォルダの信頼の確認がもう済んでいるところにする (既定はこのスキルを置いたリポジトリ)。
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CWD="${WORKLOG_CWD:-$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null || echo "$HOME")}"
CMD=("$CLAUDE_BIN" --permission-mode auto
  --allowedTools "Skill" "ToolSearch" "Read" "Write" "Bash(python3:*)" "Bash(mkdir:*)"
  "mcp__claude-artifacts__db_list" "mcp__claude-artifacts__db_get" "mcp__claude-artifacts__db_write" "mcp__claude-artifacts__get_artifact"
  "mcp__claude_ai_Google_Calendar__list_events" "mcp__claude_ai_Google_Docs__read_doc")
# マシン固有の設定 (dotfiles の claude/local/settings.json など) があれば渡す。
if [[ -n "${WORKLOG_CLAUDE_SETTINGS:-}" && -f "$WORKLOG_CLAUDE_SETTINGS" ]]; then
  CMD+=(--settings "$WORKLOG_CLAUDE_SETTINGS")
fi
CMD+=("/worklog")

{
  echo "=== $(date '+%F %T') start (cwd: $CWD)"
  rm -f "$RESULT"
  tmux new-session -d -s "$SESSION" -x 200 -y 50 -c "$CWD" "$(printf '%q ' "${CMD[@]}")"

  deadline=$(( $(date +%s) + TIMEOUT_MIN * 60 ))
  while [[ ! -s "$RESULT" ]] && tmux has-session -t "$SESSION" 2>/dev/null && (( $(date +%s) < deadline )); do
    sleep 15
  done
  sleep 5
  tmux capture-pane -p -S -200 -t "$SESSION" 2>/dev/null | tail -60 || true
  tmux kill-session -t "$SESSION" 2>/dev/null || true

  if [[ -s "$RESULT" ]] && head -1 "$RESULT" | grep -q '^ok'; then
    echo "$TODAY" > "$STAMP"
    echo "=== $(date '+%F %T') done: $(head -1 "$RESULT")"
  else
    echo "=== $(date '+%F %T') failed: $(head -1 "$RESULT" 2>/dev/null || echo 'no result (timeout or crash)')"
  fi
} >> "$LOG" 2>&1

# 古いログと結果は 30 日で消す。
find "$STATE_DIR" \( -name '*.log' -o -name 'result-*' \) -mtime +30 -delete 2>/dev/null || true
