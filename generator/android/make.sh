#!/bin/bash
# android/make.sh <app dir> <out dir> — the Android twin of make.sh, for apps
# in Jetpack Compose with Navigation 3 or Navigation Compose. Run on a copy.
#
# Settings, all optional: MODULE, the Gradle path of the app module (:app), and
# DEFINES, one NAME=value a line, passed to Gradle as -P properties.
set -uo pipefail
started=$(date +%s)
unset LLM_KEY
here=$(cd "$(dirname "$0")" && pwd)
cd "${1:?app dir}" || exit 1
mkdir -p "${2:?out dir}" && out=$(cd "$2" && pwd) || exit 1
stop() { echo "::error::$*"; exit 1; }

[ -f settings.gradle ] || [ -f settings.gradle.kts ] ||
  stop "No pubspec.yaml or settings.gradle in $PWD. Set 'app-dir' to the folder with one of them."

# Modules that apply the Android application plugin, as Gradle paths (:app).
# Plugin lines ending in "apply false" only declare it, as root build files do.
apps=$(find . -mindepth 2 -maxdepth 4 \( -name build -o -name buildSrc -o -name build-logic -o -name .gradle \) -prune -o \
         \( -name build.gradle -o -name build.gradle.kts \) -print |
       xargs -r -d "\n" grep -lE '\b(id|alias|apply plugin)\b.*(com\.android\.application|android[.-]application)' |
       xargs -r -d "\n" grep -LE '(com\.android\.application|android[.-]application).*apply false' |
       xargs -r -d "\n" -n1 dirname | sed 's|^\./|:|; s|/|:|g' | sort)
if [ -n "${MODULE:-}" ]; then
  MODULE=:${MODULE#:}
  grep -qxF "$MODULE" <<<"$apps" || stop "$MODULE is not an Android app module here. App modules found: $(echo ${apps:-none})."
else
  [ -n "$apps" ] || stop "No Android app module in $PWD. Screenwalk looks for a module that applies com.android.application."
  [ "$(wc -l <<<"$apps")" = 1 ] || stop "This project has several app modules: $(echo $apps). Set 'module' to the one to picture."
  MODULE=$apps
fi

# Screens are found through the navigation library, as go_router is for Flutter.
gradle=$(find . \( -name build -o -name .gradle \) -prune -o \( -name '*.gradle' -o -name '*.gradle.kts' -o -name '*.toml' \) -print)
uses() { xargs -r -d "\n" grep -lE "$1" <<<"$gradle" | grep -q .; }
nav=
uses 'activity-compose|activity\.compose' && nav="Compose tabs"
uses 'navigation-compose|navigation\.compose' && nav="Navigation Compose"
uses 'navigation3' && nav="Navigation 3"
[ -n "$nav" ] || stop "Screenwalk finds an Android app's screens through Navigation Compose or Navigation 3, and $MODULE uses neither yet."

java=$(java -version 2>&1 | sed -nE 's/.* version "([0-9]+).*/\1/p' | head -1)
[ "${java:-0}" -ge 17 ] 2>/dev/null || stop "Building Android apps needs Java 17 or later, and this runner has ${java:-none}."
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$(sed -n 's/^sdk\.dir=//p' local.properties 2>/dev/null)}}
[ -d "$sdk" ] || stop "Building Android apps needs the Android SDK. Set ANDROID_HOME to where it is."

echo "app: $MODULE, navigation: $nav, Java $java, SDK $sdk"
export ANDROID_HOME="$sdk"
read -ra sizes <<<"${SIZES:-412x915x1 800x1280x1 412x915x2}"
for size in "${sizes[@]}"; do
  [[ $size =~ ^[1-9][0-9]*x[1-9][0-9]*x([1-9][0-9]*(\.[0-9]+)?|0\.[0-9]*[1-9][0-9]*)$ ]] ||
    stop "Invalid Android size. Use width x height x text scale, for example 412x915x1."
done
[ "${#sizes[@]}" -gt 0 ] || stop "Provide at least one Android size."

# Check isolation before running any build code. Keep the hosted fallback
# unprivileged, with the same namespace boundaries as Flutter capture.
ns=(--net --pid --fork --mount-proc --kill-child)
alone=(unshare -r "${ns[@]}")
drop=()
if ! "${alone[@]}" true 2>/dev/null; then
  drop=(setpriv --no-new-privs --reuid="$(id -u)" --regid="$(id -g)" --clear-groups)
  alone=(sudo -n unshare "${ns[@]}" "${drop[@]}")
  if [ -z "${GITHUB_ACTIONS:-}" ] || ! "${alone[@]}" true 2>/dev/null; then
    stop "Android capture requires Linux network and process isolation."
  fi
