#!/bin/bash
# Check how android/make.sh finds the app module and its navigation library.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/sdk"
export ANDROID_HOME=$work/sdk

app() { # app <name> <module>…: a project whose modules apply the app plugin
  local d=$work/$1; shift
  mkdir -p "$d/gradle"
  echo 'include(":app")' >"$d/settings.gradle.kts"
  echo 'plugins { alias(libs.plugins.android.application) apply false }' >"$d/build.gradle.kts"
  echo 'navigation3-runtime = { module = "androidx.navigation3:navigation3-runtime" }' >"$d/gradle/libs.versions.toml"
  for m; do mkdir -p "$d/$m"; echo 'plugins { alias(libs.plugins.android.application) }' >"$d/$m/build.gradle.kts"; done
}
run() { # run <project> <expected line>
  bash "$here/make.sh" "$work/$1" "$work/out" >"$work/log" 2>&1 && { cat "$work/log"; return 1; }
  grep -F "$2" "$work/log" || { cat "$work/log"; return 1; }
}

mkdir -p "$work/empty"
run empty "No pubspec.yaml or settings.gradle"
app one app
run one "app: :app, navigation: Navigation 3"
app two app wear
mkdir -p "$work/two/core"; echo 'plugins { id("com.android.library") }' >"$work/two/core/build.gradle"
run two "several app modules: :app :wear"
MODULE=wear run two "app: :wear"
MODULE=core run two ":core is not an Android app module"
app plain app
rm "$work/plain/gradle/libs.versions.toml"
run plain "uses neither yet"
echo "Detection checks passed"
