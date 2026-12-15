#!/bin/bash
# publish.sh <out dir> — puts gallery.zip on the repo's "appgallery" branch, as
# its only commit, so old pictures don't pile up in the repo.
set -euo pipefail
out=$(cd "$1" && pwd) branch=appgallery url=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY
[ "$(stat -c %s "$out/gallery.zip")" -lt 99000000 ] || { echo "::error::The gallery is over GitHub's 100 MB limit for a file. Give fewer sizes in 'sizes'."; exit 1; }
auth="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$TOKEN" | base64 -w0)"
work=$(mktemp -d); cd "$work"; git init -q -b $branch
# The branch is replaced each time, so only ever replace one this tool made, and
# only when it is still the one looked at here.
rc=0; old=$(git -c http.extraheader="$auth" ls-remote --exit-code --heads "$url" "refs/heads/$branch") || rc=$?
case $rc in
  0) git -c http.extraheader="$auth" fetch -q --depth 1 "$url" "refs/heads/$branch"
     git cat-file -e FETCH_HEAD:gallery.zip 2>/dev/null || { echo "::error::This repo already has an '$branch' branch with other things in it."; exit 1; };;
  2) old=;; # no such branch yet
  *) echo "::error::Could not reach $GITHUB_REPOSITORY to look for the $branch branch. Run it again."; exit 1;;
esac
cp "$out/gallery.zip" .; [ ! -f "$out/fixtures.json" ] || cp "$out/fixtures.json" .
git add . && git -c user.name=AppGallery -c user.email=appgallery@users.noreply.github.com commit -q -m "Gallery of ${GITHUB_SHA:0:7} [skip ci]"
git -c http.extraheader="$auth" push -q --force-with-lease="refs/heads/$branch:${old%%[[:space:]]*}" "$url" "HEAD:refs/heads/$branch" || { echo "::error::Could not save the gallery. The workflow needs 'permissions: contents: write'."; exit 1; }
echo "Saved on the $branch branch of $GITHUB_REPOSITORY"
