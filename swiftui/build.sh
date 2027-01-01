#!/bin/sh
# Builds the SwiftUI renderer as a static library.
set -eu
cd "$(dirname "$0")"
mkdir -p lib
swiftc -O -swift-version 6 -parse-as-library -target "arm64-apple-macosx${MACOSX_DEPLOYMENT_TARGET:-15.0}" \
  -static -emit-library -module-name BloodSwiftUI swift/*.swift -o lib/libBloodSwiftUI.a
