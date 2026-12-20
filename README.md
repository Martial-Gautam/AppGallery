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
