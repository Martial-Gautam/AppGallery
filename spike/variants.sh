#!/bin/bash
# variants.sh <repo> <work dir> — every state at one size, then Full in other
# sizes, light theme and large text. Needs fixtures/world.json.
here=$(cd "$(dirname "$0")" && pwd); export FIXTURES=$here/fixtures/world.json
v() { local o=$here/$1 m=$2; shift 2; mkdir -p "$o"; [ "$o" = "$here/out" ] || cp "$here"/out/{flags,paths}.txt "$o/"
  for s in $m; do rm -rf "${o:?}/$s"; done; env "$@" "$here/run.sh" "$repo" "$work" "$o" "$m" 4 | tail -1; }
repo=$1 work=$2
v out "signedOut empty full error offline loading" TEXT=1
v out_light full THEME=light PREFS='{"aangan-theme-choice":"daylight"}' # Apney's own setting
v out_small full SIZE=360x640
v out_tablet full SIZE=800x1280
v out_landscape full SIZE=915x412
v out_text2 full TEXT=2
