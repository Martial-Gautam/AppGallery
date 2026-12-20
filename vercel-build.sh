#!/usr/bin/env bash
# Vercel's build: the product page at the root and the Flutter viewer under app/,
# the same bundle .github/workflows/viewer.yml makes for GitHub Pages.
set -euo pipefail
git clone --quiet --depth 1 --branch 3.44.9 https://github.com/flutter/flutter.git /tmp/flutter
/tmp/flutter/bin/flutter build web --release --no-web-resources-cdn --base-href /app/
rm -rf pages
mkdir pages
cp -R site/. pages/
cp -R build/web pages/app
