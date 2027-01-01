#!/bin/sh
set -eu
cd "$(dirname "$0")"
../../swiftui/build.sh
blood build dialog.main -o dialog
