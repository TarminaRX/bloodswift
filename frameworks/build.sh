#!/bin/sh
# Builds the Swift bridge as a static library, then the Blood program that links it.
set -eu
cd "$(dirname "$0")"
mkdir -p lib
swiftc -O -target arm64-apple-macosx15.0 -static -emit-library \
  -module-name BloodSwiftBridge swift/Bridge.swift -o lib/libBloodSwiftBridge.a
blood build bloodswift.main -o demo
