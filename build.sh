#!/bin/sh
# Builds every Swift library and example. Run once before `blood test`.
set -eu
cd "$(dirname "$0")"
for script in examples/*/build.sh; do "$script"; done
