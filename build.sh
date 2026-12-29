#!/bin/sh
# Builds MailCal.app next to this script. Needs the Xcode command line tools.
set -e
cd "$(dirname "$0")"
APP=MailCal.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Library/LaunchAgents"
cp idle/local.mailcal.check.plist "$APP/Contents/Library/LaunchAgents/"
[ -f icon/AppIcon.icns ] && cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Match LSMinimumSystemVersion in Info.plist; newer toolchains otherwise target their own macOS.
TARGET="$(uname -m)-apple-macos14.0"
swiftc -O -target "$TARGET" -o "$APP/Contents/MacOS/MailCal" Shared.swift DockMenu.swift Frames.swift Preview.swift Looks.swift main.swift &
# What MailCal turns into while its window is closed. It must not link WebKit.
swiftc -Osize -target "$TARGET" -o "$APP/Contents/MacOS/MailCalIdle" Shared.swift DockMenu.swift idle/main.swift
wait $!
codesign --force --sign - "$APP/Contents/MacOS/MailCalIdle"
codesign --force --sign - "$APP"
echo "Built $APP"
