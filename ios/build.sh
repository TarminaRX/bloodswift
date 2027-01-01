#!/bin/sh
# Builds an example for an iPhone, then signs, installs and launches it.
#   ios/build.sh [APP]              APP is a folder in examples/; default: todo
#   ios/build.sh --unsigned [APP]   build only, no account or phone needed
# Optional: DEVICE=<udid> (default: the first iPhone), BUNDLE_ID=<id>,
# TEAM_ID=<id> (default: the team on your signing certificate).
set -eu
cd "$(dirname "$0")"

die() { printf '%s\n' "$@" >&2; exit 1; }

unsigned=
if [ "${1:-}" = --unsigned ]; then unsigned=1; shift; fi
name=${1:-todo}
[ -f "../examples/$name/main.blood" ] || die "There is no examples/$name/main.blood."

if [ -z "$unsigned" ]; then
  security find-identity -v -p codesigning | grep -q 'Apple Development' ||
    die 'No Apple Development signing identity.' \
      'In Xcode > Settings > Accounts: add your Apple ID, then Manage Certificates > + > Apple Development.'
  team=${TEAM_ID:-$(security find-certificate -c 'Apple Development' -p |
    openssl x509 -noout -subject -nameopt multiline | awk '/organizationalUnitName/ { print $3 }')}
  [ -n "$team" ] || die 'No team id on your certificate. Run: TEAM_ID=... ios/build.sh'
  device=${DEVICE:-$(xcrun devicectl list devices --filter "Model CONTAINS 'iPhone' AND State != 'unavailable'" \
    --hide-default-columns --columns udid --hide-headers | awk 'NR == 1 && /^[0-9A-F-]+ *$/ { print $1 }')}
  [ -n "$device" ] || die 'No iPhone found. Plug it in, unlock it and trust this Mac.'
  # Free accounts allow few new app ids a week, so each app keeps its own.
  bundle=${BUNDLE_ID:-dev.bloodswift.$name}
fi

# An iPhone app starts in Swift, so Blood's `main` needs a C name. It gets one in a copy of the app.
mkdir -p build/src/examples
rsync -a --delete --exclude lib ../swiftui ../foundation ../security ../appkit ../package.lock build/src/
rsync -a --delete --exclude '*_tests.blood' "../examples/$name/" build/src/examples/app/
echo 'Workspace { members: ["swiftui", "foundation", "security", "appkit", "examples/app"] }' >build/src/workspace.blood
printf 'namespace %s\n\n@export("app_start")\npub fn app_start() { main() }\n' "$name" >build/src/examples/app/app_start.blood
sed -i '' 's/ffi: Ffi {}/ffi: Ffi { symbols: ["app_start"] }/' build/src/examples/app/package.blood
(cd build/src/examples/app &&
  blood build "$name" --emit staticlib --target ios-arm64 --emit-header ../../../app.h -o ../../../libapp.a)
# `package.blood`'s link settings don't reach an iPhone, so its C joins the library here. -fmodules makes
# the object name its own frameworks, and the linker only takes it if the app uses the keychain.
xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=17.0 -fmodules -O2 -c ../security/c/keychain.c -o build/keychain.o
xcrun ar rs build/libapp.a build/keychain.o

# The linker warns that Blood's objects are for iOS 17.4; app/Wait.c covers what that needs.
product=$(printf %s "$name" | cut -c1 | tr '[:lower:]' '[:upper:]')$(printf %s "$name" | cut -c2-)
app=build/xcode/Build/Products/Release-iphoneos/$product.app
# Xcode doesn't notice a new libapp.a by itself.
rm -rf "$app"
build() {
  xcodebuild -project App.xcodeproj -scheme App PRODUCT_NAME="$product" -derivedDataPath build/xcode "$@" build >build/xcodebuild.log 2>&1 ||
    { grep 'error:' build/xcodebuild.log >&2 || tail -20 build/xcodebuild.log >&2
      die "xcodebuild failed. Full log: $PWD/build/xcodebuild.log"; }
}

if [ -n "$unsigned" ]; then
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
