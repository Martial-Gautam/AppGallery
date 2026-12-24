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
started=$(date +%s)
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:?app dir}" || exit 1
mkdir -p "${2:?out dir}"; out=$(cd "$2" && pwd)
export ABOUT=${ABOUT:-} FIXTURES=$out/fixtures.json OUT=$out FLUTTER_TEST=true UNIT_TEST_ASSETS=$PWD/build/flutter_assets
ENTRY=${ENTRY:-lib/main.dart} PREFS=${PREFS:-'{}'} PARALLEL=${PARALLEL:-$(nproc)}
key=${LLM_KEY:-}; unset LLM_KEY # kept from the app while it runs; its build still shares this step
export PERF="$here/performance.py"
: >"$out/workers.tsv"
if [ "${CAPTURE_MODE:-full}" = preview ]; then key=; fi
if [ -f screenwalk-fixtures.json ]; then
  export FIXTURES="$PWD/screenwalk-fixtures.json"
  key=
fi
[ -n "${LIGHT_PREFS:-}" ] || LIGHT_PREFS=$PREFS
export PREFS
stop() { echo "::error::$*"; exit 1; }
export FAULT_START=${FAULT_START:-startup}
export ASSET_WAIT_MS=${ASSET_WAIT_MS:-60}
[[ $ASSET_WAIT_MS =~ ^([1-5][0-9]|60)$ ]] || stop "asset-wait-ms must be an integer from 10 to 60."
[[ $FAULT_START == startup || $FAULT_START == after-login ]] || stop "fault-start must be startup or after-login."
# ponytail: a fixed 70 minutes, so the gallery is saved within the 90 the
# connect page's workflow allows; a setting when someone needs longer.
export END=$(($(date +%s) + 70 * 60))

