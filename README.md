# AppGallery

Flick through every screen of your Flutter app like a phone gallery: each page,
sheet and dialog, in every state (full, empty, loading, error, offline, signed
out), at several sizes, in light and dark, and with large text.

Your code stays with you. The pictures are made by your own GitHub, saved in
your own repo, and opened by a web page that has no server behind it.

## Make a gallery of your app

Add `.github/workflows/appgallery.yml` to your repo, then press **Run workflow**
on its Actions page:

```yaml
name: AppGallery
on: workflow_dispatch
permissions:
  contents: write # to save the gallery on this repo's "appgallery" branch
jobs:
  gallery:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with: { persist-credentials: false } # your app's code never holds a key to your repo
      - uses: Martial-Gautam/AppGallery@main
        with:
          llm-key: ${{ secrets.GROQ_API_KEY }} # optional, for realistic sample data
```

When it finishes, download `gallery.zip` from the `appgallery` branch and drop it
on the viewer. In a public repo that branch is public too.

Works today with apps that use `go_router`. Signed-in pages need Supabase.
[action.yml](action.yml) lists every setting, such as `app-dir` for an app in a
subfolder and `light-prefs` for an app with its own theme switch.

## How it works

Your app's real `main()` runs on GitHub's machine with a made-up world around
it. Every request is answered on the spot with sample data built from your
Supabase migrations, so nothing reaches your real backend. Each page opens in
each state, everything on it is tapped, and whatever opens is photographed too.
What could not be opened is listed in the gallery under "Needs a hand".

With an `llm-key`, the model you chose (Groq unless you set another) receives
the start of your README, your table and column names, and the code that reads
them. It makes the sample data once; later runs reuse it.

## Work on AppGallery

- `lib/` is the viewer, in Flutter web:
  `flutter build web --release --no-web-resources-cdn`
- `generator/` makes the pictures:
  `generator/make.sh <copy of an app> <output folder>`
