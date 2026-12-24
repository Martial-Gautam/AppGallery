# Screenwalk

Walk through every screen of your Flutter app: each page, popup, sheet, dialog
and notification, in every state (full, empty, loading, error, offline, signed
out), at several sizes, in light and dark, and with large text. From any
screen, step into what it opens and back again.

The pictures are made on your own GitHub runner and saved in your own repo. The
viewer is a static page: it talks to GitHub only, and your token stays in the
browser tab.

## Make a gallery of your app

1. Open the [Screenwalk viewer](https://martial-gautam.github.io/AppGallery/app/)
   and enter your repo. Add a token for a private repo, or to let the viewer
   set things up. The **Make a token** link opens GitHub with the right
   permissions filled in.
2. Select **Set up**. The viewer adds `.github/workflows/appgallery.yml` to your
   default branch and starts it. A run takes 5 to 40 minutes.
3. When the run finishes, the viewer opens the gallery. Later, enter the repo
   again to open the newest gallery.

To see it first, open the [sample](https://martial-gautam.github.io/AppGallery/app/#sample) or the [product page](https://martial-gautam.github.io/AppGallery/). It opens a gallery of
[Wardline](https://github.com/NikodemJachec99/Wardline), an MIT-licensed
Flutter app.

Screenwalk supports Flutter apps that use `go_router`. Simulated signed-in
states need Supabase. Use it on a repository you trust, with a GitHub-hosted
Ubuntu runner.

### Add the workflow yourself

```yaml
name: Screenwalk
on: workflow_dispatch
permissions:
  contents: write # saves the gallery on the "appgallery" branch
jobs:
  gallery:
    runs-on: ubuntu-latest
    timeout-minutes: 90
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - uses: Martial-Gautam/AppGallery@v0.2.0
        # with:
        #   app-dir: app # when pubspec.yaml is in a subfolder
```

Run it from the repo's Actions page, then enter the repo in the viewer.
[action.yml](action.yml) lists every input, such as `app-dir` and
`light-prefs`. The `appgallery` branch is public when the repo is public. To
keep the gallery as a workflow artifact instead, set `publish: "false"`,
upload `${{ steps.<id>.outputs.gallery }}` with `actions/upload-artifact`, and
drop the downloaded `gallery.zip` on the viewer.

### Capture app-specific scenarios

Pin the action to a revision containing this feature and set `scenarios: "true"`
under `with`. Leave it off for automatic capture alone. Preview skips scenarios.
Only enable this on trusted commits. Scenario code compiles with the app and
runs during offline capture. Use synthetic data and keep secrets out of builds.
Start with `publish: "false"` and inspect the ZIP before enabling publication.

* **Android Compose** — copy [the Notly example](generator/reference/Notly.kt)
  to `.screenwalk/scenarios.kt` under the Gradle root and adapt its imports,
  seed data and interactions. Keep `package screenwalk` and the `scenarios`
  function value. After automatic capture, the activity restarts. Use
  `compose` to wait for the expected UI and `capture("/detail")` to save it.
  Supply 1–24 unique routes, each a slash followed by up to 64 letters,
  digits, underscores or hyphens. The name `/root` is reserved.
* **Flutter** — put [a manifest](generator/reference/wardline.json) and
  [Dart openers](generator/reference/wardline.dart) in the pubspec folder as
  `.screenwalk/scenarios.json` and `.screenwalk/scenarios.dart`. Import
  `sample.dart` from the generated harness. Version 1 maps 1–24 numeric IDs
  (1–9999, distinct from automatic opener IDs) to public `Opener` variables.
  For example, `{"version":1,"openers":{"900":"confirm"}}` calls the
  `confirm` opener. Use `show` for a dialog or sheet, or `call` to trigger a
  notice. Mark simulated events with `syntheticEvent: true`. Each opener
  must capture a popup or notice in Full. Optional `roles` selects a detected
  account role for a route and starts the simulated state after login,
  as in an automatic role retry. `signedOutOnly` skips alternate role retries on
  public routes. Use exact discovered paths for both.

Missing files, broken scenario builds and missing required captures fail the
run before publication. Scenario input changes invalidate incremental reuse.

### Recapture only affected routes

Use this option only for trusted projects with synthetic, cacheable data.
In addition to the finished gallery, the Actions cache stores raw PNGs and
capture records, including text, request traces and debug output.

For Flutter, set `capture-mode: incremental` and `selective: "auto"` under
`with` and commit `pubspec.lock`. Without a manual map, Screenwalk looks
for literal GoRoute builders using prefixed imports in the entry file.
Nested routes can use relative paths. Editing a parent refreshes its children.
The pinned Dart parser runs separately from the app and requires Dart 3.9
or newer. Automatic discovery falls back to full capture if parsing fails.

```dart
import 'about.dart' as about;
// In the route list alongside the root route
GoRoute(path: '/about', builder: (_, __) => const about.AboutPage()),
```

Local imports and exports under the screen are followed transitively.
Files shared with startup, home or another screen stay global. Computed
paths, redirects, shell routes, parts, complex literals and custom scenario
code can disable discovery. This is a conservative source scan. Use it only
for independent pages. Side effects, dynamic navigation and runtime service
lookups can create dependencies that the scan cannot see.

For explicit Flutter mappings use `selective: "true"` with incremental mode.
An existing map also takes precedence in automatic mode.
Commit `pubspec.lock` and a `.screenwalk/routes.json` next to the pubspec.
List every route affected by each route-local Dart file, including indirect
uses through navigation, popups and redirects.

```json
{
  "lib/about.dart": ["/about"],
  "lib/catalog/card.dart": ["/catalog", "/favorites"]
}
```

You maintain this dependency map. An incomplete list can leave stale
pictures. Leave shared widgets, routing, themes, startup and other global
files out of the map. Changes to any unlisted input invalidate route reuse.
Use full capture whenever unsure and review the map when adding routes.

Exact matches still reuse the finished ZIP. For a mapped edit on the same
UTC day, Screenwalk builds and discovers routes again, restores unaffected
visits across all seven capture states and regenerates direct openers and
the gallery. Check `performance.selective` in the report for route counts.
Missing or invalid caches, changed route lists, and ambiguous route names
fall back to normal capture.

For Compose, `selective: "auto"` recognizes simple destinations such as
`composable("book/{bookId}") { BookScreen() }` with a single no-argument
composable in a matching BookScreen.kt file in the same package. Shared
or ambiguous files stay global. An explicit map takes precedence.
For `selective: "true"`, provide an explicit map in the Gradle
root. For example, `{"app/src/main/kotlin/demo/Detail.kt":["/detail"]}`.
Use destination paths from the gallery. Include every dependent destination.
Only list isolated Kotlin source files or `.screenwalk/scenarios.kt`.
Navigation still runs. Eligible unchanged destinations reuse their primary
PNG when the route, shot position, visible text, viewport and theme match.
Home, popups, empty state and affected destinations render normally.
Check `performance.selective.reusedPictures` for a hit. A text match alone
cannot detect styling changes, so leave shared dependencies out of the map.

### Fixed Flutter capture time

Set `capture-time: "2026-12-22T14:00:00Z"` to pin synthetic dates and
direct `DateTime.now()` calls and `DateTime.now` function references under
the app's lib directory. The instant is
converted to local time. Use the same runner timezone for repeatable results.
Leaving the input empty preserves the live clock. Changing it invalidates reuse.
Fixed-time captures retain both requested device brightness settings even
when screens look identical. The theme labels describe the device setting.
These captures write images in sorted order and use a constant ZIP timestamp.
Identical content on the same toolchain can therefore produce identical ZIPs.
Animations, random data and external clocks can still change pixels.
This requires the Dart parser above. Use a disposable checkout because the
generator temporarily rewrites Dart sources and restores them on normal exit
or capture failure. A forced process kill can interrupt restoration.
Package clocks, aliased imports, timers, Android and the system clock
remain live.

### CI performance and regression checks

Flutter visits run in fresh processes. Each visit reads the same prepared
database schema and gets its own app data. Later states schedule longer
routes first using Full interaction times. Identical PNGs share compression
work and retain separate files. See `performance.compression` in `report.json`
when pngquant is available.

For apps with local fixtures, try `asset-wait-ms: "15"` to shorten real-time
waits between Flutter test frames. The default is 60 ms. Values from 10 to
60 are accepted. Pending image loads keep the full delay. Other asynchronous
content can appear late, so compare the output with default capture before
publishing. Changing this value invalidates incremental gallery reuse.

Set `cache-dependencies: "true"` on trusted runners to reuse Gradle and
Robolectric downloads or packages from the default public pub.dev cache.
Keep private dependencies out of shared caches. Custom Dart package hosts
and cache locations skip the Flutter cache. A matching toolchain can restore
earlier downloads when lockfiles change. Normal dependency resolution still
runs. This option is independent of incremental gallery reuse.

The reference workflows compare every screenshot with the Phase 10
fixtures from commit `4e05fb7`. Missing files, changed dimensions or variant
mappings, and Android PNG changes fail CI. Wardline uses a fixed time now.
Review differences from the older live-clock images in `comparison.json`. These checks
apply only to the six pinned samples.

Dispatch either reference workflow or include `[benchmark]` in a push
commit message to compare the initial capture with a warm rebuild and
verified ZIP replay. The Wardline benchmark requires identical fixed-time
ZIPs before checking replay. Inspect `benchmark.json` for timings, changed,
added or missing PNG paths, and manifest and ZIP equality. Flutter's
`elapsedSeconds` measures wall time by state and compression. Parallel
worker times overlap, so their sum can exceed the elapsed time.

## How it works

Dependency resolution and compilation follow the project's normal Flutter build
process. For capture, Screenwalk runs your app's `main()` with the network
disabled and with a separate process namespace. Generation stops if the runner
can't provide that isolation. Use sample values for build-time defines.

Screenwalk generates sample data from Supabase migrations when available and
tries to capture discovered routes and popups. Coverage depends on the app and
its dependencies. **Needs a hand** lists detected routes and popup call sites
that could not be captured.

Optional richer sample data requires an `llm-key`, which you can pass as
`llm-key: ${{ secrets.GROQ_API_KEY }}`. Only enable this for code you trust to
build with that key and when you are comfortable sending the start of your
README, table and column names, and the code that reads them to the configured
model provider. When branch publishing is enabled, later runs can reuse the
saved fixtures.

## Work on Screenwalk

- `lib/` is the viewer, in Flutter web:
  `flutter build web --release --no-web-resources-cdn`
  Serve `build/web/` with a local static server to try it.
- `site/` is the product page, plain HTML, CSS and JS. Pages serves it at the
  root and the viewer under `app/`.
- `generator/` makes the pictures:
  `generator/make.sh <copy of an app> <output folder>`

To deploy the viewer, set **Settings → Pages → Source** to **GitHub Actions**,
then manually run the **Viewer** workflow on the default branch.