APP=$(sed -nE 's/^name: *"?([a-z0-9_]+).*/\1/p' pubspec.yaml); export APP_NAME=$APP # flutter_test needs it
[ -n "$APP" ] || stop "No pubspec.yaml with a name in $PWD. Is this the app's folder?"
grep -qE '^\s+go_router:' pubspec.yaml || stop "AppGallery finds an app's pages through go_router, and $APP doesn't use it yet."
ENTRY=${ENTRY#./}; [ -f "$ENTRY" ] || stop "No $ENTRY. Set 'entry' to the file with main()."

# Test the same isolation command the renderer will use before starting Flutter.
own="--net --pid --fork --mount-proc --kill-child"
if unshare -r $own true 2>/dev/null; then
  ALONE="unshare -r $own"
else
  ALONE="sudo -n unshare $own setpriv --no-new-privs --reuid=$(id -u) --regid=$(id -g) --clear-groups"
  if [ -z "${GITHUB_ACTIONS:-}" ] || ! $ALONE true 2>/dev/null; then
    stop "AppGallery needs Linux network and process isolation. Use a supported GitHub-hosted Ubuntu runner or enable unprivileged Linux namespaces."
  fi
fi
export ALONE

root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
MIGRATIONS=$(find "$root" -type d -path '*supabase/migrations' -not -path '*/node_modules/*' -not -path '*/build/*' | head -1); export MIGRATIONS
echo "app: $APP, database: ${MIGRATIONS:-none found}"

python3 "$PERF" measure "$out" dependencies bash "$here/setup.sh" pub >"$out/pub.log" 2>&1 || { tail -20 "$out/pub.log"; stop "flutter pub get failed"; }
sdk=$(flutter --version --machine 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["flutterRoot"])')
python3 "$PERF" measure "$out" precache timeout -k 10s 5m flutter precache --linux >"$out/precache.log" 2>&1 || echo "::warning::Linux precache incomplete"
export FONTS=$sdk/bin/cache/artifacts/material_fonts TESTER=$sdk/bin/cache/artifacts/engine/linux-x64/flutter_tester
# In a pub workspace these two are kept at the top.
up() { local d=$PWD; until [ -e "$d/$1" ] || [ "$d" = / ]; do d=$(dirname "$d"); done; echo "$d/$1"; }
export PACKAGES; PACKAGES=$(up .dart_tool/package_config.json); lock=$(up pubspec.lock)

t=test/_appgallery; rm -rf "$t"; mkdir -p "$t"; trap 'clean; rm -rf "$t"' EXIT
cp "$here"/{harness,world,schema,sample,interactions}.dart "$here/sample.png" "$t/"
# The lines openers.py adds to this copy of the app go again at the end.
clean() {
  grep -rlZ '^// Added by AppGallery to this copy' lib | xargs -0 -r perl -0777 -pi -e 's|\n// Added by AppGallery to this copy\..*||s'
  echo "import 'sample.dart'; final openers = <String, Opener>{};" >"$t/openers.dart"
}; clean
case $ENTRY in lib/*) main=package:$APP/${ENTRY#lib/};; *) main=../../$ENTRY;; esac
python3 -c 'import sys; print(open(sys.argv[1]).read().replace("package:APP_PACKAGE/APP_ENTRY", sys.argv[2]))' "$here/gallery_test.dart" "$main" >"$t/gallery_test.dart"
has() { grep -q "\"name\": *\"$1\"" "$PACKAGES"; }
since() { # since <package> <version>: whether the app uses that version or a later one
  local v; v=$(grep -A8 "^  $1:" "$lock" | sed -nE 's/ *version: "([0-9.]+).*/\1/p' | head -1)
  [ -n "$v" ] && [ "$(printf '%s\n' "$2" "$v" | sort -V | head -1)" = "$2" ]
}
{ # the phone: what it remembers, such as the sign-in, and whether it is online
  wifi=; since connectivity_plus_platform_interface 2.0.0 && wifi=1
  later=; since shared_preferences_platform_interface 2.4.0 && later=1
  # Firebase starts with no app made yet, so the app's own options make the
  # first. ponytail: before 4.4.3 there are no test helpers, so those apps still
  # stop at Firebase.initializeApp.
  fire=; since firebase_core_platform_interface 4.4.3 && fire=firebase_core_platform_interface up=setup
  since firebase_core_platform_interface 5.3.1 && fire=test
  since firebase_core_platform_interface 6.0.0 && up=setUp
  [ -z "$fire" ] || echo "import 'package:firebase_core_platform_interface/$fire.dart' show MockFirebaseApp, TestFirebaseCoreHostApi;"
  has supabase_flutter && echo "import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;"
  has crypto && echo "import 'dart:convert';
import 'package:crypto/crypto.dart';"
  [ -z "$wifi" ] || echo "import 'dart:async';
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';"
  has shared_preferences && echo "import 'package:shared_preferences/shared_preferences.dart';"
  [ -z "$later" ] || cat <<'DART'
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
  [ -z "$fire" ] || cat <<'DART'
class _Firebase extends MockFirebaseApp {
  @override
  initializeCore() async => [];
  @override
  initializeApp(name, options) async => (await super.initializeApp(name, options))..options = options;
}
DART
  echo 'void store(Map<String, Object> values, {required bool Function() online}) {'
  [ -z "$wifi" ] || echo '  ConnectivityPlatform.instance = _Phone(online);'
  [ -z "$fire" ] || echo "  TestFirebaseCoreHostApi.$up(_Firebase());"
  has shared_preferences && echo '  SharedPreferences.setMockInitialValues(values);'
  [ -z "$later" ] || echo '  SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData(values);'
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
python3 - "$MIGRATIONS" "$out/schema.json" "$t/schema.dart" <<'PY'
import json, subprocess, sys
m, target, reader = sys.argv[1:]
if m:
    if subprocess.run(['dart', reader, m, '--json', target]).returncode == 0: sys.exit()
    print("::warning::could not read the database's migrations; the data will be guesswork")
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
export HOME_FOR_APP; HOME_FOR_APP=$(mktemp -d)
finish_capture() {
  clean
  if [ -d "$t/clock/original/lib" ]; then
    cp -a "$t/clock/original/lib/." lib/ || { echo "::error::Restore sources from $t/clock/original"; exit 1; }
  fi
  rm -rf "$t" "$HOME_FOR_APP"
}
trap finish_capture EXIT
if [ -n "${CAPTURE_TIME:-}" ]; then
  python3 "$here/dart_scan.py" "$CAPTURE_TIME" "$PWD/$t/clock" || stop "Could not prepare capture-time."
fi
page() { # page <state> <route> <name> <seconds>
  local h; h=$(mktemp -d -p "$HOME_FOR_APP")
  # Only what is named here reaches the app, so no keys or tokens do.
  python3 "$PERF" measure "$OUT" "${attempt:-discovery}" $ALONE timeout -k 3 "$4" env -i PATH=/usr/bin:/bin LANG=C.UTF-8 \
    MIGRATIONS="$MIGRATIONS" FIXTURES="$FIXTURES" OUT="$OUT" APP_NAME="$APP_NAME" FONTS="$FONTS" SESSIONS="$SESSIONS" \
    FLUTTER_TEST=true UNIT_TEST_ASSETS="$UNIT_TEST_ASSETS" PREFS="$PREFS" VIEWS="${VIEWS:-412x915x1}" THEME="${THEME:-}" \
    TAP_SECONDS="${TAP_SECONDS:-0}" ASSET_WAIT_MS="$ASSET_WAIT_MS" CAPTURE_TIME="${CAPTURE_TIME:-}" ${LATE:+LATE=1} ROLE="${ROLE:-}" \
    HOME=$h XDG_DATA_HOME=$h XDG_CONFIG_HOME=$h XDG_CACHE_HOME=$h TMPDIR=$h MODE="$1" ONLY="$2" NAME="$3" "$TESTER" --disable-vm-service --enable-checked-mode \
    --enable-software-rendering --skia-deterministic-rendering --non-interactive \
    --packages="$PACKAGES" \
    --flutter-assets-dir=build/flutter_assets build/flutter_assets/kernel_blob.bin
}
failed() { python3 -c 'import json,sys; print(json.dumps({"schemaVersion": 1, "path": sys.argv[1], "failed": int(sys.argv[2])}))' "$1" "$2"; } # a route may hold any character
export -f failed
visit() { # visit <folder> <state> <route>
  local name; name=$([ "$3" = / ] && echo root || echo "${3#/}" | tr / . | sed -E 's/[^A-Za-z0-9_.-]+/_/g')
  local f=$OUT/$1/$name rc=0
  [ -f "$f.json" ] && return
  mkdir -p "$OUT/$1"
  [ "$(date +%s)" -lt "$END" ] || { failed "$3" 124 >"$f.json"; return; } # out of time
  local attempt=capture
  local ROLE="" hint=""
  if [[ -n $POLICY && $2 != signedOut && $3 != +* ]]; then
    hint=$(python3 "$POLICY" hint "$OUT" "$3") || return 1
    if [[ $hint != - ]]; then ROLE=$hint; fi
  fi
  if [[ $3 == +* ]] && [ -s "$OUT/opener_roles.json" ]; then
    ROLE=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' "$OUT/opener_roles.json" "$3")
    [[ " $ROLES " == *" $ROLE "* ]] || ROLE=""
  fi
  go() { # up to six goes: a page left half tapped goes on where it stopped
    for _ in 1 2 3 4 5 6; do
      page "$2" "$3" "$name" "$SECONDS_EACH" >>"$f.log" 2>&1; rc=$?
      attempt=retry-resume
      [ -f "$f.json" ] && grep -q '"done":false' "$f.json" && [ "$(date +%s)" -lt "$END" ] || break
    done
  }
  local late_first=
  # A selected role replaces the original LATE=1 role retry. Preserve its
  # signed-in startup data, including the lookup lists used by Empty forms.
  if [[ -n $hint && $hint != - ]] || {
      [[ $FAULT_START == after-login && $2 =~ ^(error|offline|loading)$ ]] &&
      grep -q '"reached":true' "$OUT/full/$name.json" 2>/dev/null &&
      grep -q '"reached":false' "$OUT/signedOut/$name.json" 2>/dev/null
    }; then
    late_first=yes
    LATE=1 go "$@"
    if ! grep -q '"reached":true' "$f.json" 2>/dev/null; then
      rm -f "$f.json"
      attempt=retry-startup
      [[ -z $hint ]] || ROLE=""
      go "$@"
    fi
  else
    go "$@"
  fi
  # Turned away? Let the trouble start after the app has opened, then try as
  # someone with another role. The first answer stands if none gets in.
  if [ "$2" != signedOut ] && grep -q '"reached":false' "$f.json" 2>/dev/null; then
    cp "$f.json" "$f.first"; local r
    for r in "" $ROLES; do
      if [ -n "$r" ]; then
        [[ $hint != - && $r != "$hint" ]] || continue
        attempt=retry-role
      else
        [[ -z $late_first && $2 =~ error|offline|loading ]] || continue
        attempt=retry-late
      fi
      rm -f "$f.json"; LATE=1 ROLE=$r go "$@"
      grep -q '"reached":true' "$f.json" 2>/dev/null && break
    done
    if grep -q '"reached":true' "$f.json" 2>/dev/null; then rm "$f.first"; else mv "$f.first" "$f.json"; fi
  fi
  [ -f "$f.json" ] || failed "$3" "$rc" >"$f.json"
}
export -f page visit
# Every on/off feature switch in the code is turned on, or its pages stay
# hidden. If the app then cannot start, the switch that blocks it is left out.
given=" $(tr '\n=' '  ' <<<"${DEFINES:-}") "
flags=$(grep -rhzoE "bool\.fromEnvironment\(\s*'[A-Za-z0-9_]+'" lib | tr '\0' '\n' | grep -oE "'[^']+'" | tr -d "'" | sort -u | while read -r f; do [[ $given == *" $f "* ]] || echo "$f"; done)
build() {
  python3 "$PERF" measure "$out" build flutter build bundle --no-pub "${defines[@]}" $([ $# = 0 ] || printf -- '--dart-define=%s=true ' "$@") --debug --target-platform linux-x64 \
    -t "$t/gallery_test.dart" >"$out/build.log" 2>&1 || return 1
}
broken() { grep -m 20 -A 2 "Error" "$out/build.log"; stop "the app did not compile"; }
starts() { rm -f "$out/paths.txt"; page full "" "" 60 >"$out/paths.log" 2>&1; [ -f "$out/paths.txt" ]; }
if [ -f "$out/flags.txt" ] && [ -f "$out/paths.txt" ]; then build $(cat "$out/flags.txt") || broken
else
  on=$flags
  if ! { build $on && starts; }; then
    for f in $flags; do
      on=$(echo "$flags" | grep -vx "$f"); build $on && starts && { echo "left out $f: the app cannot start with it"; break; }
    done
  fi
  [ -f "$out/paths.txt" ] || { on=; build || broken; starts; }
  echo "$on" >"$out/flags.txt"
fi
[ -f "$out/paths.txt" ] || { tail -30 "$out/paths.log"; stop "the app did not start, so its pages could not be listed"; }
[ -z "${ROUTES:-}" ] || printf '%s' "${ROUTES// /$'\n'}" >"$out/paths.txt"
echo "switches on:" $(cat "$out/flags.txt")
PARALLEL=$(python3 "$PERF" workers "$out" "$PARALLEL") || stop "Could not determine capture parallelism."
echo "pages: $(sed -e '$a\' "$out/paths.txt" | wc -l), $PARALLEL at a time"

sizes=${SIZES:-"412x915x1 360x640x1 800x1280x1 915x412x1 412x915x2"}; base=${sizes%% *}
run() { # run <folder> <state>, with VIEWS and THEME set
  local from=$SECONDS
  PARALLEL=$(python3 "$PERF" workers "$out" "$PARALLEL") || stop "Could not update capture parallelism."
  local queue=$out/${LIST:-paths.txt}
  if [[ $1 != full && $1 != signedOut && $PARALLEL -gt 1 ]]; then
    python3 "$here/capture_queue.py" order "$out" "${LIST:-paths.txt}" >"$out/queue.txt" && queue=$out/queue.txt
  fi
  while IFS= read -r p || [ -n "$p" ]; do printf '%s\0' "$1" "$2" "$p"; done <"$queue" |
    SECONDS_EACH=$((${TAP_SECONDS:-0} * 2 + 40)) xargs -0 -P "$PARALLEL" -n 3 bash -c 'visit "$0" "$1" "$2"'
  printf '%s\t%d\t0\n' "elapsed-$1${LIST:+-openers}" "$((SECONDS - from))" >>"$out/workers.tsv"
  echo "$1${LIST:+, straight from the code}: $((SECONDS - from)) s"
  [ "$(date +%s)" -lt "$END" ] || echo "::warning::Out of time: $1 has only the pages made so far. Give fewer sizes in 'sizes' for a whole gallery."
}
if [ -n "$key" ] && [ -n "$MIGRATIONS" ]; then
  # One quick look to learn which data the app asks for, then make that data.
  VIEWS=$base run full full
  LLM_KEY=$key python3 "$here/make_fixtures.py" "$root" "$PWD" "$out" || echo "::warning::sample data is incomplete; plain rows fill the gaps"
  rm -rf "$out/full"
fi
export TAP_SECONDS=${TAP_SECONDS:-90}
if [ "${CAPTURE_MODE:-full}" = preview ]; then sizes=$base; fi
export POLICY=""
if [[ ${SCREENWALK_SCENARIOS:-false} == true && ${CAPTURE_MODE:-full} != preview ]]; then
  POLICY="$here/scenarios.py"
  python3 "$POLICY" prepare "$out" $ROLES || stop "Invalid Flutter scenarios."
fi
if [[ ${CAPTURE_MODE:-full} == incremental && -n ${ROUTE_ARCHIVE:-} && -f "$out/route-inputs.json" && -z $key ]]; then
  python3 "$here/selective.py" restore "$out" "$ROUTE_ARCHIVE" || stop "Could not safely stage route reuse."
else
  unset ROUTE_ARCHIVE
fi
VIEWS=$sizes run full full
# A page whose address names a section, such as /settings/privacy, is one page
# for each section the taps led to.
if python3 "$here/sections.py" "$out"; then VIEWS=$sizes run full full; fi
if [ "${CAPTURE_MODE:-full}" != preview ]; then
  for s in signedOut empty error offline loading; do VIEWS=$base run $s $s; done
  # What tapping could not reach is opened straight from the app's own code.
  rm -f "$out"/full*/_[0-9]* "$out"/openers*.txt; ready=
  if python3 "$here/openers.py" "$PWD" "$out" && [ -s "$out/openers.txt" ]; then
    for _ in 1 2 3 4 5 6 7 8; do
      build $(cat "$out/flags.txt") && ready=yes && break
      cp "$out/build.log" "$out/openers.log"
      python3 "$here/openers.py" "$PWD" "$out" "$out/build.log" || break
    done
  fi
  [[ -z $POLICY || -n $ready ]] || stop "Flutter scenarios failed to build. Check openers.log."
  # Without them the gallery is what tapping found.
  [ "$ready" ] || { clean; rm -f "$out/openers.txt"; build $(cat "$out/flags.txt"); }
  [ ! -s "$out/openers.txt" ] || LIST=openers.txt TAP_SECONDS=30 VIEWS=$sizes run full full
  [ -z "$POLICY" ] || python3 "$POLICY" verify "$out" || stop "Flutter scenario capture failed."
  VIEWS=$base THEME=light PREFS=$LIGHT_PREFS run full_light full
  [ ! -s "$out/openers.txt" ] || LIST=openers.txt TAP_SECONDS=30 VIEWS=$base THEME=light PREFS=$LIGHT_PREFS run full_light full
fi
# Fewer colours, same look: about a third of the size.
if [[ -n ${ROUTE_ARCHIVE:-} ]]; then
  python3 "$here/selective.py" save "$out" "$out/pending-routes.zip"
fi
compress_start=$SECONDS
rm -f "$out/compression.json"
if command -v pngquant >/dev/null; then
  python3 "$here/capture_queue.py" compress "$out" "$PARALLEL" || stop "Could not process capture images."
fi
printf 'elapsed-compression\t%d\t0\n' "$((SECONDS - compress_start))" >>"$out/workers.tsv"
python3 "$PERF" measure "$out" package python3 "$here/pack.py" "$out" "$PWD" "$started" || exit 1
python3 "$PERF" finish "$out" "$started" "$PARALLEL" || exit 1
if [[ -n ${ROUTE_ARCHIVE:-} ]]; then
  python3 "$here/selective.py" publish "$out" "$ROUTE_ARCHIVE"
fi
