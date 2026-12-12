# Wohnflächen-Check

Scan your flat with the iPhone's LiDAR (or measure by hand) and get the living area under the German
Wohnflächenverordnung (WoFlV), the gap to the area in your rental contract, and a PDF report to hand on.

## Why

Rent, rent increases and Betriebskosten depend on the flat's area, and many contracts overstate it, especially in attic
flats: under a sloped roof, floor below 2 m clear height counts only half, below 1 m not at all; balconies count a
quarter. The BGH says the real area counts for rent increases (VIII ZR 266/14) and Betriebskosten (VIII ZR 220/17), and a
gap of more than 10 % is a defect that lets tenants reduce the rent (VIII ZR 295/03). Today you need a surveyor
(€150–400) or a folding rule and a spreadsheet. No app does the WoFlV maths on the device.

## How it works

- **Wohnungen**: one entry per flat with the area from the contract.
- **Raum scannen** (iPhone/iPad with LiDAR): Apple's RoomPlan scans the room; the app takes the floor outline and
  ceiling height. Sloped ceilings are added by hand (wall length, depth under 2 m, depth under 1 m), because the
  scanner does not see them reliably.
- **Von Hand**: one or more rectangles (L-shaped rooms), optional sloped part. Same maths.
- Chimneys, pillars and stairs, niches, balconies (25 %, or 50 % if high quality), unheated conservatories (50 %) and
  Keller/Garage (0 %) follow WoFlV §§ 2–4; every rule is written out in the report.
- Result: total Wohnfläche, a range from the measurement error (±2 % scan, ±1 % by hand), the gap to the contract and
  a plain-language verdict ("Mehr als 10 % weniger als im Vertrag", "Stimmt im Rahmen der Messgenauigkeit", ...).
  Information, not legal advice.
- **Bericht als PDF**: A4 report with every room, its sketch, the line-by-line calculation and the assumptions; shared
  through the share sheet.
- Everything stays on the device. No account, no server, no network.

## Code

- `Core/`: Swift package `WohnflaecheCore` (Foundation only, tests run on Linux): models, polygon maths, WoFlV rules,
  verdict, report model, JSON storage.
- `App/`: SwiftUI app (iOS 17, iPhone and iPad), RoomPlan scanner behind `#if canImport(RoomPlan)` and
  `RoomCaptureSession.isSupported`.
- `project.yml`: XcodeGen. CI: `.github/workflows/wohnflaechen-check.yml` (Linux tests, simulator build, screenshots,
  unsigned device build).

## Status

MVP built, not yet tried on a LiDAR device. See [STATUS.md](STATUS.md).
