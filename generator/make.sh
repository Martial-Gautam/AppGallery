#!/bin/bash
# make.sh <app dir> <out dir> — pictures of every page of a Flutter app, in
# every state, as <out dir>/gallery.zip.
#
# Compiles the app once, then opens each page in its own process with a time
# limit, so a stuck page costs one page. Finished pages are skipped. Writes to
# the app dir: build/ and test/appgallery/. Give it a copy, not your own work.
#
# Settings, all optional (action.yml explains them): ABOUT, ENTRY, DEFINES,
# PREFS, LIGHT_PREFS, LLM_KEY, SIZES, PARALLEL, and ROUTES to make only some.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:?app dir}" || exit 1
mkdir -p "${2:?out dir}"; out=$(cd "$2" && pwd)
export ABOUT=${ABOUT:-} FIXTURES=$out/fixtures.json OUT=$out FLUTTER_TEST=true UNIT_TEST_ASSETS=$PWD/build/flutter_assets
ENTRY=${ENTRY:-lib/main.dart} PREFS=${PREFS:-'{}'} PARALLEL=${PARALLEL:-$(nproc)}
key=${LLM_KEY:-}; unset LLM_KEY # the app's own code never sees it
[ -n "${LIGHT_PREFS:-}" ] || LIGHT_PREFS=$PREFS
export PREFS
stop() { echo "::error::$*"; exit 1; }

APP=$(sed -nE 's/^name: *"?([a-z0-9_]+).*/\1/p' pubspec.yaml); export APP_NAME=$APP # flutter_test needs it
[ -n "$APP" ] || stop "No pubspec.yaml with a name in $PWD. Is this the app's folder?"
grep -qE '^  go_router:' pubspec.yaml || stop "AppGallery finds an app's pages through go_router, and $APP doesn't use it yet."
[ -f "$ENTRY" ] || stop "No $ENTRY. Set 'entry' to the file with main()."

root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
MIGRATIONS=$(find "$root" -type d -path '*supabase/migrations' -not -path '*/node_modules/*' -not -path '*/build/*' | head -1); export MIGRATIONS
echo "app: $APP, database: ${MIGRATIONS:-none found}"

flutter pub get >"$out/pub.log" 2>&1 || { tail -20 "$out/pub.log"; stop "flutter pub get failed"; }
sdk=$(flutter --version --machine 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["flutterRoot"])')
flutter precache --linux >/dev/null 2>&1
export FONTS=$sdk/bin/cache/artifacts/material_fonts TESTER=$sdk/bin/cache/artifacts/engine/linux-x64/flutter_tester
# With no network at all where the system allows it. The app's requests are
# answered inside the process either way.
export ALONE=; unshare -rn true 2>/dev/null && ALONE="unshare -rn"

