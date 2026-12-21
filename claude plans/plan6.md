# Plan 6 — Kotlin (Android) support

## Aim (owner, 2026-12-20)

Screenwalk pictures Flutter apps today. Check whether it can also picture
Kotlin apps, weigh the trade-offs, and plan the work in full.

Status: **a plan only. Nothing is built.** Step 0 is a spike that turns
"possible" into evidence. The owner agrees before any code is written.

## What "Kotlin support" can mean (owner to confirm)

1. **A native Android app in Jetpack Compose that uses Navigation Compose.**
   This is the closest match to "Flutter + go_router", and it is what this
   plan targets.
2. **A native Android app with XML Views, using Fragments with
   `nav_graph.xml` or plain Activities.** This comes later (Step 8).
3. **Kotlin Multiplatform / Compose Multiplatform.** Out of scope.
4. **The Kotlin parts of a Flutter app** (platform views). Out of scope.
   Screenwalk already shows the Flutter side.

Like `make.sh` and go_router, the Android path asks for
`androidx.navigation:navigation-compose`. Without it, the run stops with a
plain message.

## How the Flutter path works today (checked in the code, 2026-12-20)

- `action.yml` sets up Flutter, then runs `generator/make.sh <app> <out>`.
- `make.sh` does six things:
  - It copies `harness/world/schema/sample.dart` and a generated
    `gallery_test.dart` into `test/_appgallery`.
  - It builds a bundle once with `flutter build bundle`.
  - It runs **one `flutter_tester` process per page per state**, each under
    `$ALONE` (`unshare --net --pid`), with `timeout`, an `env -i` allowlist,
    and six retries.
  - It works through the list with `xargs -P nproc`, skips finished pages,
    and stops at the 70-minute `END`.
  - States are the Full sizes, then signedOut, empty, error, offline and
    loading at the base size, then light.
  - Then it runs `openers.py`, which opens the popups that tapping missed,
    then pngquant, `score.py`, `pack.py` and `publish.sh`.
- `gallery_test.dart`:
  - lists routes from go_router's tree;
  - opens each route;
  - taps every control;
  - saves PNGs and per-page JSON.
- `FakeNet` (`HttpOverrides.global`) answers every HTTP call in-process from
  `world.dart`: a small PostgREST, plus Supabase auth and storage, built from
  `schema.dart` and `fixtures.json`.
  - `FakeNet.answer(method, uri, headers, body)` is a pure function of the
    request. Only its plumbing is Flutter-specific.
- The viewer (`lib/gallery.dart`) and `pack.py` know nothing about Flutter,
  apart from `pack.py`'s `call_sites` regexes for Dart popup calls.

So two seams already exist. The Android path plugs into both, which means
it is **a second capture front end, not a rewrite**.

## Options for capturing an Android app

The renderer must run the app's own Activity and walk its nav graph:

- headless, on a Linux runner;
- inside `unshare --net`;
- one process per page, so a stuck page costs only that page.

