#!/bin/sh
# Builds MailCal.app next to this script. Needs the Xcode command line tools.
set -e
cd "$(dirname "$0")"
APP=MailCal.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
[ -f icon/AppIcon.icns ] && cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
swiftc -O -o "$APP/Contents/MacOS/MailCal" main.swift
codesign --force --sign - "$APP"
echo "Built $APP"
