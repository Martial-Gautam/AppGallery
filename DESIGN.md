---
name: Screenwalk
description: Every screen of your Flutter app, in every state, drawn as a construction drawing set.
colors:
  vellum: "#eef0ec"
  paper: "#f8f9f6"
  ink: "#22262a"
  graphite: "#4a5157"
  hairline: "#b9c0c4"
  redline: "#c8282e"
  redline-deep: "#a51f24"
typography:
  display:
    fontFamily: "National Park, Work Sans, sans-serif"
    fontSize: "clamp(2.5rem, 4vw, 3.6rem)"
    fontWeight: 700
    lineHeight: 0.98
    letterSpacing: "-0.03em"
  headline:
    fontFamily: "National Park, Work Sans, sans-serif"
    fontSize: "clamp(2rem, 4.4vw, 3.6rem)"
    fontWeight: 700
    lineHeight: 1
    letterSpacing: "-0.02em"
  title:
    fontFamily: "National Park, Work Sans, sans-serif"
    fontSize: "1.25rem"
    fontWeight: 700
    lineHeight: 1.15
    letterSpacing: "-0.02em"
  body:
    fontFamily: "Work Sans, system-ui, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 400
    lineHeight: 1.6
    fontFeature: "lnum"
  label:
    fontFamily: "National Park, Work Sans, sans-serif"
    fontSize: "0.72rem"
    fontWeight: 700
    lineHeight: 1
    letterSpacing: "0.1em"
  action:
    fontFamily: "National Park, Work Sans, sans-serif"
    fontSize: "1.2rem"
    fontWeight: 700
    lineHeight: 1
    letterSpacing: "-0.01em"
  mono:
    fontFamily: "ui-monospace, SFMono-Regular, Menlo, Consolas, monospace"
    fontSize: "0.84rem"
    fontWeight: 400
    lineHeight: 1.55
rounded:
  none: "0"
  circle: "50%"
spacing:
  sheet-pad: "clamp(16px, 3.4vw, 48px)"
  row: "9px"
  gap-sm: "12px"
  stack: "22px"
  gap-md: "24px"
components:
  button-primary:
    backgroundColor: "{colors.redline}"
    textColor: "#ffffff"
    typography: "{typography.action}"
    rounded: "{rounded.none}"
    padding: "0 22px"
    height: "60px"
  button-primary-hover:
    backgroundColor: "{colors.redline-deep}"
    textColor: "#ffffff"
  button-primary-small:
    backgroundColor: "{colors.redline}"
    textColor: "#ffffff"
    rounded: "{rounded.none}"
    padding: "0 22px"
    height: "52px"
  button-attached:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    rounded: "{rounded.none}"
    padding: "0 18px"
  button-attached-hover:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.paper}"
  input-field:
    backgroundColor: "{colors.vellum}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.none}"
    padding: "13px 12px"
  sheet:
    backgroundColor: "{colors.vellum}"
    textColor: "{colors.ink}"
    rounded: "{rounded.none}"
  title-block:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    rounded: "{rounded.none}"
    padding: "clamp(28px, 3vw, 40px) clamp(22px, 2.4vw, 34px)"
  sheet-plate:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.none}"
    padding: "7px 12px"
  index-tab:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    rounded: "{rounded.none}"
    padding: "18px clamp(16px, 3.4vw, 48px) 18px 24px"
  index-tab-selected:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.ink}"
  detail-bubble:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.circle}"
    width: "clamp(170px, 15vw, 236px)"
---

# Design System: Screenwalk

## Overview

**Creative North Star: "The Drawing Set"**

Screenwalk presents an app the way an architect presents a building: as a set of numbered sheets. Each screen is a sheet, each state an elevation of it, and each popup a detail called out from the screen that opens it. The page is vellum with graphite linework; one redline marks what is chosen or called out. The real screenshots carry all the colour, so the system around them stays near-monochrome and lets them read true.

Density is that of a working drawing: hairline sheet borders, a title block on the right, sheet numbers in a plate at each sheet's corner, dimension ticks under elevation captions, and detail bubbles joined to their source by a leader line. The type is lettering, not marketing: National Park for titles and labels, Work Sans for reading text. Motion is drafting: leader lines draw themselves when a sheet scrolls into view, and detail bubbles open after their leader lands.

The world rejects the centred headline over a screenshot in a browser frame and a row of feature cards (direction contract), and the owner rejects anything that reads as a generic SaaS template or feels heavy or slow (PRODUCT.md).