fi
work=$(mktemp -d) || exit 1
trap 'rm -rf "$work"' EXIT
perf="$here/../performance.py"
: >"$out/workers.tsv"
workers=$(python3 "$perf" workers "$out" "${PARALLEL:-$(nproc)}" android) || stop "Could not determine Gradle parallelism."
if [ "${CAPTURE_MODE:-full}" = preview ]; then sizes=("${sizes[0]}"); fi
mkdir "$work/sdk" "$work/home" || exit 1
runner=()
if [ -f screenwalk-fixtures.json ]; then
  dart compile exe "$here/fixtures.dart" -o "$work/fixtures" || stop "Android Supabase fixtures require the Dart SDK."
  runner=("$work/fixtures" "$PWD")
  # Bring up only lo in the new namespace, then drop privileges before app code.
  loop=(/bin/sh -c '/usr/sbin/ip link set lo up && exec "$@"' loopback)
  if [ "${#drop[@]}" = 0 ]; then
    alone+=( "${loop[@]}" )
  else
    alone=(sudo -n unshare "${ns[@]}" "${loop[@]}" "${drop[@]}")
  fi
fi
if [ -f screenwalk-arguments.json ]; then
  cp screenwalk-arguments.json "$work/arguments.json" || stop "Could not read the sample navigation arguments."
fi

# The build needs the network, so it runs here, outside the isolation the
# pictures will use, like flutter pub get in make.sh.
[ -x gradlew ] || stop "Screenwalk builds Android apps with the project's Gradle wrapper. Add gradlew to $PWD."
props=(); while IFS= read -r l; do [ -n "$l" ] && props+=("-P$l"); done <<<"${DEFINES:-}"
if [[ ${SCREENWALK_SCENARIOS:-false} == true && ${CAPTURE_MODE:-full} != preview ]]; then
  mkdir "$work/src" && cp -R "$here/src/." "$work/src/" && python3 "$here/../scenarios.py" android "$work/src/screenwalk/Reference.kt" || stop "Failed to prepare Android scenarios."
  source_dir=$work/src
else
  source_dir=$here/src
fi
SCREENWALK_SRC=$source_dir python3 "$perf" measure "$out" build timeout -k 15 40m ./gradlew --max-workers="$workers" --init-script "$here/screenwalk.init.gradle" "${props[@]}" "$MODULE:writeScreenwalkClasspath" >"$out/gradle.log" 2>&1 ||
  { tail -30 "$out/gradle.log"; stop "The Gradle build of $MODULE failed. The end of its log is above."; }
dir=${MODULE#:}; dir=${dir//://}
classpath=$(cat "$dir/build/screenwalk.classpath") || stop "Gradle did not write the test classpath."
java_bin=$(command -v java)
# Robolectric resolves the app's files from the module folder.
(cd "$dir" && python3 "$perf" measure "$out" sdk timeout -k 5 10m java -cp "$classpath" screenwalk.FetchKt "$work/sdk") >>"$out/gradle.log" 2>&1 ||
  { tail -20 "$out/gradle.log"; stop "Robolectric's Android jar could not be downloaded."; }
tail -1 "$out/gradle.log"
echo "Build and SDK preparation: $SECONDS s"
if [[ ${CAPTURE_MODE:-full} == incremental && -n ${ROUTE_ARCHIVE:-} && -f "$out/route-inputs.json" ]]; then
  python3 "$here/../compose_reuse.py" restore "$work" "$ROUTE_ARCHIVE" "$out/route-inputs.json" || exit 1
else
  unset ROUTE_ARCHIVE
fi
capture=$SECONDS
(cd "$dir" && python3 "$perf" measure "$out" capture "${alone[@]}" timeout -k 5 5m env -i PATH=/usr/bin:/bin LANG=C.UTF-8 \
  CAPTURE_MODE="${CAPTURE_MODE:-full}" NAVIGATION="$nav" SCREENWALK_SCENARIOS="${SCREENWALK_SCENARIOS:-false}" \
  HOME="$work/home" TMPDIR="$work/home" OUT="$work" SIZES="${sizes[*]}" \
  "${runner[@]}" "$java_bin" -Xmx2g -Djava.awt.headless=true -Duser.home="$work/home" -Djava.io.tmpdir="$work/home" \
  -Drobolectric.dependency.dir="$work/sdk" -Droborazzi.test.record=true \
  -cp "$classpath" org.junit.runner.JUnitCore screenwalk.Gallery) \
  >"$out/capture.log" 2>&1 || {
    rc=$?
    [ "$rc" != 124 ] && [ "$rc" != 137 ] || stop "Android capture exceeded five minutes."
    stop "Offline Android capture failed. See capture.log for the JUnit result."
  }
echo "Offline capture: $((SECONDS - capture)) s"
python3 "$perf" measure "$out" package python3 "$here/../pack.py" "$work" "$PWD" "$started" --android || exit 1
cp "$work/report.json" "$work/gallery.zip" "$out/" || exit 1
if [[ -n ${ROUTE_ARCHIVE:-} ]]; then
  python3 "$here/../compose_reuse.py" save "$work" "$ROUTE_ARCHIVE" "$out/route-inputs.json" || exit 1
  if [ -f "$work/selective.json" ]; then cp "$work/selective.json" "$out/" || exit 1; fi
fi
python3 "$perf" finish "$out" "$started" "$workers"
