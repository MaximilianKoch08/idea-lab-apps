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
      height, slopes, deductions, niches, "hochwertig" for outdoor), JSON storage (damaged file → empty; changed in run 2).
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
    polygon corners, else from the walls; ceiling height = median wall height (run 2: highest wall); then the room editor opens to pick the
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

- 14 Dec 2026 (run 2, CI green: run 49259131188, compiled first try): fixes from an independent review. Not compiled locally (no Swift toolchain here).
  - "Stattdessen von Hand messen" no longer inflates non-rectangular scans: `PolygonMath.rectangle(from:)` converts
    directly only when the outline is a rectangle within 2 cm; otherwise a dialog states the change
    ("Als Rechteck 6,00 × 4,50 m = 27,00 m² statt 26,01 m² (+0,99 m²) …") and converts only on confirmation.
  - Scan ceiling height = highest wall (was the median, which halved attic rooms with knee walls). Below 2 m the
    room editor shows "Vom Scan: 1,85 m. Bitte nachmessen – …" under the height field.
  - No more silent data loss: tolerant `init(from:)` for Room, Flat, AppData, Deduction (missing fields get
    defaults); `AppData.decode` throws. A file that exists but cannot be read is moved aside to
    `wohnflaeche-damaged-<yyyyMMdd-HHmmss>.json` (same folder) and an alert says so; if it cannot be moved, the app
    stops saving instead of overwriting it. Save errors show an alert (`Store.loadProblem` / `saveProblem`).
  - Money: `Flat.coldRent` (Kaltmiete, edited with the contract area). When the flat is more than 10 % smaller
    even at the top of the range: "mindestens X € im Monat" (rent × (contract − top of range) / contract),
    "bis zu Y € für die letzten drei Jahre" (× 36), the figure with the measured total as a secondary line, and
    "Ob und wie viel du zurückfordern kannst, hängt von Vertrag und Verjährung ab – keine Rechtsberatung." Shown in
    a box under the verdict title on the flat page (so it is in the flat screenshot) and in the PDF summary
    (neutral wording there, plus "Kaltmiete laut Vertrag"). Sample flat: 590 € → 63,54 €/Monat, 2.287 € in 3 Jahren.
  - PDF checkable by a landlord: per room "Gemessen: LiDAR-Scan mit RoomPlan / von Hand", an "Aufmaß" grid with
    every wall (letters a, b, c … also written on the sketch next to the lengths; rectangles as "a: Länge",
    "b: Breite"), ceiling height and slope depths. Header: "Aufmaß vom …" and "Gemessen von: ______". Range line
    shortened ("Spanne: 67,18 bis 69,60 m² (±1,21 m²)" with non-breaking spaces) and the left column widened.
    Page breaks inside a room no longer pull the cursor back to the previous page's sketch.
  - Sketch labels on side walls sit outside the line by half their measured width + 4 pt. Room page: sketch
    centred and capped at 520 pt (iPad); editor sketch centred too.
  - Core tests added: rectangle detection, bounding box, wall letters, tolerant/old-JSON decoding, damaged files
    throw, overpayment numbers, wording, Aufmaß rows.