| Option | How | For | Against | Verdict |
|---|---|---|---|---|
| **Robolectric + native graphics, with Compose UI test** (Roborazzi or Robolectric's own capture) | The real app on the JVM with the Android framework shadowed. Tap through the Compose semantics tree; pixels from Robolectric Native Graphics. | It is the closest analog to `flutter_tester`. It runs `Application` and `Activity`, and supports navigation, clicks and dialogs. No emulator, deterministic, Linux-only. | Fidelity gaps: WebView, Maps, camera and video render blank, and native `.so` libraries don't load on the JVM. Robolectric lags new SDK levels. JVM cold start per process. | **Pick.** |
| Paparazzi (layoutlib) | Renders one composable or View in a JUnit test. | Fastest and very accurate pixels. | It never runs `main`, the Activity or navigation, so it cannot reach screens or walk a flow. Someone has to write each screen's state by hand. | Reject. |
| Compose `@Preview` scanning (Google's preview screenshot plugin, or a preview scanner with Paparazzi or Roborazzi) | Renders every `@Preview` in the code. | No setup at all, and cheap. | It shows only the previews developers wrote, with their data: no routes, no flow, no real states. | Optional extra later (Step 9). |
| Emulator on the runner (KVM, adb, UI Automator, `screencap`) | A real APK on a real Android image. | Real pixels for anything, including WebView, maps and native code. | Boot takes minutes and each screen takes seconds. It is flaky. A fake backend needs a MITM proxy and an injected network security config. The build may need the owner's signing and keys. It breaks the "one cheap process per page" model. | Fallback for apps Robolectric can't render. Not v1. |

### The key trade-offs of the pick

- **Speed against fidelity.** Robolectric is fast and isolated, but it is a
  simulation. Some screens (WebView, map, camera) come out blank. Those go
  under **Needs a hand** with a reason, as broken Flutter pages do today.
- **One backend hook.**
  - Dart has one: `HttpOverrides.global` catches every request. The JVM has
    none. OkHttp, Ktor and Retrofit clients sit behind dependency injection.
  - So v1 fakes the backend **from outside the app**. `world.dart` runs as a
    small HTTP server on loopback inside the network namespace. The app's
    Supabase URL points at it through build-time config (see Step 4), the way
    `make.sh` already fills in `SUPABASE_*` defines.
  - Offline and loading come almost free, because the namespace has no other
    network.
- **Data coverage.**
  - Supabase-kt apps get the same generated data as Flutter apps.
  - Apps on their own REST backend (Retrofit) get **empty, error, offline,
    loading and signed-out, but no Full data** in v1. This is the biggest
    honest limit.
  - Retrofit interfaces are typed (`@GET("users/{id}") suspend fun
    user(): User`), so a later step can generate answers from them (Step 9).
- **Per-page JVM cold start.** Robolectric's first test in a JVM loads the
  android-all jar. Step 0 measures this cost. If it is too high, run a batch
  of pages per JVM, with a per-page time limit, instead of one per process.

## Architecture

```
action.yml
  ├─ pubspec.yaml found?             → today's Flutter path (unchanged)
  └─ settings.gradle(.kts) + com.android.application
       → set up JDK/Android SDK (check what ubuntu-latest already has)
       → generator/android/make.sh <app> <out>
            1. checks: navigation-compose present, isolation works ($ALONE)
            2. schema.dart → schema.json        (reused as is)
            3. ./gradlew --init-script screenwalk.init.gradle.kts
                 :app:compileDebugUnitTestKotlin + writeScreenwalkClasspath
               (outside the namespace: Gradle needs the network)
            4. pre-fetch Robolectric's android-all jar, then run offline
            5. per page, per state, under $ALONE + timeout + env -i:
                 ip link set lo up
                 dart serve.dart (world.dart on 127.0.0.1:PORT) &
                 java -cp <classpath> … JUnitCore screenwalk.Gallery
                   MODE, ONLY, NAME, VIEWS, THEME, TAP_SECONDS, OUT
               → OUT/<state>/<page>.json + PNGs   (same contract as Flutter)
            6. openers_kt (call sites) → direct opens
            7. pngquant → score.py → pack.py → publish.sh   (reused)
viewer / site: unchanged apart from copy
```

### The contract: per-page JSON (the line that makes the reuse work)

The Kotlin harness writes exactly what `gallery_test.dart` writes, so that
`pack.py`, `score.py`, `make_fixtures.py` and `publish.sh` run unchanged. The
fields `pack.py` reads are:

- page: `path`, `target`, `landed`, `reached`, `home`, `done` (`make.sh`
  greps `"done":false` to retry), `opened`, `texts`, `failed` (on a
  timeout), and `requests` (the backend calls, which `make_fixtures.py`
  reads to make LLM data);
- `shots[]`: `file`, `view` ("412x915x1"), `errorWidgets`, `errors` (which
  `score.py` reads), `colors`, `bright`;
- `popups[]`: `id`, `name`, `page`, `places` ("file:line"), `texts`, `tap`,
  `notice`, `shots[]`.

These fields were checked against `pack.py`, `score.py`, `make_fixtures.py`
and `gallery_test.dart` on 2026-12-20. Step 3 starts with a fixture test: a
hand-written Kotlin-style page JSON must go through `pack.py` and `score.py`.
Android meanings:

- `path`: the Navigation Compose route pattern, such as
  `profile/{id}` → `/profile/:id`. Normalise it so `pack.py`'s `slug` and
  `title` still work.
- `errorWidgets`: uncaught exceptions while the page was shown.
- `places`: `file:line` from the composable's source information (Compose
  `sourceInformation`, when the build has it) or the dialog's class. Spike
  this.

## Steps

Each step ends with a check. The plan is updated as parts land.

### 0. Spike (decides go or no-go). About 1–2 days.

1. Pick a test app, the Android "Wardline": open source, MIT or Apache-2.0,
   Compose with Navigation Compose. Check licence and dependencies on the day;
   don't trust memory. Candidates:
   - Jetnews from android/compose-samples: no backend, the easiest start;
   - Now in Android: Hilt, Retrofit, an offline-first demo flavor;
   - a supabase-kt sample app.
2. By hand, on this machine (`java` and `~/Android/Sdk` are present):
   - an init script adds Robolectric, Compose UI test and capture;
   - one test opens the start Activity, lists `navController.graph`, goes to
     two routes and saves PNGs.
3. Pass bar:
   - [x] pages open and are pictured **inside `unshare -r --net --pid`**,
     with Robolectric offline (jar pre-fetched);
   - [x] an `AlertDialog` is captured over its page. A `ModalBottomSheet` is
     not yet checked: Jetnews has none;
   - [x] the screen list comes from the app (Jetnews uses Navigation 3, which
     has no graph; see the results). `{arg}` routes open, but need real
     argument values;
   - [x] the init script works on a Kotlin DSL build with a version catalog,
     without editing the app's files;
   - [x] **seconds per page process, measured**: 5.3 s from a cold JVM to the
     first picture;
   - [ ] a Hilt app (`@HiltAndroidApp`) starts under Robolectric with its
     real `Application`. Not checked: Jetnews has no Hilt.
4. Check: a short note in this plan with the numbers and pictures. **No-go**
   if pages can't be pictured offline, or a page costs more than ~60 s even
   in batches.

### Spike results (2026-12-20): **go** for Compose apps

The spike is in `spike/android/`. Jetnews is cloned there and git-ignored:
android/compose-samples, `924e1b5`, Apache-2.0.

- **Harness:** a Gradle init script (`screenwalk.init.gradle`) plus
  `screenwalk/Gallery.kt`, about 180 lines.
  - The init script adds Robolectric 4.18.1, Roborazzi 1.81.0 and Compose
    ui-test.
  - Jetnews's own files are unchanged.
- **Run:** `java -cp <classpath> org.junit.runner.JUnitCore`, mirroring
  `make.sh`'s `page()`:
  - under `unshare -r --net --pid --fork --mount-proc --kill-child`;
  - with `env -i` and `timeout`;
  - **with no network**.
  - Two runs both passed, in 28.7 s and 28.9 s, making 12 pictures.
- **Pictures:** checked by eye, all correct. They render real fonts, images
  and emoji. The set:
  - the start screen with its data;
  - Interests;
  - five post screens;
  - the "Functionality not available" `AlertDialog` over its post, with its
    scrim;
  - tablet 800×1280;
  - dark;
  - 2× text, which wraps correctly.
- **Timing:**
  - 5.3 s from JVM start to the first picture;
  - each further screen takes about 1.5–2 s, most of it waiting for the
    screen to settle;
  - a picture takes 50–270 ms.
  - The estimate assumed 15 s per cold JVM. With 5 s, 150 page processes on 4
    cores is about 3 minutes, so **one process per page holds**, as in
    `make.sh`. Batching is not needed.
- **Build:**
  - 287 s with a warm Gradle cache;
  - about 30 minutes the first time on this connection, mostly downloads.
    The Gradle wrapper's 10 s download timeout had to be raised.
  - CI should cache `~/.gradle` and `~/.m2`.
- **Finding 1: Jetnews uses Navigation 3**, Google's new navigation library.
  - Its back stack is a list the app owns, so there is no graph to list
    routes from.
  - What worked, in general terms, with no Jetnews-specific code:
    - Screens are the `NavKey` classes in the app's compiled code; Jetnews
      has 3.
    - The live back stacks (2) are found through Compose's inspector slot
      tables, by setting `isDebugInspectorInfoEnabled` before launch.
    - A screen opens when its key is pushed onto the stack that is on
      screen.
  - So v1 must support **Navigation 3 as well as Navigation Compose**. The
    gate in Step 1 accepts either library. Navigation Compose's graph path is
    not checked yet.
- **Finding 2: taps find more than the key list.**
  - A sample `PostKey("1")` shows "Post not found".
  - Tapping cards opened the real posts and the dialog.
  - Keys need sample arguments taken from what tapping reached, the way
    `make.sh` reuses what taps found.
- **Gotchas, each fixed in the spike:**
  - Inside `unshare -r` the JVM thinks it is root and looks in
    `/root/.m2`: pass `-Duser.home`.
  - Robolectric resolves the app's paths relative to the module folder: run
    from `app/`.
  - AGP 9's built-in Kotlin compiles only `sourceSets.test.kotlin`
    directories.
  - Depending on `testDebugUnitTest`'s classpath provider runs the tests:
    depend on the classpath files instead.
  - Android wants `night` before the density in qualifiers.
  - Data that loads off the main thread needs a settle loop (wait until the
    screen's text stops changing). Without it, the first picture showed a
    spinner.
- **Still open for Step 3:**
  - Navigation Compose's graph path;
  - a `ModalBottomSheet`;
  - a Hilt app;
  - a toast. A tap gave none here, though `ShadowToast` is wired in.
  - The per-page JSON contract is not written yet: the spike saves only PNGs
    and a log.

### 1. Detect the app type

- `action.yml` runs the Android path when it finds no `pubspec.yaml` but does
  find `settings.gradle(.kts)` with a `com.android.application` module. Keep
  **one Action and one workflow file**, so `connect.dart` changes only its
  copy.
- New input `module` (default: the one application module) next to
  `app-dir`.
- Set up a JDK and the Android SDK only when the runner lacks them. Check the
  ubuntu-latest image first; don't assume.
- Check: the Flutter sample run (Wardline) is unchanged, and an Android repo
  reaches the Android path.
- **Done 2026-12-21.**
  - `action.yml` runs `generator/android/make.sh` when the app folder has no
    `pubspec.yaml`. The Flutter setup step stops after the fonts, which
    Robolectric needs too.
  - `android/make.sh` finds the app module (or uses `module`), then requires
    Navigation Compose or Navigation 3, Java 17+ and an SDK. For now it ends
    with "Pictures of Android apps come in a later release."
  - The JDK and SDK are only checked, not installed. GitHub documents both on
    ubuntu-latest; Step 7's CI run confirms it.
  - Checks: `android/check_detect.sh` (6 cases, now in `try.yml`'s
    self-checks) and Jetnews (`:app, Navigation 3, Java 21`).
    `check_isolation.sh` still passes. The Wardline run in `try.yml` checks
    the Flutter path on the next push.

### 2. Build without touching the app

- `generator/android/screenwalk.init.gradle.kts`:
  - adds `testImplementation` for Robolectric, Compose ui-test-junit4 and
    capture;
  - sets `unitTests.isIncludeAndroidResources = true`;
  - adds `generator/android/src` as a test source dir;
  - registers `writeScreenwalkClasspath`.
- The build is `./gradlew --init-script … :app:compileDebugUnitTestKotlin
  writeScreenwalkClasspath`, outside the namespace, like `flutter pub get` and
  `flutter build bundle` today.
- Fill in build-time config with sample values:
  - `local.properties`, `secrets.properties` and Gradle properties found in
    the build files;
  - a sample `google-services.json` when the Google Services plugin is
    applied and the file is missing;
  - the existing `defines` input, as `-P` properties.
- Feature flags: `BuildConfig` booleans can be forced on with a flavor.
  Leave this out of v1 and note it in "Needs a hand".
- Check: Jetnews and the second spike app build in CI with no changes to
  their repos.

### 3. Harness: `generator/android/src/screenwalk/Gallery.kt`

- Run as `java -cp … org.junit.runner.JUnitCore screenwalk.Gallery`, with
  the same env as `page()` in `make.sh`.
- It does what `gallery_test.dart` does, at its own size:
  - no `ONLY`: launch the start Activity, find the `NavHostController`, write
    every route to `paths.txt`;
  - `ONLY=route`: navigate there with sample arguments, settle (idle the
    main looper and Compose), and capture at each size in `VIEWS`;
  - sizes come from Robolectric `qualifiers` (`w412dp-h915dp`) and font
    scale (`fontScale` for 2× text);
  - `THEME` sets night mode;
  - with `TAP_SECONDS`: click every node that has a click action. After
    each click, record a new route, dialog window, sheet, Toast or Snackbar
    as a popup or opened page. Then go back. Skip sign-out and delete-account
    controls (reuse the `_leaves` words);
  - `colors`, `bright` and `errorWidgets` are computed the same way as in
    Dart;
  - JSON is written with `.new` and then renamed, as now.
- Check: on the spike app, every page JSON passes `pack.py`, and
  `gallery.zip` opens in the viewer with popups linked to their pages.

### 4. Fake backend on loopback

- Move `FakeNet.answer`'s logic into a pure-Dart `generator/backend.dart`.
  `gallery_test.dart` calls it in-process, as today. A new
  `generator/serve.dart` serves it with `HttpServer` on `127.0.0.1`. One
  source of truth for sample data on both platforms.
  - This is a change to the Flutter path. Regression check: `flutter test`,
    plus a Wardline run that matches the last gallery's page and popup count.
- Point the app at it with build-time config: the Supabase URL and key, from
  `BuildConfig` fields, `local.properties` or the `defines` input, become
  `http://127.0.0.1:PORT` and `sample-key`. Allow cleartext to loopback in
  the debug manifest overlay, if the app restricts cleartext.
- States, as in Flutter's `Mode`:
  - empty: `[]`;
  - error: 500;
  - loading: never answers;
  - offline: server off, with `ShadowConnectivityManager` reporting no
    network;
  - signedOut: no saved session.
- Sign-in: supabase-kt keeps its session in settings storage. Find the key in
  the spike, seed it for signed-in states, and clear it for signedOut.
- `make_fixtures.py` (the LLM data) runs unchanged. It reads `requests`
  from each `full` page JSON. `serve.dart` keeps the same `METHOD
  path?query` log lines as `FakeNet.log`, and the harness copies them into
  `requests` before it saves the page.
- Check: the Supabase-kt test app shows generated rows in Full and differs in
  each state. Byte-identical shots across states count as a failure (see plan
  5's open item).

### 5. Popups the taps missed: the Kotlin twin of `call_sites` and `openers.py`

- Patterns: `AlertDialog(`, `Dialog(`, `ModalBottomSheet(`,
  `BasicAlertDialog(`, `DropdownMenu(`, `DatePickerDialog(`,
  `Toast.makeText(`, `Snackbar`/`showSnackbar(`, `BottomSheetDialogFragment`.
- v1 only lists them under **Needs a hand** with `file:line`. Opening them
  directly needs code changes to the app copy, like `openers.py` does for
  Dart, so that is Step 9.
- `pack.py` chooses Dart or Kotlin regexes by file extension. Nothing else in
  it changes.
- Check: the spike app's uncaught dialogs appear under Needs a hand.

### 6. Copy

- These say "Flutter app" and "go_router":
  - `site/index.html` (title, meta, lede, the Start sheet);
  - README;
  - PRODUCT.md;
  - `lib/connect.dart:343`;
  - the `action.yml` description.
- New wording, written positively: "Flutter apps with go_router, and Android
  apps in Jetpack Compose with Navigation Compose."
- Add an Android sample gallery link once one exists.
- Check: `flutter test`, `dart analyze`, the site viewed at 1440 and 390.

### 7. A real run on GitHub Actions, then release

- Run the workflow on a fork of the spike app with the release candidate
  Action ref.
- Check the run time, the gallery size (≤ 95 MB) and the viewer.
- Release as `v0.3.0`. Existing `@v0.2.0` users are untouched, because a tag
  is immutable.
- Check: the run is green, the gallery opens from `#repo=…`, and the plan is
  updated with the numbers.

### Later, not v1

- **8. XML Views:** routes from `res/navigation/*.xml` and
  `NavController.navigate(id)`; plain Activities from the manifest, with
  `ActivityScenario`; taps on clickable Views; dialogs through
  `ShadowDialog`.
- **9. Richer coverage:**
  - Retrofit-typed fake answers: read the interfaces and data classes, and
    let the LLM fill them in;
  - direct opens of dialogs;
  - `@Preview` scan as a supplement;
  - an emulator fallback for WebView-heavy apps;
  - type-safe `@Serializable` routes (Navigation 2.8+). Their route string is
    a class name with arguments, so v1 must at least list them. Check this in
    the spike.

## Estimates (to replace with Step 0's numbers)

- **Run time:**
  - Gradle cold build: about 3–8 min.
  - Process count: Wardline-sized app (19 pages) × about 8 runs per page
    (Full and sections, 5 states, light) ≈ 150 page processes.
  - At an assumed 15 s cold JVM: 150 × 15 s ÷ 4 cores ≈ 10 min of start-up,
    on top of today's tap time.
  - That fits the 70-minute `END` up to about 40–60 pages. Beyond that,
    batch pages per JVM.
- **Gallery size:** the same sizes and states as Flutter, so it should be
  about 10–15 MB for 20 pages, like the Wardline gallery (10.7 MB, about 300
  pictures). The 95 MB limit holds.
- **Runner cost:** none for Screenwalk. Runs use the user's GitHub minutes,
  as today.

## Risks

| Risk | Effect | What to do |
|---|---|---|
| Robolectric can't render a screen (WebView, maps, camera, native code) | Blank or crashed pages | It goes under Needs a hand with a reason. Emulator fallback later. |
| Robolectric is behind the app's `compileSdk` | Tests won't run | Pin `@Config(sdk = min(targetSdk, highest supported))`. |
| Gradle build needs real secrets or keys | No build | Sample config files. Stop with a message that names the missing file. |
| The app uses no Navigation Compose (Voyager, Decompose, custom) | No route list | Stop with a clear message, as go_router does today. |
| JVM cold start is too slow | Out of time | Batch pages per JVM. Step 0 measures it. |
| The `backend.dart` extraction breaks Flutter | A regression for current users | Wardline regression run before merge. |
| Supabase URL is hard-coded in Kotlin | Fake backend not reached | Replace the hard-coded URL in the app copy, as `openers.py` edits the copy. |

## System-design check

The system-design skill scores eight rows. Screenwalk has no server: each run
is a batch job on the user's runner, and the output is static files. So
several rows don't apply.

| Row | Here |
|---|---|
| Requirements | Pass. Readings, scope, gates and limits are above. |
| Estimates | Partial. Run time and size are estimated; Step 0 measures. |
| Redundancy | Pass in this context. One process per page, a time limit, retries, and finished pages are skipped. |
| Database scaling | N/A: no database. Fixtures are a file. |
| Cache | Pass. Gradle and Robolectric jars are cached, and fixtures are reused. |
| Async / queue | Pass. `xargs -P` is the work queue, and pages are independent. |
| Monitoring | Pass. `score.py`, the run summary and Needs a hand. |
| Deployment | Pass. A new immutable tag `v0.3.0`, a canary on spike apps, and the Flutter regression run. |

Score: 6 rows pass and 1 is partial, out of the 7 that apply ≈ **9/10**. It
becomes 10 once Step 0 replaces the estimates with measurements.

## Questions for the owner

Answered 2026-12-21: Compose first (XML Views later), and the defaults on the
other three: no Full data for non-Supabase backends in v1, Jetnews first, and
`v0.3.0` of the same Action.

1. Is Compose + Navigation Compose the right first target, with XML Views
   later?
2. Is "no Full data for non-Supabase backends in v1" acceptable?
3. Which test app: Jetnews first (no backend), then a Supabase-kt app?
4. Should the release be `v0.3.0` of the same Action, or a separate Action?
   This plan says the same Action.

## Progress

- [x] 0 Spike: go (results above)
- [x] 1 Detect
- [ ] 2 Build
- [ ] 3 Harness
- [ ] 4 Fake backend
- [ ] 5 Call sites
- [ ] 6 Copy
- [ ] 7 CI run and release
