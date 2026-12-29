#!/bin/sh
# Live badge audit against your own signed-in accounts. Quit MailCal first: two programs
# must not use one stored sign-in. Reads pages out of sight for about a minute.
set -eu
cd "$(dirname "$0")/.."
if pgrep -f 'MailCal.app/Contents/MacOS/MailCal' >/dev/null; then echo 'Quit MailCal first.'; exit 1; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/MailCal.app/Contents/MacOS"
cp Info.plist "$work/MailCal.app/Contents/"
sed '/^let app = NSApplication.shared$/,$d' main.swift > "$work/main.swift"
cat verification/Badges.swift >> "$work/main.swift"
swiftc -o "$work/MailCal.app/Contents/MacOS/MailCal" Shared.swift DockMenu.swift Frames.swift Preview.swift Looks.swift "$work/main.swift"
codesign --force --sign - "$work/MailCal.app"
"$work/MailCal.app/Contents/MacOS/MailCal" "$@"
