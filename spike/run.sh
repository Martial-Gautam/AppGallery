#!/bin/bash
# run.sh <repo> <work dir> <out dir> "<states>" [parallel] — every route in
# every state. Compiles the app once, then opens each page in its own process
# (30 s cap), so a stuck page costs one page. Finished pages are skipped.
# Works on a clone; the app's own folder is never written to.
set -u
repo=$1 work=$2 out=$3 modes=$4 n=${5:-4}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$work" "$out"; c=$work/app
[ -d "$c" ] || { git clone -q --depth 1 "file://$repo" "$c" && (cd "$c" && flutter pub get >/dev/null 2>&1); }
mkdir -p "$c/test/spike" && cp "$here"/{harness,world,schema,gallery_test}.dart "$here/sample.png" "$c/test/spike/"
cd "$c" || exit 1
sdk=$(flutter --version --machine 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["flutterRoot"])')
export APP_NAME=$(sed -n "s/^name: *//p" pubspec.yaml) OUT=$out EXIT=1 FLUTTER_TEST=true UNIT_TEST_ASSETS=$c/build/flutter_assets
export TESTER=$sdk/bin/cache/artifacts/engine/linux-x64/flutter_tester
page() {
  MODE=$1 ONLY=${2:-} timeout -k 3 30 "$TESTER" --disable-vm-service --enable-checked-mode \
    --enable-software-rendering --skia-deterministic-rendering --non-interactive --use-test-fonts \
    --disable-asset-fonts --packages=.dart_tool/package_config.json \
    --flutter-assets-dir=build/flutter_assets build/flutter_assets/kernel_blob.bin
}
visit() {
  local name; name=$([ "$2" = / ] && echo root || echo "${2#/}" | sed -E 's/[^A-Za-z0-9_]+/_/g')
  [ -f "$OUT/$1/$name.json" ] && return
  mkdir -p "$OUT/$1"; page "$1" "$2" >"$OUT/$1/$name.log" 2>&1; local rc=$?
  [ -f "$OUT/$1/$name.json" ] || echo "{\"path\":\"$2\",\"failed\":$rc}" >"$OUT/$1/$name.json"
}
export -f page visit
# Every on/off feature switch in the code is turned on, or its pages stay
# hidden. If the app then cannot start, the switch that blocks it is left out.
flags=$(grep -rhzoE "bool\.fromEnvironment\(\s*'[A-Za-z0-9_]+'" lib | tr '\0' '\n' | grep -oE "'[^']+'" | tr -d "'" | sort -u)
build() {
  flutter build bundle $(printf -- '--dart-define=%s=true ' "$@") --debug --target-platform linux-x64 \
    -t test/spike/gallery_test.dart >"$out/build.log" 2>&1 || { tail -20 "$out/build.log"; exit 1; }
}
starts() { rm -f "$out/paths.txt"; page full "" >"$out/paths.log" 2>&1; [ -f "$out/paths.txt" ]; }
if [ -f "$out/flags.txt" ]; then build $(cat "$out/flags.txt")
else
  on=$flags; build $on
  if ! starts; then
    for f in $flags; do
      on=$(echo "$flags" | grep -vx "$f"); build $on
      starts && { echo "left out $f: the app cannot start with it"; break; }
    done
  fi
  [ -f "$out/paths.txt" ] || { on=; build; starts; }
  echo "$on" >"$out/flags.txt"
fi
[ -f "$out/paths.txt" ] || { echo "could not list routes"; tail -20 "$out/paths.log"; exit 1; }
echo "switches on:" $(cat "$out/flags.txt")
for m in $modes; do sed -e '$a\' "$out/paths.txt" | sed "s|^|$m |"; done |
  xargs -P "$n" -L 1 bash -c 'visit "$0" "$1"'
echo "run finished"
