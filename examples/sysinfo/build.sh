#!/bin/sh
set -eu
cd "$(dirname "$0")"
blood build sysinfo.main -o demo
