# Wohnflächen-Check: status

Memory between builder runs. Read this first, update it last.

Pitch: scan your flat with the iPhone's LiDAR and get the living area under the Wohnflächenverordnung (WoFlV), the gap
to the area in the rental contract, and a PDF report. Rent increases and Betriebskosten depend on the real area
(BGH VIII ZR 266/14, VIII ZR 220/17); more than 10 % less than in the contract lets tenants reduce the rent
(BGH VIII ZR 295/03). No on-device WoFlV competitor.

**Where the code lives:** `idea-lab-apps/wohnflaechen-check/` on `main`. Workflow:
`.github/workflows/wohnflaechen-check.yml`, runs on pushes to main that touch this folder. Bundle id
`de.maxkoch.wohnflaeche`, home screen name "Wohnfläche", iOS 17, iPhone and iPad.

## Done
- 12 Dec 2026 (run 1): MVP.
  - Core `WohnflaecheCore` (Linux-testable, 45 tests green locally with Swift 6.0.3):
    - Models: flat (name, address, contract area), room (kind, floor as polygon or rectangles, scan/manual, ceiling
      height, slopes, deductions, niches, "hochwertig" for outdoor), JSON storage (damaged file → empty).
    - Geometry: shoelace area, cleaning (duplicate/collinear points), outline from wall segments in any order and
      direction (scan fallback), picking the floor plane from 3D corners, aligning the longest wall horizontally,
      point-in-polygon.
    - WoFlV rules: height ≥ 2 m 100 %, 1–2 m 50 %, < 1 m 0 % (whole room or slope strips along a wall); chimneys,
      pillars, wall linings deducted only if > 0,1 m² and > 1,50 m high; stairs with more than 3 steps deducted;
      window/wall niches count only if they reach the floor and are deeper than 13 cm, door niches never; balcony,
      loggia, roof garden, terrace 25 % (50 % if high quality); unheatable conservatory/pool 50 %, heatable 100 %;
      Keller, Waschküche, Heizungsraum, Garage, Dachboden 0 %. Each room rounded to 2 decimals, total = sum.
    - Measurement range: ±2 % per scanned room, ±1 % per hand-measured room. Verdict: within measurement error /
      smaller or larger within 10 % / near the 10 % line (range crosses it) / more than 10 % smaller (even at the top
      of the range) / more than 10 % larger. Wording is information with BGH references, plus "Keine Rechtsberatung".
    - Report model (sections, rows, sketches, assumptions), file name without umlauts.
  - App: Wohnungen list; first-launch card asks "Wie groß ist deine Wohnung wirklich?" with the contract field right
    there ("Nachmessen" creates the flat and opens it) and a drawn attic plan, "Erst ein Beispiel ansehen" is
    memory-only with a "Beispiel beenden" bar. Flat page: big total with range, contract and deviation, a ruler
    (measured range vs contract and its −10 % line), verdict, rooms with mini sketches and counted share, "Bericht als
    PDF". Room page: plan sketch with wall lengths and shaded slope strips, line-by-line calculation. Room editor
    (Form): kind grouped by WoFlV category, rectangles (L-shape), height, slopes, deductions, niches, live result.
  - Scanner: RoomPlan `RoomCaptureView` (full screen, "Fertig"/"Abbrechen"), floor from `CapturedRoom.floors`
    polygon corners, else from the walls; ceiling height = median wall height; then the room editor opens to pick the
    kind and add slopes. Only where `RoomCaptureSession.isSupported`; elsewhere an honest note and manual entry.
  - PDF: A4 via `UIGraphicsPDFRenderer` (summary, verdict, room table, one block per room with sketch, assumptions,
    disclaimer, page footer), previewed with PDFKit, shared with `ShareLink`.
  - Look: plan paper, graphite ink, one blueprint blue, terracotta only for a real problem; serif figures; dark mode;
    iPad column capped at 680 pt. App icon: line-drawn attic plan.
  - CI: Linux core tests, simulator build, screenshots (empty, flat, room, report, plus flat in dark mode; iPhone 16
    and iPad Pro 13), and an unsigned device build so the RoomPlan code (which only runs on LiDAR
    devices) is compiled for real hardware too. Not yet run: first push will tell.
  - Sample flat "Dachgeschoss Lindenstraße" (Leipzig): Wohnzimmer (scan, L-shape, chimney deducted, 0,09 m² pillar
    not, floor-level window niche), Schlafzimmer (Dachschräge), Küche, Bad, Flur (two rectangles), Balkon. Contract
    78 m², measured 68,39 m² (67,18–69,60), −12,3 %: "Mehr als 10 % weniger als im Vertrag". The brief said ~71 m²,
    but 71 vs 78 is only −9 %, so the sample is smaller to show the >10 % case honestly.

## Next (builder can do)
- Check the first CI run's screenshots and fix layout issues (MeasureBar labels can collide on narrow ranges).
- Edit a scanned outline: move a corner, or switch to rectangles (the latter exists).
- Several floors / maisonette: group rooms by floor in the report.
- Export the room list as CSV for the Mieterverein.
- A short "Wie messe ich eine Dachschräge?" explainer with a drawing.
- Optional: II. Berechnungsverordnung (contracts before 2004) as a second method.

## Open decisions for Max
- **Release**: App Store under your account? Needs a privacy policy URL (the app collects nothing, so a short page
  saying so is enough) and the App Privacy form "Data Not Collected".
- **Price**: €9.99 per PDF report (in-app purchase, the measuring stays free), or a one-time unlock? Per report fits
  the use (once per move or dispute); one-time is simpler and friendlier. Builder suggests: free measuring, €9.99 one
  time for PDF export, no subscription. Nothing is built yet; no paywall code.
- **Name**: working title "Wohnflächen-Check" (home screen "Wohnfläche"). Check trademarks before release.
- **Testing on a LiDAR device**: scanning can only be tested on an iPhone 12 Pro or newer Pro, or iPad Pro 2020+.
  A used iPhone 12 Pro / 13 Pro costs about €350–450. Without one, the scanner path is compiled in CI but never run.
- **Legal wording**: the verdict texts cite BGH rulings and say "Keine Rechtsberatung". Worth a look by someone from
  a Mieterverein before release (Rechtsdienstleistungsgesetz).
