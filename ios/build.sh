#!/bin/sh
# Builds examples/todo for an iPhone, then signs, installs and launches it.
#   ios/build.sh [TEAM_ID]    or TEAM_ID=...; default: the team on your signing certificate
#   ios/build.sh --unsigned   build only, no account or phone needed
# Optional: DEVICE=<udid> (default: the first iPhone), BUNDLE_ID=<id>.
set -eu
cd "$(dirname "$0")"

die() { printf '%s\n' "$@" >&2; exit 1; }

team=${1:-${TEAM_ID:-}}
if [ "$team" != --unsigned ]; then
  security find-identity -v -p codesigning | grep -q 'Apple Development' ||
    die 'No Apple Development signing identity.' \
      'In Xcode > Settings > Accounts: add your Apple ID, then Manage Certificates > + > Apple Development.'
  [ -n "$team" ] || team=$(security find-certificate -c 'Apple Development' -p |
    openssl x509 -noout -subject -nameopt multiline | awk '/organizationalUnitName/ { print $3 }')
  [ -n "$team" ] || die 'No team id on your certificate. Run: ios/build.sh TEAM_ID'
  device=${DEVICE:-$(xcrun devicectl list devices --filter "Model CONTAINS 'iPhone' AND State != 'unavailable'" \
    --hide-default-columns --columns udid --hide-headers | awk 'NR == 1 && /^[0-9A-F-]+ *$/ { print $1 }')}
  [ -n "$device" ] || die 'No iPhone found. Plug it in, unlock it and trust this Mac.'
  # Free accounts allow few new app ids a week, so this one stays fixed.
  bundle=${BUNDLE_ID:-dev.bloodswift.todo}
fi

mkdir -p build
(cd ../examples/todo &&
  blood build todo --emit staticlib --target ios-arm64 --emit-header ../../ios/build/todo.h -o ../../ios/build/libtodo.a)

# The linker warns that Blood's objects are for iOS 17.4; app/Wait.c covers what that needs.
build() {
  xcodebuild -project Todo.xcodeproj -scheme Todo -derivedDataPath build/xcode "$@" build >build/xcodebuild.log 2>&1 ||
    { grep 'error:' build/xcodebuild.log >&2 || tail -20 build/xcodebuild.log >&2
      die "xcodebuild failed. Full log: $PWD/build/xcodebuild.log"; }
}
app=build/xcode/Build/Products/Release-iphoneos/Todo.app

if [ "$team" = --unsigned ]; then
  build -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO
  echo "built (unsigned): $PWD/$app"
  exit
fi

# Automatic signing: Xcode registers the phone and makes the provisioning profile.
build -destination "id=$device" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$team" PRODUCT_BUNDLE_IDENTIFIER="$bundle"
xcrun devicectl device install app --device "$device" "$app"
xcrun devicectl device process launch --device "$device" --terminate-existing "$bundle" ||
  die 'Installed, but it did not launch. Unlock the phone. The first time, also trust yourself:' \
    'Settings > General > VPN & Device Management > your Apple ID > Trust.'
