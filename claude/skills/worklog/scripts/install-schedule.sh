#!/usr/bin/env bash
# run-daily.sh を launchd に登録する。毎朝 8:00 (眠っていたら起きたとき) とログイン時に動く。
# あわせて、手で今すぐ動かす run-now.sh (同じ環境で run-daily.sh --force を呼ぶ) を置く。ページの更新アイコンはこれを呼ぶ。
# 使い方: install-schedule.sh [--uninstall]
set -euo pipefail

LABEL="local.worklog.daily"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
RUN_NOW="$HOME/.local/share/worklog/run-now.sh"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [[ "${1:-}" == "--uninstall" ]]; then
  rm -f "$PLIST" "$RUN_NOW"
  echo "removed $PLIST $RUN_NOW"
  exit 0
fi

CLAUDE_BIN="$(command -v claude || true)"
[[ -x "$CLAUDE_BIN" ]] || CLAUDE_BIN="$(zsh -ic 'whence -p claude' 2>/dev/null | tail -1)"
[[ -x "$CLAUDE_BIN" ]] || { echo "claude が見つかりません" >&2; exit 1; }
SETTINGS="${WORKLOG_CLAUDE_SETTINGS:-}"

PATH_ENV="$(dirname "$CLAUDE_BIN"):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/.local/state/worklog" "$(dirname "$RUN_NOW")"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DIR/run-daily.sh</string></array>
  <key>StartCalendarInterval</key>
  <dict><key>Hour</key><integer>8</integer><key>Minute</key><integer>0</integer></dict>
  <key>RunAtLoad</key><true/>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$PATH_ENV</string>
    <key>WORKLOG_CLAUDE_BIN</key><string>$CLAUDE_BIN</string>
    <key>WORKLOG_CLAUDE_SETTINGS</key><string>$SETTINGS</string>
  </dict>
  <key>StandardOutPath</key><string>$HOME/.local/state/worklog/launchd.log</string>
  <key>StandardErrorPath</key><string>$HOME/.local/state/worklog/launchd.log</string>
</dict>
</plist>
PL
launchctl bootstrap "gui/$(id -u)" "$PLIST"

cat > "$RUN_NOW" <<SH
#!/usr/bin/env bash
# install-schedule.sh が作る。launchd と同じ環境で、その日の成功済みを無視して /worklog を 1 回実行する。日付を 1 つか 2 つ (開始と終了) 渡すと、その範囲だけを書き直す。
export PATH=$(printf '%q' "$PATH_ENV")
export WORKLOG_CLAUDE_BIN=$(printf '%q' "$CLAUDE_BIN")
export WORKLOG_CLAUDE_SETTINGS=$(printf '%q' "$SETTINGS")
exec /bin/bash $(printf '%q' "$DIR/run-daily.sh") --force "\$@"
SH
chmod +x "$RUN_NOW"
echo "installed $PLIST $RUN_NOW (claude: $CLAUDE_BIN)"
