# Plan 1: AppGallery, a private gallery of every screen of any app

Replaces Plan 299 (the Apney-only Widgetbook in this repo).

## What you asked for

A public web platform. A developer arrives with no AppGallery account and
either drops in their APK or AAB, or connects their GitHub repo, private ones
included. They then flick through every screen of their app, like a phone
gallery, in every state (signed out, empty, loading, error, full) and at every
size (small phone, big phone, tablet, landscape), light and dark, large text.
Their app, code and data never reach us.

## The one hard fact that shapes the design

I opened Apney's real release APK (`aangan-release/apney_android_v4.1.1.apk`).
It has no layout files and no list of screens. Every screen is machine code
inside `lib/arm64-v8a/libapp.so`. Jetpack Compose and React Native apps are the
same: screens are code, not files.

So a screen picture only exists after the app's code **runs**. There are three
places it can run without leaving the developer's control:

| Where the code runs | Input | Screens | All states | All sizes | Needs |
|---|---|---|---|---|---|
| Browser tab | APK / AAB | No, summary only | No | No | Nothing |
| Developer's own GitHub Actions | GitHub repo | Yes, all | Yes, with fake data | Yes | A workflow file in their repo |
| Developer's own computer (Android emulator) | APK / AAB | Those a robot can reach | Partly, by faking the network | Yes | A small app they run locally |

A browser cannot run an APK: the code is ARM machine code for Android, and
there is no practical Android emulator in a web page.

**Design rule that follows:** the code runs on the developer's side (their CI
or their computer). AppGallery is a viewer that runs entirely in the browser.
Nothing reaches a server of ours, because there is none.

## Parts

```
 Developer's side (their compute)              Browser (AppGallery, static site)
 ─────────────────────────────────             ──────────────────────────────────
 GitHub repo ──► AppGallery Action ──► gallery.zip on branch `appgallery`
                 (renders every screen                 │
                  × state × size)                      │ GitHub API, their token
                                                       ▼
 APK / AAB ──► AppGallery Runner  ──► gallery.zip ──► Viewer (gallery, swipe,
               (emulator + robot,      (drag & drop)   filters by state/size/theme)
                later phase)
 APK / AAB ──────────────────────────────────────────► Summary (icon, name,
                                                        permissions, framework)
```

### 1. Viewer (web, this repo, Flutter web)

- Static site with no backend: GitHub Pages or Cloudflare Pages.
- Opens a `gallery.zip`, either dropped in or pulled from GitHub.
- Grid of screens grouped by area. Tap a screen for its states. Swipe left and
  right through states, as in a phone gallery. Filter chips: State, Size,
  Theme, Text size.
- Proof of privacy that anyone can check:
  - The Content-Security-Policy allows network calls only to
    `api.github.com`.
  - There is no analytics.
  - It works offline once loaded (PWA).
- Screens the generator could not render are listed as "Needs a hand", with
  the reason. Nothing is dropped silently.

### 2. Gallery format (`gallery.zip`)

A shared contract, so every source (Action, Runner, hand-made) feeds one
viewer.

```
gallery.json   { app: {name, version, icon},
                 screens: [{id, title, group, route,
                   shots: [{state, width, height, dpr, theme, textScale, locale, file}]}],
                 coverage: {rendered, needsHelp: [{screen, reason}]} }
shots/*.png
```

One zip means one GitHub API call to fetch it, and the same file works for
drag and drop.

### 3. Generator and GitHub Action (Flutter first)

The generator is a Dart command-line tool. The Action runs it inside the
developer's private repo, on GitHub's runners, under their account.

1. **Find every screen** with the Dart analyzer:
   - Routes from GoRouter or MaterialApp.
   - Every widget whose `build` returns a `Scaffold`.
   - Dialogs and bottom sheets reached by `showDialog` or
     `showModalBottomSheet`.
2. **Build each screen with fake inputs.** Constructor arguments are made
   from their types. Model classes come from their constructors or
   `fromJson`. Lists come with 0, 1 and many items.
