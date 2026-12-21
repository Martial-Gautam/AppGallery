#!/bin/bash
# Build a separate Hilt test project with the pinned sample's wrapper and catalog.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source_dir=${1:?pinned sample}
dest=${2:?new test directory}
mkdir "$dest"
cp -R "$here/fixture/." "$dest/"
cp -R "$source_dir"/{gradlew,gradle,gradle.properties} "$dest/"
