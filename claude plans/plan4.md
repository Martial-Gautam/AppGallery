# Plan 4 — Public launch: connect GitHub, walk the app's flow

## Aim (owner, 2026-12-19)

Someone connects their GitHub and sees every screen, popup, sheet, dialog,
notification and card of their app, and can travel through the app's flow
screen by screen, like a time machine.

## Where things stand (checked 2026-12-19)

- Plans 2 and 3 are coded but uncommitted: isolation required before Flutter
  starts (`make.sh`, `check_isolation.sh`), the Pages `viewer.yml` workflow,
  and the README/`action.yml` rewrite. Open boxes: a hosted Actions run, and
  the release gate.
- `main` has no Action, there is no tag, Pages is off (404), and there is no
  LICENSE. Every link in the README points at something that is missing.
- The viewer only opens a dropped `gallery.zip`. There is no GitHub connect
  (plan 1 step 3), and its CSP allows only its own address.
- Popups already record their parent page (`route` in `gallery.json`), but the
  viewer shows them as a flat list, with no way to go from a screen to what it
  opens.
- SnackBars, banners and toasts are not captured at all.
- This computer can't render any more: unprivileged user namespaces are
  refused (`uid_map: Operation not permitted`), and plan 2 now requires them.
  Rendering checks run on GitHub's runners (`try.yml`).
- No Apney-specific hints are left in `generator/`, and no spike pictures are
  tracked.

## Changes

1. **Ship plans 2 and 3.** Commit and push. `try.yml` checks isolation and
   Wardline on a hosted runner.
   Check: the run is green.
2. **Connect GitHub** (viewer).
   - The user enters `owner/repo`, with a fine-grained token for a private
     repo. The token stays in the tab's memory and goes only to
     `api.github.com`.
   - The viewer fetches `gallery.zip` from the `appgallery` branch with the
     raw media type. CSP: add `https://api.github.com` only.
   - With no gallery yet, **Set up** commits the workflow to the repo, starts
     it, and shows its progress until the gallery opens. This needs a token
     that can write contents, workflows and actions. A token without write
     access gets the YAML to copy instead. The README makes
     `publish: "true"` the main path, since a browser can't fetch an Actions
     artifact.
   - A demo gallery (Wardline, MIT) sits on this repo's own `appgallery`
     branch, so anyone can try the viewer with no token.
   - The ZIP stays the alternative.
   Check: unit tests on the client with fake HTTP; a live fetch from a real
   `appgallery` branch in Chrome.
3. **Walk the flow** (viewer). In the large view:
   - "Opens from here" lists the popups and pages the current screen opens.
   - A popup shows "Opened from …" to step back.
   - A trail of the screens visited, so you can jump back along it.
   Check: widget tests; a click-through on the Wardline gallery.
4. **Notifications** (generator). After each tap, a SnackBar or MaterialBanner
   is pictured like a popup. A custom overlay toast lands in "Needs a hand".
   Check: the `pack.py` self-check; the Wardline run on CI.
5. **Look and feel** (UI/UX agent): a start/connect page and gallery polish,
   within the strict CSP, bundled fonts and a11y rules. Static images (social
   card, icon) come from canvas-design.
   Check: `flutter analyze`, `flutter test`, a web build, screenshots at phone
   and desktop width.
6. **Release gate.** Only with the owner's yes:
   - add a LICENSE;
   - merge to `main`;
   - tag `v0.2.0`;
   - set Pages to Actions and deploy.
   Check: the hosted viewer opens a gallery fetched from GitHub.

## Left out

- History across commits ("time machine" read as versions). `publish.sh` keeps
  one commit on purpose, so that would be a separate design.

## Decisions

- 2026-12-19, owner:
  - "Time machine" means walking the flow.
  - Release after checks pass: merge, tag `v0.2.0`, Pages.
  - MIT licence.
  - Setup should be whatever is easiest, so one-tap. No data goes anywhere
    but the user's own GitHub.

## Progress

- [x] 1 Ship plans 2 and 3: `660e605`, plus the MIT licence `add6ce0`.
  Hosted run 50484801413 is green with isolation required, which closes
  plan 2's last box.
- [ ] 2 Connect GitHub
  - [x] `lib/github.dart`: reads `owner/repo` or a link, fetches the gallery,
    reads the latest run, and sets up. Setup finds the go_router app folder,
    commits the workflow and starts it. `lib/fetch.dart` uses the browser's
    fetch. 9 client tests with a fake GitHub.
  - [x] CSP: `connect-src 'self' https://api.github.com`.
  - [x] A sample gallery is on this repo's `appgallery` branch (Wardline, from
    CI run 50484801413). Fetched with no token, as the viewer would: 200
    straight away, `Access-Control-Allow-Origin: *`, 9.98 MB.
  - [x] README leads with connect, then Set up, with the YAML as the fallback.
  - [x] Connect page (`lib/connect.dart`, UI agent): Open, Set up, run progress, copy-YAML fallback, Try a sample, drop a zip. 29 tests pass, analyze is clean, and the web build works. Live in headless Chrome against api.github.com, Try a sample opened Wardline; the only outside requests were the preflight and the GET.
- [ ] 3 Walk the flow
  - [x] `Gallery.opensFrom` / `openedFrom` follow each popup's `route`. In the
    large view: "Opens from here", "Opened from …", a trail with Backspace to
    step back, and "opens N" on tiles. Widget test added.
  - [x] Tiles show "opens N" on the live sample; the trail is checked in headless Chrome by the UI agent.
- [x] 4 Notifications: `b82ab2d`. Hosted runs 50489834123 and 50491249023 are green. Wardline's gallery now has 2 notifications (its own toasts, from `/admin`), each pictured while showing. SnackBar and banner capture is proven on a local test app only, since Wardline has neither.
- [x] 5 Look and feel: new icons, a social card, OG tags, and viewer polish (wide windows get a side panel).
- [x] 6 Release gate (2026-12-19): MIT licence; `main` fast-forwarded to
  `5525c57`; tag `v0.2.0`; Pages built by Actions; Viewer run 50511732085
  deployed. https://martial-gautam.github.io/AppGallery/ serves the
  `connect-src 'self' https://api.github.com` policy. In headless Chrome, Try
  a sample opened the gallery, and History showed "Opens from here (2)". The
  only outside requests went to api.github.com. The sample branch holds the
  gallery from run 50491249023.
- [ ] Set up end to end on a real repo (only tested against a fake GitHub).