The build differs from the direction contract in a few places, and the build is what this file records. The hero bubble pulls out the Offline notice rather than the History bottom sheet. Leaders draw on scroll only; nothing in the build reacts to hover or pointer proximity. The "one charged, empty field per sheet" raise is not visibly built.

**Key Characteristics:**
- Every section is a bordered sheet with a sheet number plate in its bottom-right corner.
- Square corners everywhere; circles appear only as drawing symbols (detail bubbles, split-circle tags, note numerals).
- Redline is the only chromatic colour the system adds.
- Real app screenshots are the only imagery, outlined in ink like drawings on a sheet.
- Leader lines connect a screen to what it opens.

## Colors

A vellum-and-graphite drafting palette with a single redline.

### Primary
- **Redline** (`redline`): the primary action (Try the sample), leader lines and their end dots, sheet and detail numbers inside figures and the hero's sheet name, step numerals, the walked tick, the selected sheet index tab's inset bar, the nav hover underline, the focus ring, text selection and the caret.
- **Deep Redline** (`redline-deep`): the hover state of the primary action, and invalid input text.

### Neutral
- **Vellum** (`vellum`): the ground of every sheet, the page and the repo field. It is also the browser theme colour and the PWA background.
- **Paper** (`paper`): raised drawing surfaces: the title block, the sheet number plate, the selected index tab, the attached button, the backing behind screenshots, and detail bubbles.
- **Ink** (`ink`): all text, every structural line (sheet borders, rules, outlines around pictures) and the mark. It is also the dark ground of the YAML code block.
- **Graphite** (`graphite`): secondary reading text: ledes, sheet-head paragraphs, step and note bodies, and unselected index numbers.
- **Hairline** (`hairline`): soft dividers between steps, and the scrollbar thumb. Never a structural border.

### Named Rules
**The One Redline Rule.** Redline marks what is chosen, called out or acted on, and nothing else. It never fills a panel, never colours body text, and never appears as a decorative wash.

**The Ink Line Rule.** Structure is drawn in ink: 1.5px for sheet and title-block borders, 1px for internal rules and picture outlines. Hairline grey is for soft dividers only; at 1.6:1 on vellum it cannot carry structure.

## Typography

**Display Font:** National Park (with Work Sans, sans-serif)
**Body Font:** Work Sans (with system-ui, sans-serif)
**Label/Mono Font:** National Park for labels; ui-monospace for code

Both families are OFL and self-hosted as WOFF2 in `site/fonts`. National Park Bold and Work Sans Regular are preloaded.

**Character:** National Park reads like signage lettering, which fits drawing titles and sheet numbers. Work Sans is a quiet grotesque that keeps the reading text out of the way.

### Hierarchy
- **Display** (700, fluid 2.5–3.6rem, tight leading, -0.03em): the hero headline in the title block only.
- **Headline** (700, fluid 2–3.6rem, leading 1, -0.02em): sheet-head titles, one per sheet, balanced.
- **Title** (700, 1.25–1.3rem): step and note headings.
- **Body** (400, 1.0625rem, leading 1.6, lining numerals): reading text, held to 46–52ch in sheet heads and notes.
- **Label** (700, 0.72rem, 0.08–0.1em tracking, uppercase): sheet numbers, figure captions, title-block row keys, form labels and nav links.
- **Action** (700, 1.2rem, -0.01em): the primary button. The small variant is 1.05rem.
- **Mono** (400, 0.84–0.9em): the workflow YAML and inline code.

### Named Rules
**The Lettering Rule.** National Park is always set Bold. Headlines are tight and balanced; labels are small, tracked and uppercase. Work Sans carries every sentence a person reads.

**The Sheet Number Rule.** Uppercase tracked labels identify a sheet, detail, figure, tab or row (A-201, Detail 3 / A-501, Sample). They sit inside the thing they name. They never sit above a section headline as a decorative kicker.

## Layout

Every section is a sheet: a 1.5px ink border inset from the viewport by the sheet padding, with the sheet number plate hanging off its bottom-right corner. Sheets stack vertically with no other separators. A sticky 64px header with a 1px ink bottom rule sits above them; scroll padding is 80px.

