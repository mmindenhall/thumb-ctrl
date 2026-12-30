#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:-$(awk '/^version:/{split($2,v,"+"); print v[1]}' pubspec.yaml)}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Expected major.minor.patch' >&2; exit 1; }
out=build/extension
mkdir -p build/dist
stage=$(mktemp -d build/chrome.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
cp extension/*.{js,html,css} assets/mark.png LICENSE "$stage/"
jq --arg version "$version" '.version=$version' extension/manifest.json > "$stage/manifest.json"
dart compile js --csp --no-source-maps -O2 tool/extension_worker.dart -o "$stage/engine.js"
rm -f "$stage/engine.js.deps"
(cd "$stage" && zip -q ../"${stage##*/}.zip" ./*)
mv "$stage.zip" build/dist/"ThumbCtrl-$version-chrome.zip"
mkdir -p "$out"
rsync -a --delete "$stage/" "$out/"
echo "Load unpacked: $out"
