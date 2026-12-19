# Plan 2 — Require isolation for gallery generation

## Outcome

AppGallery runs the Flutter app to take screenshots only when Linux network
and process isolation are available. The existing generator, fixtures, states,
and gallery format keep working on a supported runner.

## Changes

- Move the isolation check in `generator/make.sh` ahead of Flutter dependency
  resolution and builds. Use the existing unprivileged namespace first and
  the GitHub Actions fallback second. Check the same unprivileged execution
  path the renderer will use.
- Fail with a clear message if neither path works. Keep the existing
  environment filtering and separation of sample generation from rendering.
- Update the Action inputs and README to explain the trusted-repository
  requirement, runtime isolation, optional fixture provider, and best-effort
  capture. AppGallery still uses the project's normal Flutter build.

## Verification

- Check Bash syntax and run the existing generator self-checks.
- Use a temporary app and controlled command stubs to prove an unavailable
  namespace stops the generator before Flutter starts. Exercise both supported
  namespace selection paths and check that they still reach Flutter setup.
- Run the generator against a disposable Flutter app that checks for
  non-loopback network interfaces during startup. Check the output ZIP for its
  route and all six capture states.
- The Wardline workflow remains the hosted generator check for the next run.

## Progress

- [x] Confirmed the existing fallback renders without a Linux namespace.
- [x] Required isolation and documented the build and capture behavior.
- [x] Ran Bash syntax checks, all four generator self-checks, and the startup
  regression checks wired into CI.
- [x] Generated a ZIP for a disposable Flutter app on Linux and opened it in
  Chrome. The app verified it had no non-loopback interface, and the ZIP
  contained the full, signed-out, empty, error, offline, and loading captures.
- [ ] Confirm the changed generator on GitHub-hosted Actions.
