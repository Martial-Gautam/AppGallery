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

- [ ] 1 Ship plans 2 and 3
- [ ] 2 Connect GitHub
- [ ] 3 Walk the flow
- [ ] 4 Notifications
- [ ] 5 Look and feel
- [ ] 6 Release gate
