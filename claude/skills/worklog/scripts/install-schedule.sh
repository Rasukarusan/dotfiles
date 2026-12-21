#!/usr/bin/env bash
# run-daily.sh を launchd に登録する。毎朝 8:00 (眠っていたら起きたとき) とログイン時に動く。
# 使い方: install-schedule.sh [--uninstall]
set -euo pipefail

LABEL="local.worklog.daily"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [[ "${1:-}" == "--uninstall" ]]; then
  rm -f "$PLIST"
  echo "removed $PLIST"
  exit 0
fi

CLAUDE_BIN="$(command -v claude || true)"
[[ -x "$CLAUDE_BIN" ]] || CLAUDE_BIN="$(zsh -ic 'whence -p claude' 2>/dev/null | tail -1)"
[[ -x "$CLAUDE_BIN" ]] || { echo "claude が見つかりません" >&2; exit 1; }
SETTINGS="${WORKLOG_CLAUDE_SETTINGS:-}"

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/.local/state/worklog"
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
    <key>PATH</key><string>$(dirname "$CLAUDE_BIN"):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>WORKLOG_CLAUDE_BIN</key><string>$CLAUDE_BIN</string>
    <key>WORKLOG_CLAUDE_SETTINGS</key><string>$SETTINGS</string>
  </dict>
  <key>StandardOutPath</key><string>$HOME/.local/state/worklog/launchd.log</string>
  <key>StandardErrorPath</key><string>$HOME/.local/state/worklog/launchd.log</string>
</dict>
</plist>
PL
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $PLIST (claude: $CLAUDE_BIN)"