- **Hero (A-201):** a two-column grid. The left field holds four elevations of one screen in equal columns. The right title block has a fixed fluid width (320–400px) and is separated by a 1.5px ink rule; its headline is pushed to the bottom with auto margin. The sheet fills the viewport height below the header.
- **Sheet head:** a 1.2fr / 1fr grid. The headline sits on the left and graphite text on the right, aligned to the bottom, with a 1px ink rule beneath.
- **States (A-301):** a 220px sheet index column beside a five-up strip that scrolls horizontally with snapping.
- **Flow (A-501):** a four-column plan. The parent screen sits in column 1, column 2 is open space for the leaders, and the children sit in columns 3 and 4.
- **Set (A-001):** an auto-fill grid of thumbnails, at least 128px wide.
- **Notes and steps:** auto-fit columns at least 210px wide with circled or large redline numerals.

Responsive behaviour:
- **Under 1100px:** the flow plan becomes three columns and the leaders hide.
- **Under 900px:**
  - The title block moves above the elevations.
  - The elevations become a snapping horizontal scroller.
  - The detail bubble and its leader hide.
  - Sheet heads collapse to one column.
  - The sheet index becomes a horizontal tab row with a bottom inset bar.
  - The nav keeps only Source.
- **Under 520px:** sheets inset 12px, and the set grid becomes three columns without route captions.

The spacing rhythm is fluid. Sheet padding scales from 16 to 48px; stacks use 22–24px gaps; title-block rows use 9px.

## Elevation & Depth

Depth comes from linework, not layers. Surfaces sit flat on vellum and are separated by ink borders and paper fills. The only shadows are soft, low and negatively spread. They lift the screenshots and the primary action off the sheet the way a print lifts off a drafting table, and they never outline a container.

### Shadow Vocabulary
- **Print lift** (`box-shadow: 0 22px 40px -28px rgb(34 38 42 / .5)`): under screenshots in the elevations and the flow plan.
- **Print lift, hover** (`box-shadow: 0 22px 32px -22px rgb(34 38 42 / .6)`): set thumbnails on hover, together with a 4px rise.
- **Bubble halo** (`box-shadow: 0 0 0 6px var(--vellum), 0 26px 48px -26px rgb(34 38 42 / .55)`): a vellum ring that cuts the bubble out of the linework, plus lift.
- **Redline glow** (`box-shadow: 0 14px 28px -18px rgb(200 40 46 / .9)`): under the primary action. It deepens on hover.
- **Focus halo** (`box-shadow: 0 0 0 3px rgb(200 40 46 / .25)`): the repo field row while focused.

### Named Rules
**The Linework-First Rule.** Containers are defined by ink borders. Shadows belong only to pictures, the bubble and the primary action, and always as a soft drop below; never as a border substitute or a hard offset.

## Shapes

All rectangles are square-cornered: sheets, title block, buttons, input rows, plates, tabs and the code block. Circles are drawing symbols and are native to the world: the detail bubble (a clipped circle at 1.5px ink), the detail tag (a circle split by a horizontal rule, the detail number over the sheet number), the numbered note discs, and the end dots on leader lines. The mark is the same detail tag with a redline leader. Dimension ticks (1px ink end-stops) sit under each elevation caption.

**The Square Sheet Rule.** No rounded rectangles. A shape is either a square-cornered sheet element or a full circle drawing symbol.

## Components

### Buttons
- **Shape:** square corners (0).
- **Primary (Try the sample):** a redline fill with white Action lettering, at least 60px tall with 22px side padding. The text and a stroked arrow are spread to either end, over the redline glow.
- **Hover / Focus:** the fill deepens to Deep Redline, the glow deepens, and the arrow slides 5px right with the drafting ease. Pressing sinks it 1px. Focus shows a 2px redline outline offset 3px.
- **Small primary:** the same, at least 52px tall with 1.05rem text. It is used for "Open the full sample".
- **Attached (Open):** a paper fill with ink National Park text, joined to its input by a 1.5px ink left rule. On hover it inverts to ink with paper text.
- **Ghost on ink (Copy):** a 1px light-grey outline with light text on the ink code block. On hover it inverts.

### Inputs / Fields
- **Style:** a single row with a 1.5px ink border on vellum. The input is borderless inside it, in Work Sans at 1rem. The attached button sits flush to the right. The label above it is a Label.
- **Focus:** the row gets the redline focus halo, and the caret is redline.
- **Error:** invalid text turns Deep Redline after the person has interacted with the field.

### Navigation
- **Header:** the mark and the Screenwalk wordmark on the left. On the right are uppercase tracked National Park links, 0.78rem.
- **Hover:** a 1.5px redline underline draws in from the left over 0.5s.
- **Mobile:** below 900px only the external Source link stays.

