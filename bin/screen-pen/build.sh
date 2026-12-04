#!/usr/bin/env bash
set -euo pipefail

# ScreenPen.app をビルドして ~/Applications に置き、起動し直す。
# make-cert.sh で作った証明書があればそれで署名する (ビルドし直しても「画面収録」の許可が外れない)。
# 無ければ ad-hoc 署名になり、ビルドし直すたびに許可を付け直す必要がある。

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/ScreenPen.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/ScreenPen" "$SCRIPT_DIR/ScreenPen.swift"
cp "$SCRIPT_DIR/Info.plist" "$APP/Contents/Info.plist"

mkdir -p "$APP/Contents/Resources"
ICONSET="$(mktemp -d)/AppIcon.iconset"
swift "$SCRIPT_DIR/make-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

IDENTITY="ScreenPen Local Signing"
if security find-identity -p codesigning | grep -q "$IDENTITY"; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "  warning: $IDENTITY が無いので ad-hoc 署名にする (make-cert.sh を実行すると許可が保たれる)"
  codesign --force --sign - "$APP"
fi

pkill -x ScreenPen && while pgrep -x ScreenPen >/dev/null; do sleep 0.1; done || true
open "$APP"
echo "  built: $APP"