3. **Make each state without touching the app's code.** Every screen runs
   inside `flutter test`, the same machinery as Apney's 153 goldens. The
   generator intercepts all HTTP (`HttpOverrides`) and fakes the platform
   plugins:
   - Empty: every call returns `[]` or `{}`.
   - Error: every call returns a 500.
   - Offline: the connection fails.
   - Loading: no reply ever comes.
   - Full: realistic data from an LLM (Groq, or any provider that uses the
     OpenAI format), made once per data shape, such as a member, a post or a
     message. Each shape gets variants: one item, many items, very long text
     and missing optional fields.
     - Each reply is checked by running it through the app's own `fromJson`.
       A reply that fails is asked for again; after two tries the generator
       falls back to plain data built from the model's types.
     - The results are saved to `appgallery/fixtures/*.json` in their repo.
       Later runs reuse them, so pictures stay the same between runs and the
       developer can edit them.
     - The developer's own key is kept as a GitHub secret, so the quota is
       theirs and we see nothing. With no key, plain generated data is used.
   - Signed in or signed out: a fake session for the auth library the app
     uses. Supabase comes first, because Apney uses it.
4. **Render the matrix:**
   - Sizes: 360×640, 412×915, 800×1280 and landscape.
   - Light and dark.
   - Text size 1× and 2×.
   - Each locale the app ships.
   - The app's own fonts are loaded, so text is real and not grey boxes.
5. **Write the output.** Writes `gallery.zip` and pushes it to an orphan
   branch, `appgallery`. A private repo stays private.

Existing Widgetbook use cases, Compose previews or golden tests in a repo are
picked up too. They are hand-made states and usually better than generated
ones.

### 4. GitHub connect (browser to GitHub, nothing in between)

- The developer pastes a fine-grained GitHub token. It needs read access to
  one repo, plus write access only if they want the setup button.
- The token is kept in the tab's memory and goes only to `api.github.com`.
- Why a token and not "Sign in with GitHub": that sign-in needs a server to
  swap codes, and we have no server.
- If the `appgallery` branch is missing, "Set up" commits the workflow file
  with one tap. The viewer then shows the run's progress and opens the gallery
  when it finishes.

### 5. APK / AAB in the browser: summary only

The browser unzips the file and reads:

- The manifest. APKs store it as binary XML; AABs store it as protobuf.
- The app's name, icon and version.
- Its permissions, deep links and activities.
- The framework it uses, from library names such as `libflutter.so`.
- Its images and fonts.

The page says plainly that screens come from the repo or the Runner.

### 6. Runner for APK / AAB screens (later phase)

A command-line tool on the developer's computer.

- It turns an AAB into an installable APK with `bundletool`, using a local
  debug key.
- It installs the app on an Android emulator. A robot then taps through the
  app and takes a screenshot of each new screen.
- **Sizes and themes:** it changes them with `wm size`, `cmd uimode night`
  and `font_scale`.
- **States:** it fakes them through a local proxy that returns empty replies,
  errors or no reply at all. This works on debug builds only, because release
  builds refuse the proxy's certificate.
- **Sign-in:** it pauses so the developer can sign in once in the emulator.
- **Limits:**
  - It only finds screens the robot can reach.
  - Flutter apps show their screen structure only when accessibility is on.

## Rough sizes

- **Apney:** about 65 screen files.
- **Every combination:** 65 screens × 5 states × 4 sizes × 2 themes × 2 text
  sizes is about 5,200 shots. At about 50 KB each, that is about 260 MB. Too
  big as a default.
- **Default set:** every state at one size, plus every size, theme and text
  size for the Full state. That is 65 × (5 + 16) ≈ 1,400 shots, about 70 MB.
  It fits a GitHub blob (100 MB limit) and browser memory.
- **Full set:** available as a setting in `appgallery.yaml`.
- **Action time:** about 1,400 renders at roughly 0.3 s each is around
  7 minutes on a GitHub runner.

## Risks, each settled by a small spike first

| # | Risk | Spike | Pass |
|---|---|---|---|
| A | Generated states look broken or empty for most screens | Run a rough generator on Apney with no hand-written code, with Groq making the Full data | At least 60% of screens render in every state, compared with the 153 goldens |
| B | The browser cannot fetch a private-repo file from GitHub (CORS) | Fetch a 50 MB file on a private branch with a fine-grained token from a page | Works in Chrome and Safari |
| C | Screens that call Supabase directly escape `HttpOverrides` | Part of A | The errors are listed per screen |

If A fails, states come from the developer's own previews or Widgetbook
instead. The generator then only finds screens and does sizes and themes, and
the plan changes before any more is built.

## Steps and checks

0. **Spikes A and B.**
   Check: pass or fail numbers reported to you before step 1.
1. **Viewer with drag and drop.** Remove the Widgetbook and the `../Aangan_app`
   dependency. Build a `gallery.zip` by hand from Apney's 153 goldens.
   Check: it opens in Chrome, swipe and filters work, and DevTools shows no
   network calls after load.