t=test/appgallery; rm -rf "$t"; mkdir -p "$t"; trap 'rm -rf "$t"' EXIT
cp "$here"/{harness,world,schema}.dart "$here/sample.png" "$t/"
sed "s|APP_PACKAGE/APP_ENTRY|$APP/${ENTRY#lib/}|" "$here/gallery_test.dart" >"$t/gallery_test.dart"
has() { grep -q "\"name\": *\"$1\"" .dart_tool/package_config.json; }
{ # the phone: what it remembers, such as the sign-in, and whether it is online
  wifi=; [ "$(grep -A8 '^  connectivity_plus_platform_interface:' pubspec.lock | sed -nE 's/ *version: "([0-9]+).*/\1/p')" -ge 2 ] 2>/dev/null && wifi=1
  has supabase_flutter && echo "import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;"
  has crypto && echo "import 'dart:convert';
import 'package:crypto/crypto.dart';"
  [ -z "$wifi" ] || echo "import 'dart:async';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';"
  has shared_preferences && cat <<'DART'
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
DART
  [ -z "$wifi" ] || cat <<'DART'
final _changes = StreamController<List<ConnectivityResult>>.broadcast();
class _Phone extends ConnectivityPlatform {
  _Phone(this.online);
  final bool Function() online;
  List<ConnectivityResult> get now => [online() ? ConnectivityResult.wifi : ConnectivityResult.none];
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => now;
  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _changes.stream;
}
DART
  echo 'void store(Map<String, Object> values, {required bool Function() online}) {'
  [ -z "$wifi" ] || echo '  ConnectivityPlatform.instance = _Phone(online);'
  has shared_preferences && echo '  SharedPreferences.setMockInitialValues(values);
  SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData(values);'
  echo '}
void networkChanged() {'
  [ -z "$wifi" ] || echo '  _changes.add((ConnectivityPlatform.instance as _Phone).now);'
  echo '}
/// The answer that proves a live connection was understood.
String accept(String key) =>'
  if has crypto; then echo "    base64.encode(sha1.convert(utf8.encode('\${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11')).bytes);"; else echo "    '';"; fi
  echo '/// For an app that keeps its sign-in somewhere other than its settings.
Future<void> signIn(String session) async {'
  has supabase_flutter && echo '  final auth = Supabase.instance.client.auth;
  if (auth.currentUser == null) await auth.recoverSession(session);'
  echo '}'
} >"$t/phone.dart"
python3 - "$MIGRATIONS" "$out/schema.json" "$t/schema.dart" <<'PY' || stop "could not read the database's migrations"
import json, subprocess, sys
m, target, reader = sys.argv[1:]
if m: sys.exit(subprocess.run(['dart', reader, m, '--json', target]).returncode)
json.dump(dict(tables={}, allowed={}, reads=[], required={}, functions={}, refs={}, keys={}, patterns={}, account=None), open(target, 'w'))
PY

export ROLES; ROLES=$(python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); print(*[r for r in s["allowed"].get("%s.role" % s["account"], []) if r.isidentifier()][:4])' "$out/schema.json")

# A made-up Supabase address and key, when the app takes them at build time.
defines=()
for n in $(grep -rhzoE "String\.fromEnvironment\(\s*'SUPABASE[A-Z_]*'" lib | tr '\0' '\n' | grep -oE 'SUPABASE[A-Z_]*' | sort -u); do
  case $n in *URL*) defines+=("--dart-define=$n=https://sample.supabase.co");; *) defines+=("--dart-define=$n=sample-key");; esac
done
while IFS= read -r d; do [ -z "${d// }" ] || defines+=("--dart-define=$d"); done <<<"${DEFINES:-}"
# Where supabase_flutter keeps a sign-in, for each project the code names.
export SESSIONS; SESSIONS=$( { echo sample; grep -rhoE 'https://[a-z0-9-]+\.supabase\.co' lib | sed 's|https://||; s|\..*||'; printf '%s\n' "${DEFINES:-}" | grep -oE 'https?://[A-Za-z0-9-]+' | sed 's|.*//||'; } | sort -u | sed 's/.*/sb-&-auth-token/' | tr '\n' ' ')

# Anything the app saves goes to a folder of its own, not the person's home.
export HOME_FOR_APP; HOME_FOR_APP=$(mktemp -d); trap 'rm -rf "$t" "$HOME_FOR_APP"' EXIT
page() { # page <state> <route> <name> <seconds>
  local h; h=$(mktemp -d -p "$HOME_FOR_APP")
  HOME=$h XDG_DATA_HOME=$h XDG_CONFIG_HOME=$h XDG_CACHE_HOME=$h TMPDIR=$h MODE=$1 ONLY=$2 NAME=$3 timeout -k 3 "$4" $ALONE "$TESTER" --disable-vm-service --enable-checked-mode \
    --enable-software-rendering --skia-deterministic-rendering --non-interactive \
    --packages=.dart_tool/package_config.json \
    --flutter-assets-dir=build/flutter_assets build/flutter_assets/kernel_blob.bin
}
visit() { # visit <folder> <state> <route>
  local name; name=$([ "$3" = / ] && echo root || echo "${3#/}" | tr / . | sed -E 's/[^A-Za-z0-9_.]+/_/g')
  local f=$OUT/$1/$name rc=0
  [ -f "$f.json" ] && return
  mkdir -p "$OUT/$1"
  go() { # up to six goes: a page left half tapped goes on where it stopped
    for _ in 1 2 3 4 5 6; do
      page "$2" "$3" "$name" "$SECONDS_EACH" >>"$f.log" 2>&1; rc=$?
      [ -f "$f.json" ] && grep -q '"done":false' "$f.json" || break
    done
  }
  go "$@"
  # Turned away? Let the trouble start after the app has opened, then try as
  # someone with another role. The first answer stands if none gets in.
  if [ "$2" != signedOut ] && grep -q '"reached":false' "$f.json" 2>/dev/null; then
    cp "$f.json" "$f.first"; local r
    for r in "" $ROLES; do
      [ -n "$r" ] || [[ $2 =~ error|offline|loading ]] || continue
      rm -f "$f.json"; LATE=1 ROLE=$r go "$@"
      grep -q '"reached":true' "$f.json" 2>/dev/null && break
    done
    if grep -q '"reached":true' "$f.json" 2>/dev/null; then rm "$f.first"; else mv "$f.first" "$f.json"; fi
  fi
  [ -f "$f.json" ] || echo "{\"path\":\"$3\",\"failed\":$rc}" >"$f.json"
}
export -f page visit
# Every on/off feature switch in the code is turned on, or its pages stay
# hidden. If the app then cannot start, the switch that blocks it is left out.
given=" $(tr '\n=' '  ' <<<"${DEFINES:-}") "
flags=$(grep -rhzoE "bool\.fromEnvironment\(\s*'[A-Za-z0-9_]+'" lib | tr '\0' '\n' | grep -oE "'[^']+'" | tr -d "'" | sort -u | while read -r f; do [[ $given == *" $f "* ]] || echo "$f"; done)
build() {
  flutter build bundle "${defines[@]}" $([ $# = 0 ] || printf -- '--dart-define=%s=true ' "$@") --debug --target-platform linux-x64 \
    -t "$t/gallery_test.dart" >"$out/build.log" 2>&1 || { grep -m 20 -A 2 "Error" "$out/build.log"; stop "the app did not compile"; }
}
starts() { rm -f "$out/paths.txt"; page full "" "" 60 >"$out/paths.log" 2>&1; [ -f "$out/paths.txt" ]; }
if [ -f "$out/flags.txt" ] && [ -f "$out/paths.txt" ]; then build $(cat "$out/flags.txt")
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
[ -f "$out/paths.txt" ] || { tail -30 "$out/paths.log"; stop "the app did not start, so its pages could not be listed"; }
[ -z "${ROUTES:-}" ] || printf '%s' "${ROUTES// /$'\n'}" >"$out/paths.txt"
echo "switches on:" $(cat "$out/flags.txt")
echo "pages: $(sed -e '$a\' "$out/paths.txt" | wc -l), $PARALLEL at a time"

base=412x915x1
sizes=${SIZES:-"$base 360x640x1 800x1280x1 915x412x1 412x915x2"}
run() { # run <folder> <state>, with VIEWS and THEME set
  local from=$SECONDS
  sed -e '$a\' "$out/paths.txt" | sed "s|^|$1 $2 |" | SECONDS_EACH=$((${TAP_SECONDS:-0} * 2 + 40)) xargs -P "$PARALLEL" -L 1 bash -c 'visit "$0" "$1" "$2"'
  echo "$1: $((SECONDS - from)) s"
}
if [ -n "$key" ] && [ -n "$MIGRATIONS" ]; then
  # One quick look to learn which data the app asks for, then make that data.
  VIEWS=$base run full full
  LLM_KEY=$key python3 "$here/make_fixtures.py" "$root" "$PWD" "$out" || echo "::warning::sample data is incomplete; plain rows fill the gaps"
  rm -rf "$out/full"
fi
export TAP_SECONDS=${TAP_SECONDS:-90}
VIEWS=$sizes run full full
# A page whose address names a section, such as /settings/privacy, is one page
# for each section the taps led to.
if python3 "$here/sections.py" "$out"; then VIEWS=$sizes run full full; fi
for s in signedOut empty error offline loading; do VIEWS=$base run $s $s; done
VIEWS=$base THEME=light PREFS=$LIGHT_PREFS run full_light full
# Fewer colours, same look: about a third of the size.
command -v pngquant >/dev/null && find "$out" -name '*.png' -print0 | xargs -0 -P "$PARALLEL" -n 20 pngquant --ext .png --force --skip-if-larger --quality 75-100 2>/dev/null
python3 "$here/score.py" "$out"
python3 "$here/pack.py" "$out" "$PWD"
