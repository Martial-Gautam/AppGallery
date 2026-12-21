#!/bin/bash
# android/make.sh <app dir> <out dir> — the Android twin of make.sh, for apps
# in Jetpack Compose. So far it finds the app module and checks the tools; the
# build and the pictures come in the next steps of plan 6.
#
# Settings, all optional: MODULE, the Gradle path of the app module (:app).
set -uo pipefail
cd "${1:?app dir}" || exit 1
mkdir -p "${2:?out dir}"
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
uses 'navigation-compose|navigation\.compose' && nav="Navigation Compose"
uses 'navigation3' && nav="Navigation 3"
[ -n "$nav" ] || stop "Screenwalk finds an Android app's screens through Navigation Compose or Navigation 3, and $MODULE uses neither yet."

java=$(java -version 2>&1 | sed -nE 's/.* version "([0-9]+).*/\1/p' | head -1)
[ "${java:-0}" -ge 17 ] 2>/dev/null || stop "Building Android apps needs Java 17 or later, and this runner has ${java:-none}."
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$(sed -n 's/^sdk\.dir=//p' local.properties 2>/dev/null)}}
[ -d "$sdk" ] || stop "Building Android apps needs the Android SDK. Set ANDROID_HOME to where it is."

echo "app: $MODULE, navigation: $nav, Java $java, SDK $sdk"
stop "Screenwalk found this Android app. Pictures of Android apps come in a later release."
