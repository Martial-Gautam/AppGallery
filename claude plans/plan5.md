# Plan 5 — Screenwalk: brand and product site

## Aim (owner, 2026-12-19)

Make the site look and feel like a professional product:

- a logo, wordmark and brand identity;
- a page designed by a professional;
- smooth animation and transitions.

Hosting stays on GitHub Pages; there is no domain.

## Decisions (owner, 2026-12-19)

- **Rename:** AppGallery becomes **Screenwalk**, since AppGallery is
  Huawei's app store. Repo, Action and URL move later, with the owner's OK.
- **Stack:** a hand-built static HTML/CSS landing page at the root; the
  Flutter viewer moves to `/app/`.
- **Hosting:** GitHub Pages.
- **Audience:** everyone in app development; roles are in PRODUCT.md.
- **First action:** Try the sample.
- **What the page must prove:**
  - every screen and state;
  - walking the flow;
  - private by design;
  - free and open source.
- **What would feel wrong:** a generic SaaS template, or a heavy, slow page.

## Steps (impeccable new-work flow, code-led: no image generation here)

1. PRODUCT.md. Check: the file exists with the confirmed facts.
2. Visual direction: seven candidates from the audience's world,
   `concept-seed`, then the decision page. Check: the owner locks one.
3. Direction contract in the surface brief. Check: six blocks and the seed
   reference.
4. Brand:
   - a design philosophy (canvas-design);
   - a logo mark and wordmark as SVG (logo-design checks: 16 px,
     one-colour, reversed);
   - the identity board PNG/PDF;
   - favicon, app icons and the social card.
   Check: the logo-design test sheet; the board viewed.
5. Landing page `site/index.html`, plus CSS and JS:
   - the first viewport proves the mechanism with real Wardline pictures;
   - Try the sample opens `/app/#sample`.
   Check: screenshots at 1440 and 390, every state driven, reduced motion,
   no external requests, Lighthouse-style weight under 500 KB before the
   pictures.
6. Viewer:
   - `/app/` base href;
   - the new identity in `style.dart`;
   - the app's name and wording become Screenwalk;
   - a `#sample` deep link.
   Check: `flutter analyze`, `flutter test`, web build.
7. Workflow: the Pages bundle is the site at the root and the viewer under
   `app/`. Check: actionlint, a deploy, the live site in headless Chrome.
8. Finish: the impeccable detector, a fresh finish reviewer, then the
   documenter writes DESIGN.md. Check: the verdict; DESIGN.md and
   `.impeccable/design.json` exist.

## Left out

- Renaming the GitHub repo and Action: this needs the owner's yes, and it
  changes `uses:` for anyone already set up.
- A custom domain, analytics, a blog or docs site.

## Progress

- [x] 1 PRODUCT.md
- [x] 2 Direction: the owner picked **Drawing Set** (impeccable's pick) over
  the rolled Press Proof.
- [x] 3 Contract: `.impeccable/surfaces/site-index-html.md`.
- [x] 4 Brand: a detail-callout mark (top half filled, red leader to a dot),
  a National Park wordmark outlined to SVG, lockups, favicon, icons and a
  1200×630 social card in `site/brand/`. No canvas-design board: the site
  itself is the identity's expression.
- [x] 5 Landing page: six sheets (A-201 hero, states, flow, sheet index,
  general notes, start). Fonts 53 KB; 46 WebP pictures. Checked at 1440 and
  390 in headless Chrome; no outside requests.
- [x] 6 Viewer: `/app/`, the drawing-set palette in `style.dart`, Screenwalk
  wording, `#sample` and `#repo=owner/name` deep links (3 new tests, 32 pass).
  Fixed: hash routes like `#sample` were treated as route names.
- [ ] 7 Deploy
- [x] 8 Finish:
  - Detector: only the intentional sheet-frame "cramped padding" flags and
    the 7px text inside the drawn callout tag remain.
  - Fresh finish review, verdict **fix**. Fixed: the states sheet showed
    byte-identical pictures under different state names (the sample's
    loading/error/sign-in looks repeat Full for those screens), so it now
    shows only distinct looks and leads with Patient (five distinct states);
    Copy covered code; flow leaders now also route on tablets; bubble crop;
    the bubble now shows on phones; notes grid; the side-stripe tab; tall
    window headline gap.
  - Code review: no security issues. Fixed the `#repo=owner/name` slash
    strip and the form `pattern` hyphens.
  - The documenter wrote DESIGN.md and `.impeccable/design.json`, with
    raster provenance.

## Open after this plan

- Generator: for some screens the Loading, Error and Signed-out looks come
  out identical to Full (Wardline Dashboard, Patients, Login). Worth a look in
  the generator's state simulation.
- Viewer: still Roboto with 4px corners; its input border `#A7AEB2` is about
  2.1:1 on paper.
- Rename the GitHub repo and Action (needs the owner's yes).
