# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Stack

- Owner's choice, 2026-12-19:
  - The landing page is hand-built static HTML/CSS with a little JS, and no
    framework.
  - The existing Flutter web viewer moves to `/app/`.
  - Hosting stays on GitHub Pages, deployed by `.github/workflows/viewer.yml`.
- There is no custom domain.

## Users

Owner: "everyone involved in app development". The roles below come from
how each uses the product. They are inferred, not interviewed.

- **Flutter developers:** the makers. They add the workflow, read what
  failed under "Needs a hand", and check every screen and state without
  clicking through the app or seeding data.
- **Designers:** they check the built app against their design, in every
  state, size, theme and text size, including the empty and error states
  nobody mocked.
- **Product managers:** they walk the flows to review or spec a feature,
  with a link and nothing to install.
- **QA and release reviewers:** they look at the edge states (empty, error,
  offline, signed out, 2× text, small phone, tablet, landscape) before a
  release.
- **Accessibility reviewers:** they look at large text, contrast and
  layout at each size.
- **Copywriters and localisers:** they read every string in context,
  popups and notifications included.
- **Tech leads, new team members and support writers:**
  - leads see the whole surface of the app at once;
  - newcomers learn the app's map;
  - writers find the screen they need to document.
- **Founders, clients and stakeholders:** they see the app without
  installing a build.

## Product Purpose

- Screenwalk shows every screen of a Flutter app in every state: pages,
  popups, sheets, dialogs and notifications.
  - States: full, empty, loading, error, offline, signed out.
  - Sizes: small phone, large phone, tablet, landscape.
  - Also light and dark, and normal and large text.
- From any screen, the viewer steps into what that screen opens and back
  along a trail, so a team can walk the app's flow. The owner calls this
  "like a time machine".
- Success: someone connects a repo and, without running the app, sees
  every screen a person could meet.

## Positioning

- The pictures come from the app's own code, run on the developer's own
  GitHub runner, with sample data generated from the repo. They are not
  hand-made mockups or a manual screenshot session.
- There is no Screenwalk server or account. The gallery stays in the
  user's repo, and the viewer is static files talking only to
  api.github.com.
- Popups and notifications are linked to the screen that opens them, so
  the flow can be walked, not just browsed.

## Operating Context

- **Setup:** add one workflow (by hand, or with one tap from the viewer
  using a fine-grained token). A run takes 5–40 minutes on GitHub's Ubuntu
  runners.
- **Output:** `gallery.zip` (`gallery.json` plus PNGs) on the repo's
  `appgallery` branch, or kept as a workflow artifact.
- **Viewer:** a grid of screens; filters by state, size, theme and text
  size; a large view with swipe and arrow keys; "Opens from here",
  "Opened from …" and a trail; "Needs a hand" lists what could not be
  pictured.
- **Typical scenes:** a developer's desk; design and QA review meetings
  with a shared screen; a pre-release pass; a link sent in chat.

## Capabilities and Constraints

- **Apps it works with:** Flutter apps that use go_router. Supabase apps get
  sample data generated from their migrations. Firebase apps start, but
  Auth and Firestore data are not faked.
- **Sample data:** richer data from an LLM key (Groq or another
  OpenAI-format provider) is optional.
- **Running the app:** it runs with no network and its own process space.
  Generation stops when the runner can't provide that isolation.
- **Size:** galleries have to fit GitHub's 100 MB file limit. A larger one
  drops to one size.
- **The viewer:**
  - Its CSP allows connect-src `'self'` and api.github.com only.
  - Fonts are bundled, and there is no analytics.
  - The token lives in tab memory only.
- **Licence and version:** MIT, version `0.2.0` beta. The Action is
  `Martial-Gautam/AppGallery@v0.2.0`.
- **Undecided:**
  - when the repo, Action and site URL move to the new name;
  - history across commits (versions over time), which is not built.

## Brand Commitments

- **Name:** Screenwalk. Chosen 2026-12-19; it replaces "AppGallery", which
  is Huawei's app store brand.
- **Copy:**
  - Plain and positive: don't write a negative sentence unless the meaning
    needs it.
  - Familiar button names: Continue, Cancel, Done, Skip, Save, Next, Back,
    Open, Set up.
- **Owner's anti-references:** it must not look like a generic SaaS
  template, and must not feel heavy or slow.

## Evidence on Hand

- **Live sample:** a gallery of Wardline, an MIT-licensed Flutter app by
  another developer, on this repo's `appgallery` branch (CI run
  50491249023).
  - 19 screens, 8 popups, 2 notifications, 2 pages without a route.
  - About 300 pictures, 10.7 MB.
- **Working product:** the viewer at
  https://martial-gautam.github.io/AppGallery/.
- **Run figures from the owner's private app (Apney):** may be described
  only in general terms. Never show its pictures or name its data
  publicly.
- **Absent, and never to be invented:** customers, user counts,
  testimonials, press, company logos, benchmarks, pricing. It is free.

## Product Principles

1. Show, don't describe: the real gallery is the proof.
2. Your code and pictures stay with you: no server of ours, no account.
3. Every state is a first-class screen, not an afterthought.
4. The flow matters as much as the screen.
5. Fast and light: the first view should never wait on a heavy download.

## Accessibility & Inclusion

- Target WCAG 2.2 AA.
- Keyboard throughout.
- Respect reduced motion and text scaling.
- Icon-only controls carry labels.
