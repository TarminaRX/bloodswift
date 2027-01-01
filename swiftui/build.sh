#!/bin/sh
# Builds the SwiftUI renderer as a static library, then the Blood app that links it.
set -eu
cd "$(dirname "$0")"
mkdir -p lib
swiftc -O -swift-version 6 -parse-as-library -target arm64-apple-macosx15.0 \
  -static -emit-library -module-name BloodSwiftUI swift/Renderer.swift -o lib/libBloodSwiftUI.a
blood build todo.main -o todo
