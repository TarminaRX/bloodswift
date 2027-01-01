#!/bin/sh
set -eu
cd "$(dirname "$0")"
../../swiftui/build.sh
blood build gallery.main -o gallery
