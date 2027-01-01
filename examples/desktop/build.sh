#!/bin/sh
set -eu
cd "$(dirname "$0")"
blood build desktop.main -o desktop