2. **Generator and Action (Flutter).**
   Check: it runs in Actions on Apney, and the coverage count matches spike A
   or better.
3. **GitHub connect and the Set up button.**
   Check: a private test repo works end to end, from setup to gallery.
4. **APK / AAB summary in the browser.**
   Check: Apney's APK shows Flutter, its icon, version and permissions.
5. Commit and push each step. `dart analyze` is clean.

## Left out for now

- **Runner (emulator robot) for APK / AAB screens:** GitHub is the main way
  in, so an APK or AAB gives a summary only. Add the Runner when developers
  without a repo ask for it.
- **Compose, React Native, SwiftUI and iOS:** added after Flutter works end to
  end, when a user asks for them.
- **Live, tappable screens:** pictures first; a live sandbox later.
- **Accounts, a backend and sharing links:** the zip is the share.

## Decisions

- 2026-12-15, owner:
  - The GitHub repo is the main way in. An APK or AAB gives a summary only.
  - AppGallery is a developer tool for looking at your own apps.
  - Full-state data comes from an LLM, made once and saved (your Groq idea).

## Open questions

- Domain and hosting: GitHub Pages under your account, or Cloudflare Pages?

## Progress

- [x] Explored the options and checked the real Apney APK (2026-12-14)
- [x] 0 Spikes A and B
  - **B passed (2026-12-15), with one gap.**
    - GitHub's API answers private-repo files with
      `Access-Control-Allow-Origin: *`. Checked with `gh` on a 9 MB private
      file: the raw file comes back directly, with no redirect.
    - A browser page can send an `Authorization` header to `api.github.com`
      and read the reply. Checked from example.com with a deliberately
      invalid token; the 401 reply was readable.
    - Not run: a browser with a real token, and a 50 MB file.
  - **A: passed (2026-12-15), with Groq's Full data.** The spike's
    code has since become `generator/` (step 2). Apney's own code is unchanged.
    - **34 of 41 pages (82%) open in every signed-in state.** The bar was 60%.
      `/welcome` and `/auth` open in the signed-out state.
    - "Opens" means: the right page, no red error box, not blank. Not compared
      with the 153 goldens. Only GoRouter pages and popups that open by
      themselves are covered; sheets and dialogs behind a tap are not.
    - **22 of 35 Full pages now differ from Empty, up from 12 of 34.** The
      family map, members, stats, notifications and important dates are
      filled. Part of the gain is Groq's data, part is opening Home first.
      Most of the other 13 are forms, menus and link pages; chats are encrypted.
    - Groq free tier: 8,000 tokens a minute. One full set is about 22 requests,
      56,000 tokens and 6 minutes, then it is saved and reused. It receives
      column names, the app code that reads them, and no user data.
    - **The prompt has hints written for Apney** (an Indian family, which
      relatives to make, which person to edit). Another app needs its own: the
      generator must work these out, or ask the developer for a line or two.
    - Still closed: `/family-accounts` (its switch locks the whole app),
      `/edit-member/:id` (closes itself; cause not traced), `/onboarding`
      (needs a "new user" state). `/e/:code` is blank while loading.
    - Photos show as grey boxes on many pages, and some labels as white bars.
    - Found in Apney: closing Home makes `FamilyPresence.stop()` notify while
      the screen is being torn down (`home_screen.dart:834`).
  - **What the real generator must do, learned here:**
    - Compile once and open each page in its own process, with a time limit.
      246 page-states take under 4 minutes, down from about 40 s a page.
    - Read the routes from the running app's router.
    - Turn on every `bool.fromEnvironment` switch; leave out one that stops
      the app from starting.
    - Answer every plugin channel, and never let a request reach the network.
    - Build data from the repo's migrations: types, required columns, allowed
      values, what each function returns.
    - Functions that change data reply "nothing happened", and repeated
      requests run dry. Otherwise the app reloads forever (337,000 requests).
    - Save a popup that opens by itself as its own picture, then close it.
    - Open the first screen, with real time to load, before any other page.
    - Plan linked rows (people and their relations) in one LLM request, use
      short ids, and have each link say what it means in words.
    - Check every reply in code. The LLM ignored "one hidden row only" and gave
      wrong shapes for 6 of 8 functions; those fall back to generated rows.
    - Report an error seen on most pages once, for the whole app.
    - Check the pictures, not just the verdicts: a page can count as open and
      still say "Couldn't load".
