# Idea Lab

Max Koch's app ideas, one folder per idea. Each folder has a `README.md` describing the idea. Once building starts, it
also holds the code and a `STATUS.md` (what's done, what's next, decisions waiting for Max), and the app gets its own
GitHub Actions workflow that builds it on a macOS runner, runs the tests and saves simulator screenshots.

The live queue, scores and Max's Build/Park/Kill stamps are on the Idea Lab board; this repo mirrors it.

## Apps being built

| # | App | Folder | Status |
|---|---|---|---|
| #115 | Fächer-Assistent: deadlines, Moodle/WebUntis import, notes from photos/PDFs, an assistant per subject (iOS) | [`faecher-assistent/`](faecher-assistent/) | MVP done. Grades tracker (Oberstufe points, Halbjahr averages) added 14 Dec (core tests green; app build waits for GitHub Actions billing). **Waiting on Max:** Actions billing, AI key and budget, name/price, test on his iPhone |
| #108 | Vereinsprotokoll: record a club meeting, minutes in the standard German form with quorum and votes, all on the device (iOS) | [`vereinsprotokoll-offline/`](vereinsprotokoll-offline/) | MVP written 15 Dec (core tests green; the app has not been compiled yet, waits for GitHub Actions billing). **Waiting on Max:** name/price, Apple Intelligence iPhone test, TestFlight app record, legal wording check |
| #110 | Wohnflächen-Check: scan a flat with LiDAR, living area under the WoFlV, gap to the rental contract, PDF report (iOS) | [`wohnflaechen-check/`](wohnflaechen-check/) | II. BV mode for pre-2004 contracts added 14 Dec (core tests green; app build waits for GitHub Actions billing). Next: edit scanned corners |
| – | Prüfer-Duplex: an AI examiner for the oral law Staatsexamen and the medical M3 that cuts in (iOS) | [`pruefer-duplex/`](pruefer-duplex/) | First version 28 Dec (core tests, Mac build and screenshots green). **Not tried on an iPhone.** Cases not checked by a lawyer or doctor |

## Ideas in the queue (stamped Build, not started)

| # | Idea | Type | Score | Folder |
|---|---|---|---|---|
| #112 | Backtest-Glückstest | Web tool | 4.4 | [`backtest-gluckstest/`](backtest-gluckstest/) |
| #113 | Native-ohne-Mac-Kit | Template + guide | 4.0 | [`native-ohne-mac-kit/`](native-ohne-mac-kit/) |
| #109 | Spielleiter-App | iOS app | 3.8 | [`spielleiter-app/`](spielleiter-app/) |
| #114 | Reparatur-Atlas | Website | 3.6 | [`reparatur-atlas/`](reparatur-atlas/) |

## Stopped

- Führerstand (iPhone as a train cab desk for Train Sim World): stopped by Max on 11 Dec 2026. Its code stays in its own
  repo and is not worked on.

## Building without a Mac

Every app has a `project.yml` for [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a Swift core package whose
tests run on Linux too. GitHub's macOS runners build the app and take the screenshots.