### Sheet and Sheet Number Plate
The section container: vellum, a 1.5px ink border, and a paper plate overlapping the bottom-right corner with the sheet's number and position ("A-301 · Sheet 2 of 6") as a Label.

### Title Block
A paper panel bounded by a 1.5px ink rule. It holds the headline, the lede, the primary action, the repo field and a definition list of project rows. Rows have tracked Label keys in an 88px column, with 1px ink rules between them. The footer repeats the title block as the closing identity.

### Sheet Index (tabs)
A vertical list of tabs. Each tab shows its sheet number as a Label over the screen name in 1.15rem National Park. The selected tab gets a paper fill and a redline number. A tab that has been viewed shows a small redline revision tick, which draws in by scaling. Arrow keys move between tabs. Below 900px the bar moves to the bottom edge.

### Elevation Figure
A screenshot on paper with a 1px ink outline and print lift. Its caption sits above it as a Label, on a 1px ink rule with dimension end-ticks.

### Detail Bubble and Leader
A circular, enlarged crop of a screenshot with a 1.5px ink border, the bubble halo and a split-circle detail tag caption. A 1.5px redline leader with a 3.5px dot runs from the source point on a screenshot to the bubble's edge. In the flow plan, leaders route from the parent's right edge over the open column into the top of each child.

### Motion
- **Easing:** a single drafting ease, `cubic-bezier(.16, 1, .3, 1)`.
- **On scroll into view (35% visible):**
  - leaders draw by dash offset over 1.1s;
  - bubbles and their captions open with a circular clip over 0.9s, after a 0.55s delay;
  - flow children slide in from 14px left, staggered 0.5s and 0.75s.
- **Changing tabs:** the state strip blurs and fades out, then back in.
- **Reduced motion:** every transition is cut to zero. All content is fully visible without JS.

## Do's and Don'ts

### Do:
- **Do** put every new section on a sheet: a 1.5px ink border, vellum ground and a numbered plate in the bottom-right corner.
- **Do** keep redline for the chosen, the called-out and the primary action: leaders, sheet numbers in figures, the selected state, focus.
- **Do** outline every screenshot in 1px ink on a paper backing, and lift it with the print shadow.
- **Do** connect a popup to its parent screen with a redline leader and a detail tag, rather than placing it loose.
- **Do** set titles and labels in National Park Bold and every sentence in Work Sans.
- **Do** show real screenshots from a Screenwalk run as the only imagery.
- **Do** keep everything visible without JS and with reduced motion; motion only draws what is already there.

### Don't:
- **Don't** use rounded rectangles; corners are square, and circles are reserved for drawing symbols.
- **Don't** use a centred headline over a screenshot in a browser frame, or a row of feature cards.
- **Don't** add a second accent colour, gradients or tinted panels; the screenshots supply the colour.
- **Don't** place an uppercase tracked label above a headline as an eyebrow; labels identify the thing they sit in.
- **Don't** use hairline grey for structural borders.
- **Don't** use generated, stock or mocked-up imagery, or any picture from a private app.

## Asset Provenance

Every shipping raster comes from a real capture or from an authored vector. There is no generated imagery.

- **`site/shots/*.webp`** (560×1244 and 360×800): real screenshots of the Wardline sample gallery (Wardline is an MIT-licensed Flutter app with fictional data). They were made by Screenwalk's own CI run (PRODUCT.md cites run 50491249023) and saved as WebP for the site. The CI writes PNGs into `gallery.zip`; the resize and WebP conversion step is not in the repo.
- **`site/brand/favicon-32.png`, `icon-180.png`, `icon-192.png`, `icon-512.png`:** rendered from the authored SVG mark (`site/brand/mark.svg`) with headless Chrome.
- **`site/brand/social.png`** (1200×630): rendered from an HTML social card with headless Chrome. The card's source HTML is not in the repo.
- **`web/favicon.png`, `web/icons/Icon-192.png`, `web/icons/Icon-512.png`:** byte-identical copies of `site/brand/favicon-32.png`, `icon-192.png` and `icon-512.png`.
- **`web/icons/Icon-maskable-192.png`, `Icon-maskable-512.png`:** rendered from the same SVG mark with headless Chrome. They match no file in `site/brand`.
- **Vectors:** `site/brand/mark.svg`, `favicon.svg` (with a dark-scheme variant), `wordmark.svg`, `lockup.svg` and `lockup-reversed.svg` are authored SVG.
- **Fonts:** National Park and Work Sans, OFL, self-hosted. The licence files are in `site/fonts`.
