#!/bin/sh
# sh tools/test-junctions.sh [ダウンロード済みの routes.json]
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/routes.json" "$work/tests"; rmdir "$work"' EXIT
routes=${1:-"$work/routes.json"}
if [ "$#" -eq 0 ]; then
  curl -fLsS --retry 3 https://github.com/katsu1007/michi-navi/releases/download/routes/routes.json -o "$routes"
fi
swiftc -O Core/*.swift Tests/main.swift -o "$work/tests"
ROUTES="$routes" "$work/tests"
