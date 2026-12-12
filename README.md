# Idea Lab apps

Native iOS apps (SwiftUI) from Max Koch's Idea Lab. Each app lives in its own folder with a `STATUS.md`
(what's done, what's next, open decisions) and its own GitHub Actions workflow that builds it on a macOS runner,
runs the tests and saves simulator screenshots.

| App | Folder | Status |
|---|---|---|
| Fächer-Assistent (#115): deadlines, Moodle/WebUntis import, one assistant per subject | [`faecher-assistent/`](faecher-assistent/) | MVP built; see its STATUS.md |

Building without a Mac: every app has a `project.yml` for [XcodeGen](https://github.com/yonaskolb/XcodeGen) and a
Swift core package whose tests run on Linux too.
