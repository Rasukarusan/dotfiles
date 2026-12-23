#!/usr/bin/env bash
# launchd から呼ばれ、その日まだ成功していなければ /worklog を 1 回実行する。
# アーティファクトの DB のツールは対話モードの claude にしか無いので、見えない tmux セッションで対話モードを起動し、
# スキルが書く結果のファイル (result-<日付>) を待って閉じる。
# 手で動かすときは --force でその日の成功済みを無視する。--force の後ろに日付 (YYYY-MM-DD) を 1 つか 2 つ (開始と終了) 渡すと、その範囲だけを書き直す。
# 動いているあいだは run.json に実行の状態を置く。ページの更新アイコンは、host がこれを読んで出す。
#   {"kind": "days" (範囲の書き直し) | "fill" (まだ書いていない日を埋める), "from", "to", "startedAt", "pid", "progress"}
# run.json は同時に 2 つ走らないための鍵も兼ねる。
set -euo pipefail

STATE_DIR="$HOME/.local/state/worklog"
mkdir -p "$STATE_DIR"
TODAY="$(date +%F)"
STAMP="$STATE_DIR/last-success"
RESULT="$STATE_DIR/result-$TODAY"
LOG="$STATE_DIR/$TODAY.log"
RUN="$STATE_DIR/run.json"
SESSION="worklog"
TIMEOUT_MIN="${WORKLOG_TIMEOUT_MIN:-40}"

FORCE=false
if [[ "${1:-}" == "--force" ]]; then FORCE=true; shift; fi
(( $# <= 2 )) || { echo "日付は 2 つまで" >&2; exit 1; }
for d in "$@"; do
  [[ "$d" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { echo "日付は YYYY-MM-DD で渡す: $d" >&2; exit 1; }
done
DAY="$*"
if [[ "$FORCE" == false && -f "$STAMP" && "$(cat "$STAMP")" == "$TODAY" ]]; then
  exit 0
fi

# 前の実行が動いていれば何もしない。動いていない実行の run.json (落ちて残ったもの) は消す。
if [[ -f "$RUN" ]]; then
  pid="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("pid", ""))' "$RUN" 2>/dev/null || true)"
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then exit 0; fi
  rm -f "$RUN"
fi
if [[ -n "$DAY" ]]; then KIND=days; FROM="$1"; TO="${2:-$1}"; else KIND=fill; FROM=""; TO=""; fi
# noclobber で、同時に起動したもう一方より先に書けたときだけ進む。
( set -o noclobber
  printf '{"kind":"%s","from":"%s","to":"%s","startedAt":"%s","pid":%d,"progress":"0/6 起動しています"}\n' \
    "$KIND" "$FROM" "$TO" "$(date -u +%FT%TZ)" "$$" > "$RUN" ) 2>/dev/null || exit 0
trap 'rm -f "$RUN"' EXIT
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
# プロンプトは -- の後ろに置く (--allowedTools は後ろの引数を全部ツールの名前として読む)。
CMD+=(-- "/worklog${DAY:+ $DAY}")

{
  echo "=== $(date '+%F %T') start${DAY:+ $DAY} (cwd: $CWD)"
  rm -f "$RESULT"
  # claude がすぐ落ちても最後の画面をログに残せるよう、終わったペインを閉じずに置く。
  tmux new-session -d -s "$SESSION" -x 200 -y 50 -c "$CWD" "$(printf '%q ' "${CMD[@]}")" \; set-option -t "$SESSION" remain-on-exit on

  deadline=$(( $(date +%s) + TIMEOUT_MIN * 60 ))
  while [[ ! -s "$RESULT" ]] && [[ "$(tmux display-message -p -t "$SESSION" '#{pane_dead}' 2>/dev/null)" == 0 ]] && (( $(date +%s) < deadline )); do
    sleep 15
  done
  sleep 5
  tmux capture-pane -p -S -200 -t "$SESSION" 2>/dev/null | tail -60 || true
  tmux kill-session -t "$SESSION" 2>/dev/null || true

  if [[ -s "$RESULT" ]] && head -1 "$RESULT" | grep -q '^ok'; then
    # 日を指定した書き直しは、まだ書いていない日を埋めたことにはならないので、成功済みにしない。
    [[ -z "$DAY" ]] && echo "$TODAY" > "$STAMP"
    echo "=== $(date '+%F %T') done: $(head -1 "$RESULT")"
  else
    echo "=== $(date '+%F %T') failed: $(head -1 "$RESULT" 2>/dev/null || echo 'no result (timeout or crash)')"
  fi
} >> "$LOG" 2>&1

# 古いログと結果は 30 日で消す。
find "$STATE_DIR" \( -name '*.log' -o -name 'result-*' \) -mtime +30 -delete 2>/dev/null || true
