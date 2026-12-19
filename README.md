# AppGallery

Browse captured Flutter pages, sheets, and dialogs like a phone gallery. Compare
states such as full, empty, loading, error, offline, and signed out. Available
captures can also include different sizes, text scales, and themes.

The generator runs in your GitHub Actions workflow. The static viewer reads
the gallery ZIP in your browser tab.

## Make a gallery of your app

AppGallery supports Flutter apps using `go_router`. Simulated signed-in
states require Supabase. Use a trusted app repository and a GitHub-hosted Ubuntu
runner. See [Action inputs](action.yml) for options such as `app-dir` and
`light-prefs`.

The example uses the `v0.2.0` beta tag. Before the tag and hosted viewer are
available, use a commit SHA from a branch containing the Action and build the
viewer locally.

Add `.github/workflows/appgallery.yml` to your repository's default branch,
then select **Run workflow** on its Actions page.

```yaml
name: AppGallery
on: workflow_dispatch
permissions:
  contents: read
jobs:
  gallery:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false }
      - id: appgallery
        uses: Martial-Gautam/AppGallery@v0.2.0
        with:
          publish: "false"
      - uses: actions/upload-artifact@v7
        with:
          name: appgallery
          path: ${{ steps.appgallery.outputs.gallery }}
          if-no-files-found: error
```

Download the **appgallery** artifact from the finished workflow, extract
`gallery.zip`, and open it in the [AppGallery viewer](https://martial-gautam.github.io/AppGallery/).

To save the gallery on an `appgallery` branch, set `publish: "true"` and give the
job `permissions: { contents: write }`. Download `gallery.zip` directly from
that branch. The branch is public when the source repository is public.

## How it works

Dependency resolution and compilation follow the project's normal Flutter build
process. For capture, AppGallery runs your app's `main()` with the network
disabled and with a separate process namespace. Generation stops if the runner
can't provide that isolation. Use sample values for build-time defines.

AppGallery generates sample data from Supabase migrations when available and
tries to capture discovered routes and popups. Coverage depends on the app and
its dependencies. **Needs a hand** lists detected routes and popup call sites
that could not be captured.

Optional richer sample data requires an `llm-key`, which you can pass as
`llm-key: ${{ secrets.GROQ_API_KEY }}`. Only enable this for code you trust to
build with that key and when you are comfortable sending the start of your
README, table and column names, and the code that reads them to the configured
model provider. When branch publishing is enabled, later runs can reuse the
saved fixtures.

## Work on AppGallery

- `lib/` is the viewer, in Flutter web:
  `flutter build web --release --no-web-resources-cdn`
  Serve `build/web/` with a local static server to try it.
- `generator/` makes the pictures:
  `generator/make.sh <copy of an app> <output folder>`

To deploy the viewer, set **Settings → Pages → Source** to **GitHub Actions**,
then manually run the **Viewer** workflow on the default branch.
