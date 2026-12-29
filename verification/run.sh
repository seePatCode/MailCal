#!/bin/sh
# Run from a logged-in macOS desktop. Never replace the developer's MailCal.app.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work" "$work-app"' EXIT
git diff --check
plutil -lint Info.plist
mkdir "$work/icon"
cp -R *.swift idle Info.plist build.sh "$work/"
cp icon/AppIcon.icns "$work/icon/"
cp -R "$work" "$work-app"
( cd "$work-app" && sh build.sh && codesign --verify --strict MailCal.app &&
  stat -f 'Optimized executable: %z bytes' MailCal.app/Contents/MacOS/MailCal ) &
app=$!  # built alongside the tests; a failure is caught by the wait below
# Replace only the launch sequence. Keep the same classes and embedded scripts.
mv "$work/main.swift" "$work/source.swift"
grep -qx 'let app = NSApplication.shared' "$work/source.swift"
sed '/^let app = NSApplication.shared$/,$d' "$work/source.swift" > "$work/main.swift"
# The test programs live apart from Info.plist: beside it, macOS takes them for MailCal
# itself and they would write over your real profiles and settings.
mkdir "$work/b" "$work/t"
cat "$work/main.swift" verification/BadgeCases.swift > "$work/b/main.swift"
cat verification/Views.swift >> "$work/main.swift"
shared="$work/Shared.swift $work/DockMenu.swift $work/Frames.swift $work/Preview.swift $work/Looks.swift"
swiftc -warnings-as-errors -o "$work/t/badges" $shared "$work/b/main.swift" &
badges=$!
swiftc -warnings-as-errors -o "$work/t/mailcal-views" $shared "$work/main.swift"
wait "$badges"
wait "$app"  # nothing else is running while the timed trials do
for trial in 1 2 3; do
    echo "Trial $trial/3"
    "$work/t/mailcal-views"
done
# These wait on pages rather than measure time, so their trials can share the clock.
trials=
# Saved settings go by program name, so each trial gets a name of its own.
for trial in 1 2 3; do
    cp "$work/t/badges" "$work/t/mailcal-trial-$trial"
    "$work/t/mailcal-trial-$trial" > "$work/badges-$trial" 2>&1 & trials="$trials $!"
done
failed=0
for trial in $trials; do wait "$trial" || failed=1; done
cat "$work"/badges-[123]
for name in views trial-1 trial-2 trial-3; do defaults delete "mailcal-$name" 2>/dev/null || true; done
[ "$failed" = 0 ]
cmp main.swift "$work/source.swift"
echo 'PASS build, signature and all three trials'
