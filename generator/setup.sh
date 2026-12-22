#!/bin/bash
# Retry downloads only. Never repeat builds, captures or publication here.
set -euo pipefail
case "${1:?setup operation}" in
  packages)
    # These extras were historically optional. apt retries individual fetches.
    echo "Installing fonts, SQLite and pngquant (3 minute limit)"
    timeout -k 15s 180s sudo -n apt-get -q -y -o Acquire::Retries=2 \
      -o Acquire::http::Timeout=20 -o Acquire::https::Timeout=20 \
      -o DPkg::Lock::Timeout=30 install fonts-noto-core fonts-noto-cjk \
      fonts-noto-color-emoji libsqlite3-dev pngquant ||
      echo "::warning::Runner packages unavailable or timed out. Fonts and image compression may differ."
    ;;
  flutter)
    version=${2:?version}
    dest=${3:?destination}
    [[ ! -e $dest && ! -L $dest ]] || { echo "SDK destination already exists"; exit 1; }
    temp=$(mktemp -d "$dest.tmp.XXXXXXXX")
    trap 'rm -rf "$temp"' EXIT
    for attempt in 1 2; do
      echo "Flutter $version download attempt $attempt (4 minute limit)"
      if timeout -k 10s 240s git clone --quiet --depth 1 --branch "$version" \
          https://github.com/flutter/flutter.git "$temp/$attempt"; then
        mv -T "$temp/$attempt" "$dest"
        exit 0
      fi
    done
    echo "::error::Flutter SDK download failed twice"
    exit 1
    ;;
  pub)
    shift
    for attempt in 1 2; do
      status=0
      timeout -k 10s 300s flutter pub get "$@" || status=$?
      case "$status" in
        0) exit 0 ;;
        69|75|124|137) echo "Dependency fetch attempt $attempt failed ($status)" ;;
        *) exit "$status" ;;
      esac
    done
    exit "$status"
    ;;
  *) exit 2 ;;
esac
