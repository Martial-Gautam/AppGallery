#!/bin/bash
# Exercise the real runner boundary on request, then test the startup fallbacks.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --live ]; then
  ns=(--net --pid --fork --mount-proc --kill-child)
  alone=(unshare -r "${ns[@]}")
  if ! "${alone[@]}" true 2>/dev/null; then
    [ -n "${GITHUB_ACTIONS:-}" ] || exit 1
    alone=(sudo -n unshare "${ns[@]}" setpriv --no-new-privs --reuid="$(id -u)" --regid="$(id -g)" --clear-groups)
  fi
  SCREENWALK_TEST_MARKER=present "${alone[@]}" env -i PATH=/usr/bin:/bin python3 - <<'PY'
import os, socket
assert os.getpid() == 1 and 'SCREENWALK_TEST_MARKER' not in os.environ
assert [name for _, name in socket.if_nameindex()] == ['lo']
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
    try:
        sock.connect(('192.0.2.1', 9))  # route lookup only, no datagram sent
    except OSError:
        pass
    else:
        raise RuntimeError('Capture namespace has an external route')
PY
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/app/lib"
printf 'name: isolation_check\ndependencies:\n  go_router: any\n' >"$work/app/pubspec.yaml"
touch "$work/app/lib/main.dart"

cat >"$work/bin/unshare" <<'SH'
#!/bin/bash
[ "$ISOLATION_CASE" = user ] &&
  [ "$*" = '-r --net --pid --fork --mount-proc --kill-child true' ]
SH
cat >"$work/bin/sudo" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >>"$ISOLATION_TRACE"
[ "$ISOLATION_CASE" = hosted ] &&
  [[ "$*" == '-n unshare --net --pid --fork --mount-proc --kill-child setpriv --no-new-privs --reuid='*' --regid='*' --clear-groups true' ]]
SH
cat >"$work/bin/flutter" <<'SH'
#!/bin/bash
echo "Flutter reached: $*" >>"$ISOLATION_TRACE"
exit 1
SH
chmod +x "$work"/bin/*

export PATH="$work/bin:$PATH" ISOLATION_TRACE="$work/trace"
run() {
  : >"$ISOLATION_TRACE"
  if GITHUB_ACTIONS="$2" ISOLATION_CASE="$1" bash "$here/make.sh" "$work/app" "$work/$1" >"$work/log" 2>&1; then
    cat "$work/log"
    return 1
  fi
  grep -Fq "$3" "$work/log" || { cat "$work/log"; return 1; }
}

run unsupported "" "AppGallery needs Linux network and process isolation."
test ! -s "$ISOLATION_TRACE"
run hosted_unsupported true "AppGallery needs Linux network and process isolation."
grep -Fq 'setpriv --no-new-privs' "$ISOLATION_TRACE"
if grep -Fq "Flutter reached" "$ISOLATION_TRACE"; then exit 1; fi
run user "" "flutter pub get failed"
grep -Fxq "Flutter reached: pub get" "$ISOLATION_TRACE"
run hosted true "flutter pub get failed"
grep -Fxq "Flutter reached: pub get" "$ISOLATION_TRACE"
echo "Isolation checks passed"