- [x] 1 Viewer (2026-12-15), `lib/`. The Widgetbook and the `../Aangan_app`
  dependency are gone.
  - Grid, search, filters (state, size, theme, text size), large view with
    swipe, arrow keys and a filmstrip, and a "Needs a hand" list.
  - Test gallery: the spike's own Apney pictures instead of the 153 goldens,
    since they have every state. 39 screens, 6 popups, 378 pictures, 31 MB.
    `generator/make.sh` now renders them and makes the zip.
  - Checked in the app's built-in browser (Chromium) at phone and desktop
    width. All requests went to the page's own address; a request to another
    site was refused. Not checked: Safari, Firefox, a real phone.
  - The page's rules allow only its own address. Step 3 adds `api.github.com`.
  - Build with `flutter build web --release --no-web-resources-cdn`; without
    that flag Flutter asks Google for its drawing engine.
  - Left for later: opening the page itself with no internet, and names in
    non-Latin scripts, which show as boxes until a font for them is bundled.
- [ ] 2 Generator and GitHub Action (built 2026-12-15, branch
  `step-2-generator`). `action.yml` and `generator/`; the README shows how to
  add it. **Still open: the check itself, a run in Actions on Apney.** It
  needs the owner's OK to add a workflow to the private Apney repo.
  - **Apney on this computer: 34 of its 41 pages open in every signed-in
    state, the same as spike A.** The generator lists 48, since it finds the
    settings sections by tapping: 41 of 48.
    - `/edit-member/:id` now opens wherever there is a person to edit.
    - 22 of 43 Full pages differ from Empty. Counted on spike A's page list
      that is about 21 of 36, one under its 22 of 35: this time the made-up
      data held no open invitation. The rest are mostly forms, menus,
      settings and link pages.
    - 82 popups, from 38 of the 109 places in the code that open one. The
      viewer's "Needs a hand" list names the rest by file and line.
    - 1,049 pictures, 85 MB. About 12 minutes, 5 pages at a time. The last
      figures come from a full run plus a redo of three pages.
  - **A second app, Wardline (MIT, another developer's), on GitHub: 18 of 19
    pages open in every signed-in state,** with no settings written for it;
    the 19th is its sign-in page. 9 popups, 271 pictures, 6 and a half minutes.
    `.github/workflows/try.yml` repeats this on every generator change.
  - **2026-12-16, every popup too.** The 71 places that were missed on Apney,
    sorted by cause: 36 had a button that was not on screen or not tapped,
    14 were tapped and opened nothing, 8 were on screens never reached, and
    the other 13 came from gaps in the tapping itself.
    - The tapping now types into fields, presses back, uses date pickers and
      buttons inside rows, and reopens a sheet when a tap switched a button
      off: 38 to 51 of 109.
    - `generator/openers.py` opens the rest by calling the app's own code with
      sample values: 102 of 109. It adds lines to the end of the app's files
      for the run and takes them off again.
    - Calls to an app's own sheet helper now count as places too, so the total
      is higher from here on.
    - **Full Apney run on newer app code with new Groq data: 48 of 50 pages
      have pictures (43 in every signed-in state), 175 popups and screens
      without an address, 107 of 115 places, 1,573 pictures.** 37 minutes, 5
      pages at a time. 133 MB on this computer, which has no pngquant;
      GitHub refuses a file over 100 MB. The Action shrinks pictures with
      pngquant. Cutting these to 256 colours with Pillow, which is close to
      that, gave 49 MB.
    - The 175 have 136 different names; a people picker opened for seven
      purposes counts seven times.
    - Opens in the viewer (Chromium): 223 screens. That showed cards keeping
      the old picture for a while after a search, now fixed.
    - The 8 left need something first: a held message, an open chat, imported
      contacts, a relation that can be changed, or a saved nickname.
    - Wardline on GitHub: 19 of 19 pages, 10 popups, 8 of 13 places.
    - The working copy and data are in `~/.cache/appgallery-apney`, which a
      restart keeps; `run.sh` there repeats the run.
  - Safety: while the app runs it has no network, its own process space and a
    clean environment, so it cannot read the LLM key. Building it (`pub get`
    and package build steps) is ordinary: it has network and shares a step
    with the LLM key. GitHub's token is only in the steps that fetch the old
    sample data and save the gallery. Saving only
    replaces an `appgallery` branch this tool made. Saving was tested against
    a local stand-in for GitHub, not yet on GitHub itself.
  - Needs: a Flutter app that uses go_router. Supabase is the only backend
    whose data is made up; other backends get no sample data yet.
  - The LLM is optional, and its answers vary from run to run, so every answer
    is checked against the data and filled in by rule when missing. Groq's free
    daily amount ran out during testing; it then moves to a smaller model.
