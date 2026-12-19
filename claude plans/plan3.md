# Plan 3 — Prepare the public beta

## Outcome

A user can follow the README to install a versioned Action, get a gallery from
their repository, and open it in a hosted viewer. Stage the release files on
the current branch without changing the running project or publishing a beta.

## Changes

- Add a viewer workflow that runs analysis and tests and builds the
  self-contained web bundle for the Pages project path. Use a manual deployment
  on the default branch so regular checks cannot publish the site.
- Update the existing README with the beta install and viewer URLs, supported
  inputs, the status of those URLs before the beta is published, and the
  difference between saving to a branch and keeping the ZIP as an Actions
  artifact. Use read-only permissions for the artifact example.
- Verify the existing branch publisher against a disposable local repository.
  Include first publish, refresh, and refusal to replace an unrelated branch.

## Release gate

- Review and merge the release changes, select the repository license if
  releasing as open source, and create the `v0.2.0` release tag.
- Enable GitHub Actions as the Pages source, manually deploy, and open the
  hosted viewer. The release assumes the existing GitHub repository name and
  current `0.2.0` version.
- From a separate trusted test repository, run the documented workflow using
  the tag with `publish: true`. Verify the gallery reaches the `appgallery`
  branch and imports in the hosted viewer. Verify the artifact example using a
  read-only token.

## Verification

- Check workflow syntax and expressions, run Flutter analysis and tests, and
  build at `/AppGallery/`. Open the Wardline CI gallery in Chrome.
- The review is complete when these checks pass locally. The beta is ready
  when the separate release gate passes on GitHub.

## Progress

- [x] Confirmed the repository is public, `main` lacks the Action, and there
  is no release tag or live Pages viewer.
- [x] Added the manual viewer deployment workflow and versioned install
  instructions. Validated both workflows and the README example with
  `actionlint`.
- [x] Passed analysis and all seven viewer tests, built for `/AppGallery/`,
  and opened the Wardline CI gallery in Chrome. The viewer made no external
  page requests during the smoke test.
- [x] Verified the publisher creates and refreshes its branch and leaves an
  unrelated branch intact on a disposable Git remote.
- [ ] Complete the GitHub release gate.