- 14 Dec 2026 (run 3): **II. BV mode** for contracts signed before 2004. Core tests green locally (67, Swift 6.0.3 on
  Linux, installed in the builder's workspace). **The app itself was NOT built:** GitHub refuses to start every job
  since 14 Dec 12:34 ("recent account payments have failed or your spending limit needs to be increased"); see open
  decisions. The last green app build is run 49259131188 (before this change).
  - `AreaMethod` (`woflv`, `zweiteBV`) on `Flat.method`, stored; old or unknown values load as WoFlV.
  - II. BV rules (§§ 42–44): heights as WoFlV; every Wintergarten/Schwimmbad half (heated or not); balcony, loggia,
    Dachgarten, terrace half ("bis zur Hälfte"; "hochwertig" toggle hidden); chimneys/pillars/Vormauerungen deducted
    only if floor to ceiling (height empty, or within 5 cm of the room height; unknown height → 2 m) and > 0,1 m²;
    niches and stairs as before. Citations checked: § 43 Abs. 2 Fertigmaße, Abs. 3 Rohbau −3 % (not used), Abs. 4
    deductions, Abs. 5 niches/Erker/Wandschränke; § 44 Abs. 3 (Einfamilienhaus −10 %) not applied; open terraces
    flagged as disputed.
  - `FlatResult.method` and `otherMethodTotal`; flat page header "Wohnfläche nach II. BV" and a tappable line
    "Nach II. BV: 69,65 m² (+1,26 m²) – oft bei Mietverträgen bis 2003. Ändern ›" that opens the flat sheet.
  - Flat sheet: picker "Berechnung nach" (WoFlV – Vertrag ab 2004 / II. BV – Vertrag bis 2003) with an explaining
    footer; menu item renamed "Name, Adresse, Vertrag, Berechnung". Room editor and room page use the flat's method
    (footers per method).
  - PDF: title, total label, rules section and disclaimer per method; first paragraph of the rules compares with
    the other method.
  - Sample flat under II. BV: 69,65 m² vs 78 m² → "Knapp an der 10-%-Grenze" (WoFlV: 68,39 → more than 10 %).
    That is why the mode matters: the method can flip the verdict.
  - New screenshot scene `flatbv` (in the workflow).
  - Critic (fresh, code-only since CI is blocked): rules basically sound; fixed citations, terrace wording, the
    deduction footer, discoverability. Left for later: see Next.

- 16 Dec 2026 (run 4, Idea HQ): repo is public, Actions free again. Run 49687602391 (workflow_dispatch): core
  tests, simulator build, screenshots (all 6 scenes, iPhone 16 + iPad Pro 13) and unsigned device build all
  **green on the first try**: the II. BV code compiles on a Mac, no fixes needed. 7 screenshots are on the Idea HQ card
  (`shots`). Checked by eye: flat, flatbv (69,65 m², "Knapp an der 10-%-Grenze"), room, report and dark mode render right.
  - TestFlight job: secrets are set; `ARCHIVE SUCCEEDED`, then `exportArchive Error Downloading App Information`.
    Most likely cause: no app record in App Store Connect for `de.maxkoch.wohnflaeche` (Max has to create it). If it
    still fails after that, check the API key's role (needs App Manager or Admin) and dump the
    `.xcdistributionlogs` in `testflight.sh` on failure.

- 22 Dec 2026: Max says the App Store Connect record exists. Runs 50929844650, 50931251680, 50933467867: build green,
  upload still `Error Downloading App Information`. `testflight.sh` now prints Apple's error descriptions on failure;
  only one came back: no `embedded.mobileprovision` in the (unsigned) archive. TestFlight has never succeeded for
  any app in this repo (Fächer-Assistent fails the same way), so suspect the setup, not this app: API key role
  (needs Admin for cloud-managed distribution signing), bundle ID / app record, or the unsigned-archive approach.
  Asked Max on the card (`asc-key-admin`). If the key is Admin and it still fails: try signing the archive with
  `-allowProvisioningUpdates` + the API key (cloud signing at archive time) instead of an unsigned archive.

## Next (builder can do)
- After Max creates the App Store Connect record: re-run the workflow (`gh workflow run wohnflaechen-check.yml`)
  and check the TestFlight job.
- II. BV: chimney under a sloped ceiling is compared with the highest wall; a "geht bis zur Decke" toggle on the
  deduction would be exact. Ask "Mietvertrag vor 2004 unterschrieben?" on the first-launch card.
- II. BV wording: the BGH generally takes the rules in force when the contract was signed unless agreed otherwise;
  verify the citation before writing it into the footer.
- MeasureBar labels can collide on narrow ranges.
- Edit a scanned outline: move a corner (switching to rectangles exists and now asks before enlarging).
- Short walls (under ~34 pt in the sketch) have a letter in the Aufmaß but no label on the sketch; consider a
  small leader line or listing them as "nicht beschriftet".
- The damaged-file copy lives in Application Support, which users cannot open; consider `UIFileSharingEnabled`
  or an "Exportieren" button so "im App-Ordner" is reachable.
- Several floors / maisonette: group rooms by floor in the report.
- Export the room list as CSV for the Mieterverein.
- A short "Wie messe ich eine Dachschräge?" explainer with a drawing.
- Optional: II. Berechnungsverordnung (contracts before 2004) as a second method.

## Open decisions for Max
- **App Store Connect record** (needed for TestFlight): Apps → + → New App, platform iOS, bundle ID
  `de.maxkoch.wohnflaeche`, name e.g. "Wohnflächen-Check", SKU `wohnflaeche`. Then tell the builder to re-run.
- ~~GitHub Actions blocked~~: solved 15 Dec, repo made public. LiDAR iPhone: Max said no (15 Dec).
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
