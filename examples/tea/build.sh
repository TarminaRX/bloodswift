#!/bin/sh
# macOS lets only an app show notifications and open at login, so this one gets a bundle.
set -eu
cd "$(dirname "$0")"
../../swiftui/build.sh
app=Tea.app/Contents
mkdir -p $app/MacOS
blood build tea.main -o $app/MacOS/tea
plutil -create xml1 $app/Info.plist
plutil -insert CFBundleExecutable -string tea $app/Info.plist
plutil -insert CFBundleIdentifier -string dev.bloodswift.tea $app/Info.plist
plutil -insert CFBundleName -string Tea $app/Info.plist
plutil -insert CFBundlePackageType -string APPL $app/Info.plist
codesign --force --sign - Tea.app 2>/dev/null
