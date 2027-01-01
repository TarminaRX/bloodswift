#!/bin/sh
# Builds an example for an iPhone, then signs, installs and opens it: `bloodswift iphone` on a folder
# in examples/.
#   ios/build.sh [APP]              default: todo
#   ios/build.sh --unsigned [APP]   build only, no account or phone needed
# Optional: DEVICE=<udid>, BUNDLE_ID=<id>, TEAM_ID=<id>.
set -eu
cd "$(dirname "$0")"

unsigned=
if [ "${1:-}" = --unsigned ]; then unsigned=--unsigned; shift; fi
name=${1:-todo}
[ -f "../examples/$name/main.blood" ] || { echo "There is no examples/$name/main.blood." >&2; exit 1; }

export BLOODSWIFT_IOS_STAGE="$PWD/build"
# Free accounts allow few new app ids a week, so each example keeps its own.
export BUNDLE_ID="${BUNDLE_ID:-dev.bloodswift.$name}"
export APP_NAME="Blood $(printf %s "$name" | cut -c1 | tr '[:lower:]' '[:upper:]')$(printf %s "$name" | cut -c2-)"
cd "../examples/$name"
exec ../../tools/bloodswift iphone $unsigned
