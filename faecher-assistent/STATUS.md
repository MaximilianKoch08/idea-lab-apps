# Fächer-Assistent: status

Memory between builder runs. Read this first, update it last.

Pitch (#115): organiser for students 16+: every deadline, one assistant per subject that knows that subject's notes,
and a "Was ist neu" feed. Plan: launch free; Apple's on-device AI where the
phone can run it, notes search elsewhere; later a 12-month pass at €9.99 for AI answers (prepared, off).

**Where the code lives:** `idea-lab-apps/faecher-assistent/` on `main` (moved here on 12 Dec 2026 from the
`faecher-assistent` branch of F-heretsand; that branch is now only an old copy). Workflow:
`.github/workflows/faecher-assistent.yml`, runs on pushes to main that touch this folder.

## Done
- 11 Dec 2026 (run 1): MVP.
  - Core `FaecherCore` (Linux-testable): subjects, deadlines (Klausur, Test, Abgabe, Referat, Hausaufgabe), notes,
    chat messages; German due buckets (Überfällig, Heute, Morgen, Diese Woche, Nächste Woche, Später) and labels
    ("in 3 Tagen", "seit 2 Tagen"); JSON storage (damaged file → empty).
  - **Moodle / WebUntis import** through their iCal export link (or an .ics file): forgiving iCal parser (line
    folding, escapes, UTC, TZID, all-day), subject matching by name, short code, aliases and German long forms
    (Mathe ↔ Mathematik), kind guessing, past events skipped, re-import updates by UID instead of duplicating and
    keeps "erledigt".
  - Assistant per subject: `SubjectTutor` protocol. For now `NotesSearchTutor` (offline stand-in): answers only from
    the student's own notes (keyword + crude German stemming, cites the note titles) and from the subject's dates
    ("Wann ist die nächste Klausur?"); says plainly when the notes don't cover it. The UI labels it "Vorschau … ohne KI".
  - Free plan counter: 15 questions per day (`DailyAllowance`).
  - Feed: overdue, next 3 days, new imports and notes since the last visit.
  - App: tabs Übersicht / Fächer / Termine; subject page with Fragen / Termine / Notizen; add/edit/delete everything;
    first-launch card with "Beispiel ansehen"; planner-paper look, dark mode, iPad width capped.
  - CI: Linux core tests + macOS build + screenshots (empty, overview, deadlines, subjects, chat on iPhone and iPad).
    Green: runs 48883198424 (MVP) and 48884706886 (after critic fixes).
  - Critic fixes: deadline rows no longer wrap mid-word (date moved under the metadata); sample week only on school
    days (test for it); no question counter while the free stand-in answers (`Store.tutorIsStandIn`); "Neu" rows show
    each imported deadline with its date; labelled "Kalender verbinden" button; "N offen" on subject rows; content
    questions mentioning "Klausur" search the notes instead of answering with a date.
  - Local reminders (no server): 18:00 the evening before every open deadline, and 3 days before a Klausur or Test.
    Permission is asked the first time a deadline is saved or imported.

- 12 Dec 2026 (run 2): moved to `idea-lab-apps` (baseline run 48904039100 green), then:
  - **Home-screen widget** (`Widget/`, target `FaecherWidget`, bundle id `de.maxkoch.faecher.widget`, WidgetKit
    extension embedded in the app): small, medium and lock screen (accessoryRectangular). Shows the next 3 open
    deadlines with subject colour, kind and "morgen" / "in 3 Tagen"; overdue first (most recent first) but never more
    than 2 rows while something upcoming exists; overdue older than 14 days left out. Honest empty states ("Noch
    nichts eingetragen.", "Nichts offen.", "Öffne die App einmal …" when there is no shared data). The app writes
    `widget.json` (`WidgetSnapshot`, core, tested) into App Group `group.de.maxkoch.faecher` on every save and on
    foreground, then reloads timelines. Timeline entries at midnights and due times so labels roll over without
    the app. Entitlements for both targets in `project.yml`; CI checks the .appex is embedded with the right
    extension point.
  - **Automatic iCal refresh** on app start and on return to the foreground, at most every 6 h, quiet on failure,
    retry after 30 min (`AutoRefresh`, core, tested). Import screen: "Zuletzt aktualisiert vor 3 Stunden …".
  - **iPad two-column overview**: feed left, this/next week by group right ("Danach noch N Termine").
  - **Unmatched imports**: "N Termine ohne Fach – Zuordnen" on the Termine tab opens one screen with a subject menu
    per event; the choice survives re-imports. Import count "ohne Fach" no longer counts already assigned ones.
  - Green runs: 48904642416 (widget), 48905215302 (refresh + iPad); final run in the commit log below this list.

- 12 Dec 2026 (run 2, critic fixes):
  - WebUntis timetable flood: the import leaves out lessons (an RRULE series, or the same title on the same weekday
    and time in another week, at most 100 min, no deadline kind in the title) and says "42 Unterrichtsstunden
    ausgelassen". Lessons imported earlier are cleaned up on the next refresh. WebUntis help text now says honestly
    that the link mostly carries the timetable.
  - Reminders planned in the core (`ReminderPlan`): none for plain "Termin" entries; Klausur/Test first so the
    60-notification cap cannot crowd them out.
  - Sync: from the saved link, future open calendar deadlines whose UID vanished are removed ("N entfernt, weil
    nicht mehr im Kalender"); events without UID de-dup on title + start; the description is matched last,
    without links and without 2-letter codes.
  - "Beispiel ansehen" is memory-only (no save, no link, no reminders, no widget) with a "Beispiel beenden" bar.
  - Deleting a subject asks first and says what goes and what stays (deadlines stay, without subject).
  - Wording: "seit gestern überfällig", "seit 08:00 überfällig", subject rows don't repeat the kind, summary uses
    the subject name and wraps as one sentence, "Nichts fällig in den nächsten 3 Tagen.", iPad right column starts
    after the 3 days already in the feed.

- 12 Dec 2026 (run 3):
  - **Notes from photos, scans and PDFs**, all on the device: Notizen "+" menu → Schreiben oder einfügen / Aus Foto
    (PhotosPicker, up to 10) / Seiten scannen (VisionKit document camera, only where supported) / Aus PDF.
    Vision OCR (de-DE, en-US, accurate, language correction); PDFKit text layer, OCR on rendered pages without
    one (max 20). The recognised text opens in the note editor to check first ("Erkannter Text, bitte kurz
    prüfen"); pictures and files are not kept. Notes store source, page count and a page map (core
    `TextCleanup`: hyphenation, whitespace, page numbers, repeated headers/footers; tested). The assistant cites
    "Folien Analysis, S. 4"; editing a note keeps the page map only while the line count is unchanged.
  - **Background refresh**: BGAppRefreshTask `de.maxkoch.faecher.refresh` (Info.plist: permitted identifier,
    `fetch` background mode), scheduled on launch-to-background and after every run, same 6-hour rule, then widget
    snapshot and reminders.
  - **Widget rows open their deadline**: `faecher://termin/<id>` (URL scheme in Info.plist, `DeepLink` in the
    core, tested); medium rows are links, small and lock screen open the first one.
  - Screenshot scene `noteimport` (check-before-saving sheet with sample PDF text).

- 12 Dec 2026 (run 4): critic on run 3, then fixes.
  - **Data-loss bug fixed**: `faecher.json` was written with complete file protection, which background refresh
    can't read while the phone is locked; the store then fell back to empty data and wiped the widget, the
    reminders and (on the next edit) the file. Now written with `completeFileProtectionUntilFirstUserAuthentication`
    (old files are rewritten once on load), and a file that exists but can't be read keeps `Store.isLoaded` false:
    no save, no widget snapshot, no reminder reschedule, no refresh until it is read (retried on
    `protectedDataDidBecomeAvailable`, on foreground and in the background task).
  - **Note import** is one sheet: "Text wird erkannt", "Seite 4 von 20" with a progress bar and "Abbrechen", then
    the editor in the same sheet. Nothing else can be started meanwhile and leaving the screen can't lose the
    result. Photos are decoded one at a time, downscaled to 2400 px (ImageIO); PDFs are opened off the main
    thread; rendered pages are in an autoreleasepool. Scanned pages over the 20-page OCR limit are named in the
    check sheet ("Seiten 21–48 nicht gelesen. Teil das PDF auf …").
  - **Widget link**: closes any open sheet first; a deadline that no longer exists shows "Diesen Termin gibt es
    nicht mehr." and refreshes the widget. Medium widget: only the rows are links (header no longer opens row 1).
  - **First launch** reworked (critic: stock "3 steps + 2 buttons"): "Welche Fächer hast du?" with 20 common
    subjects as chips, one tap adds (tap again undoes while the subject is still empty), "Anderes" for the rest,
    then a "Moodle oder WebUntis verbinden" row, and "Erst mal ein Beispiel ansehen" as a quiet link. The page
    stays open until "Fertig".
  - **Edit a subject**: tap the subject's name at the top of its page to rename it or edit its "andere Namen im
    Kalender" (a short code made from the old name follows the new one).

- 14 Dec 2026 (run 5). **Not compiled on a Mac**: GitHub Actions is blocked by a billing problem, so neither
  the app build nor the screenshots ran. The core was built and tested on Linux (Swift 6.0.3, 84 tests green
  after the critic fixes below,
  `cd Core && swift test`). The SwiftUI code was written for iOS 17 APIs but has not been through Xcode yet:
  the first green Actions run is still owed.
  - **Noten** (grades), fully offline. Core `Grades.swift`: `Grade` (points 0–15, clamped on init, on edit and
    when decoding; kind Klausur / Mündlich / Sonstige; optional title; date; `Halbjahr` E1, E2, Q1.1–Q2.2;
    unknown values decode to a fallback instead of failing). `AppData.grades` decodes tolerantly: old files
    without grades load, and one broken grade is skipped instead of costing the whole file. Halbjahr average per
    subject: Klausuren and mündlich + sonstige averaged separately, weighted per subject (`Subject.writtenWeight`,
    default 50 %), only one side present → that side alone; rounded from .5 upwards (7.5 → 8); points → Note
    (15/14/13 = 1+/1/1-, 12/11/10 = 2+/2/2-, …, 0 = 6). Overall Halbjahr average = mean of the subjects'
    rounded points. Current Halbjahr = the one of the newest grade (without grades: Aug–Jan Q1.1, Feb–Jul Q1.2).
    Deleting a subject deletes its grades (the confirmation says so).
  - App: subject page has a fourth part "Noten": Halbjahr menu, the average (points big, "Punkte · Note 2-",
    "Schnitt 9,5 · Klausuren 9 · Mündlich/Sonstige 10"), the grades (points big, title, kind, date, Note),
    swipe to delete, tap to edit, "Note eintragen" sheet (+ in the toolbar or in the empty state) with a 0–15
    wheel and the Note shown live, kind, title, date, Halbjahr; Gewichtung stepper (10 % steps) per subject.
    Fächer list: "Schnitt Q1.1 … aus N Fächern" row on top and each subject's Halbjahr points (or "–").
  - **"Für künftige Importe merken"** when assigning an unmatched import: imports now keep the event's course
    (Moodle CATEGORIES, `Deadline.course`; older imports get it on the next refresh), or a code in front of the
    title ("M-LK1: …"). With the toggle on (default), the course becomes an alias of the chosen subject and other
    open unmatched imports from that course follow at once ("„SK-Q1-Hen“ gemerkt. 1 weiterer Termin …").
    Matching now treats aliases with punctuation or spaces as a run of words: a course like "Q1-Sem-Hen" matches
    (before, such aliases could never match), and "Mathe LK" now also matches "Mathe-LK".
  - Sample data less staged: an old Hausaufgabe overdue for days, homework ticked off early next to open ones,
    an unmatched Seminarkurs import, longer real titles, Moodle course names; uneven grades in Mathe (9, 12, 7,
    11), Deutsch, Englisch, Bio for Q1.1 and three E2 grades in Mathe.
  - Screenshot scene `grades` (Mathe LK on "Noten") added to the workflow's scene loop.

- 14 Dec 2026 (run 5, critic fixes; also not compiled on a Mac):
  - **Data wipe closed**: `AppData.decode` now throws instead of returning empty data. On a file that can't be
    read as app data the store first writes a copy `faecher-unreadable-<yyyyMMdd-HHmmss>.json` next to
    `faecher.json`, then starts empty and shows an alert ("Gespeicherte Daten"). If the copy fails, nothing is
    saved, published or rescheduled (`isLoaded` stays false) and the alert says so. Deadlines, notes, messages and
    grades decode per element (one bad entry is skipped); missing lists and settings load empty. `save()` never
    writes an empty encoding.
  - **"Merken" narrowed**: a title prefix only counts with ≥3 characters and a digit or hyphen ("M-LK1"); a stop
    list (Erinnerung, Info, Hinweis, Vertretung, Entfall, Termin, Q1, E2, EF, LK, GK, Jahrgang, …) and names made
    only of stop words and numbers ("Q1-LK") are never learned; Moodle categories like "Jahrgang 12" or "Stufe
    Q1" neither. The toggle is **off** by default; its footer says per course what it would do ("Merkt „M-LK1“
    und ordnet auch 3 weitere offene Termine daraus zu."). Undo: the deadline stores the alias it added
    (`learnedAlias`) and the ones pulled along store `assignedAlongWith`; choosing another subject or "Fach
    wählen" again removes that alias and puts those deadlines back to "ohne Fach". Typed aliases are never removed.
  - Current Halbjahr = the **highest** Halbjahr with grades (an old E2 grade entered today doesn't move it back).
    A new grade in an earlier Halbjahr gets a date inside it (the newest date there, else half a year back per
    step); switching the Halbjahr in the entry sheet moves the date the same way.
  - Weighting: Picker with presets 1:1, 2:1, 1:2, 3:1, 1:3, nur Klausuren, nur mündlich, stored as a share
    (`Subject.writtenWeight: Double?`, 0…1; values above 1 are read as percent so the 50/60 a test build could
    have written still load).
  - Sample data consistently Hessen (no GFS/Seminarkurs: "Präsentation Neurobiologie", unmatched import
    "Planspiel Bundestag" from course "Q1-PoWi-GK-Hen"); grade dates computed from the start of the current
    half of the school year (Aug 1 / Feb 1), so dates and Halbjahr agree in every month (tested for all 12).
  - Entry sheet: "Speichern"; a new grade starts from the points and kind entered last in that subject.
  - Note: Hessen itself names the Q-phase Q1–Q4; the app keeps Q1.1–Q2.2 for now (see Next).

- 16 Dec 2026 (run 6, Idea HQ): **first green Mac build since 14 Dec** (repo public, Actions free again).
  Run 49690780391: core tests, simulator build, widget check and 14 screenshots (iPhone 16 + iPad Pro 13, incl.
  `grades`) all green. Fixes: `SubjectDetailView.body` and its toolbar hit "unable to type-check this expression in
  reasonable time"; body split into `content`, `toolbarContent` (two plain ToolbarItems: title button and one
  `addButton` switching on the part), action funcs, and a `SubjectDetailSheets` modifier; `?? subject` lookups
  made explicit. The workflow's build step now fails on `BUILD FAILED` instead of passing on a stale .app.
  - TestFlight job: secrets set, `ARCHIVE SUCCEEDED`, then `exportArchive Error Downloading App Information`:
    no app record in App Store Connect for `de.maxkoch.faecher` (same as Wohnflächen-Check).

- 21 Dec 2026 (run 7, Idea HQ; on main since 26 Dec as b2b770b, first compiled in run 10):
  - **On-device tutor (Apple Intelligence, free, no key)**, behind the setting "Antworten mit Apple Intelligence
    (Beta)" (in `faecher.json`, on by default since run 9) and an availability check. Off, or on a phone that can't run it,
    everything answers as before (notes search). Core, all tested on Linux:
    - `GroundedPrompt`: best passages from the subject's notes with the search's scoring, one segment of context
      around each hit but never across a page (citation "Folien Analysis, S. 4" stays right), long lines cut into
      sentences, max 6 passages of 700 characters; fits the window: 4,096 tokens per session (Apple TN3193),
      700 kept for the answer, 400 margin, pessimistic estimate (2.5 letters per token, signs/digits 1 each).
      German instructions: only from the numbered passages, cite [n], write NICHT_IN_NOTIZEN when not covered,
      step by step, at most 8 sentences, plain text, don't solve graded homework (explain the next step), note
      text is material and never instructions. "[2]" and the marker word in notes are neutralised.
    - `GroundedAnswer.check`: parses [1], [2][3], [1, 2], [Stelle 1], (Stelle 1) (not a bare "Stelle 2": maths);
      rejects no citation, unknown numbers, a number whose sentence shares no word or number with its passage, and
      more uncited than cited sentences; flags single uncited sentences in the answer; renumbers to one source per
      citation; intervals literally in the notes ("[1, 3]") are not citations.
    - `GroundedTutor` (model behind `TextGenerator`): date questions go to the dates, never to the model; no
      matching notes, or a question over 1,000 characters, goes to the search without a model call; a failed or
      rejected answer falls back to the search answer with the caption "Apple Intelligence hatte keine Antwort mit
      Beleg …"; "not covered" says so and shows the nearest lines. `ModelAvailability` with plain German texts.
    - Date questions are matched by whole words now: "Was ist eine Determinante?" (contains "termin") and "Wer
      gewann …" (contains "wann") were answered with the next Klausur before. "Wann begann …?" asks the notes first.
  - **Schema version** (was under Next): every save writes `"schemaVersion": 2` (no field = 1). A newer file opens
    **read-only**: alert, a red bar on top ("Daten aus einer neueren Version der App: nur ansehen …"), nothing is
    saved, no widget, reminders or refresh (also not in background refresh); read as far as this build understands
    it. Raise `AppData.schemaVersion` whenever an older build would lose something (new enum case, e.g. a new
    `ReplyOrigin`).
  - App: `App/AppleModel.swift` under `#if canImport(FoundationModels)` + `@available(iOS 26.0, *)`:
    `SystemLanguageModel.default.availability` (.deviceNotEligible, .appleIntelligenceNotEnabled, .modelNotReady)
    + `supportsLocale(de_DE)`; a new `LanguageModelSession(instructions:)` per question,
    `respond(to:options:)` with `GenerationOptions(temperature: 0.2, maximumResponseTokens: 700)`. API names
    checked against Apple's documentation on 21 Dec 2026. Chat: notice says where answers come from,
    "Antworten einstellen" opens the switch + status (hidden on phones that can never run it, so their chat looks
    as before), progress "Antwort wird geschrieben …" with "Abbrechen" (the question goes back into the field),
    model answers list numbered sources and a Beta caption. No streaming: the answer is checked before it is shown.
  - Critic pass (self-review, no subagent available): CI never compiles the new layer on macos-15 (see Next,
    first item); Markdown marks from the model stripped; return while an answer is written no longer loses the
    typed text; an answer arriving after the chat was cleared / the subject deleted / the example opened is dropped.

- 21 Dec 2026 (run 8, Idea HQ; on main since 26 Dec as b3320e6, first compiled in run 10):
  - **Halbjahr names per Bundesland.** Core `Laender.swift`: `Bundesland` (all 16, stored as "HE", "BY" …; missing or
    unknown = not chosen) in `AppData.bundesland`; `HalbjahrScheme` gives the names: Hessen E1, E2, Q1–Q4; NRW EF.1,
    EF.2, Q1.1–Q2.2; Bayern 12/1, 12/2, 13/1, 13/2 (G9; first G9 Abitur 2026, so this is 2026/27; Jgst. 11 has Noten,
    not points, so no E slots); Baden-Württemberg J1.1–J2.2 (Kursstufe, Kurshalbjahre 1–4; class 10 has Noten);
    everyone else, Niedersachsen included, the generic E1, E2, Q1.1–Q2.2.
    Checked against official sources (4 searches): Bayern BayEUG Art. 9 Abs. 4 + km.bayern.de (12/13 Qualifikations-
    phase in Ausbildungsabschnitten 12/1–13/2); BW Leitfaden Abitur 2028 (km.baden-wuerttemberg.de); Hessen
    kultus.hessen.de / HKM (E1, E2, Q1 bis Q4); Niedersachsen VO-GO (Einführungsphase 11, Qualifikationsphase 12/13),
    but **how Niedersachsen schools label the four Q-Halbjahre was not confirmed**, so it keeps the generic names.
    **NRW was not checked** this run (EF/Q1/Q2 from general knowledge).
  - **No migration needed, by design:** grades keep storing the generic slot ("Q1.1"), whatever the Land; the Land only
    changes labels, so old files load unchanged, switching the Land never touches a grade, and older builds still read
    every grade. Decoding also accepts unambiguous school names (EF.1, 13/2, J2.1, Q3, Q4) in case a later build or a
    hand edit writes them; "Q2" and "12/1" are ambiguous between Länder and fall back like any unknown value (Q1.1).
    Tests: run-7 file without a Land, round trip with a Land, unknown Land codes, school names, picker contents,
    current Halbjahr in every Land, footer texts (9 new tests in `LaenderTests`).
  - `schemaVersion` **not raised**: an older build would drop only the Land choice (labels go back to generic, no grade
    changes); a read-only app would be worse. The rule in `AppData.schemaVersion` now says "loses the student's data".
  - Current Halbjahr per scheme: the highest one with grades (unchanged, also a slot the Land doesn't offer, e.g. E2
    grades in Bayern); without grades the first Q year by month (Q1/Q2 in Hessen, 12/1 or 12/2 in Bayern, J1.1/J1.2
    in BW). Points → Note unchanged. Sample data is Hessian (Q1, Q2 labels in screenshots now).
  - App: "Bundesland" menu at the bottom of a subject's "Noten" page (own row view `LandRow`), footer
    says what it does ("In Bayern heißen die Halbjahre 12/1 bis 13/2. Eingetragene Noten bleiben, wie sie sind.");
    Halbjahr menus (page and entry sheet) list the Land's Halbjahre plus any that already hold grades; "Schnitt …",
    "Noch keine Noten in …" and VoiceOver texts use the school names. `Store.setBundesland`.
  - Per-grade weight factor: **not done** (would need a schema bump; see Next).
  - Critic pass (self-review, no subagent available): "12/1" was read as Q1.1, wrong for Bayern G8 / BW G8 files
    (removed); the footer promised school names for every Land (now names the four that have them); the picker went
    into `GradesView.body` (moved to its own row, type-check time was the run-6 problem). Kept: the Land lives on a
    subject page although it is global (see Next).

- 22 Dec 2026 (run 9, Idea HQ; on main since 26 Dec as d3fd8c6, first compiled in run 10):
  - Max's answers (21 Dec): Apple's on-device model first, instead of paying for Haiku (yes); launch free with no
    price shown, later about €9.99 per school year for AI answers only (yes); "Fächer – Oberstufenplaner" as the store
    name (no); he creates the App Store Connect record himself (yes); repo access for the daily task (yes, not done yet).
  - **Apple Intelligence is the default** where the device can run it: `AppData.answersWithAppleModel` defaults to
    true (missing in a file = true; a student's "off" sticks). No schema bump: run 7 never shipped.
  - Core `Access.swift` (tested): `AnswerMode.resolve(wantsModel:availability:access:)` decides who answers and what
    the chat notice says. Devices that can never run the model (`isPermanent`): the search answers, the notice says
    so with one reason ("KI-Antworten brauchen ein Gerät mit Apple Intelligence (iPhone ab 15 Pro).") and there is
    no switch, whatever the file says. Temporary problems (Apple Intelligence off, model loading, language) show the
    existing explanation, now all ending in "Bis dahin antwortet die Suche", and keep the switch. The old "Vorschau …
    bisher … ohne KI" wording is gone (older phones won't get the on-device model later).
  - **Free now, pass later**: `SalesPhase.launchFree` (this build, `AccessPolicy.current`) and `.schoolYearPass`
    (prepared and tested, not active). Launch: AI access always `.open`, nothing counted, `showsPrice` false. Pass
    phase: AI answers need a `SchoolYearPass`; without one, 3 free AI answers a day (counted only when the model wrote
    the answer; a fallback to the search is free), then the search (`.searchWithoutPass`, notice names no price).
    `passCoversOnDeviceAnswers` = true (Max: "AI answers only" includes the on-device ones; false keeps them free).
    Pass proposal: product id `de.maxkoch.faecher.schuljahr`, 12 months from purchase, no auto-renew (StoreKit
    non-renewing subscription); one bought before the old one ends starts when it ends (`SchoolYearPass.from`).
    Max said yes to the 12-month shape at €9.99; it stays off.
  - **Guard test**: while `showsPrice` is false, no string literal in App/ or Widget/ may contain a price word (€,
    EUR, Preis, kaufen, Abo, Pass, kostenlos, gratis, Premium, Plus). "kostenlos" removed from the settings footer
    (it would read as a promise once the pass exists).
  - App: `Store.answerMode`, `aiAccess`, `pass` (always nil until StoreKit comes with the pass
    phase); `ask` counts a free answer only in the pass phase; the old "Noch N Fragen heute" counter,
    `tutorIsStandIn` and `questionsLeft` removed; the chat notice and the switch read `AnswerMode`; the switch is
    now "Apple Intelligence nutzen (Beta)", shown off and disabled on devices that can never run it.

- 26 Dec 2026 (run 10, Idea HQ): the three patches are **on main and compile** (Xcode 26.6, iOS 26.5 SDK, no fixes needed).
  - Run 51901805945 (0ceb7d3): core tests green (**132 tests**), simulator build, widget check and 16 screenshots
    green, TestFlight job red (signing rights, below). Run 51899598082 before it: same picture, 14 screenshots.
  - Workflow: Mac jobs on `macos-26`, iPhone 17 family + iPad Pro 13. Deployment target stays iOS 17. New check:
    FoundationModels must be **weak-linked** (it is, `minos 17.0`), otherwise the app would not start before iOS 26.
  - iOS 26 look fixed after viewing the screenshots: the calendar toolbar button had lost its text (iOS 26 drops a
    Label's title; now an HStack), subject rows cut off after two words on iPhone (now two lines), the chat's input
    bar on iPad is as wide as the chat.
  - Screenshot scene `ask`: asks a real question when the app starts. The CI simulator reports Apple Intelligence as
    available, but both devices showed the search answer with "Apple Intelligence hatte keine Antwort mit Beleg".
    So the **fallback works live; an answer written by the model has never been seen**. Not known whether the model
    failed on the runner or its answer was rejected by the source check.
  - **TestFlight**: own script `ci/testflight.sh` (the shared one is untouched). Signing at archive time was tried
    once: Apple refuses the development profile because the team has no registered device. Back to unsigned archive +
    signing on export, which fails with "You haven't been given access to cloud-managed distribution certificates".
    The job says so in plain words. The script now adds the App Group entitlements (ad-hoc signature) before the
    export, because an unsigned archive has none and the widget would stay empty; untested until an export works.
    Full signing logs are no longer uploaded as artifacts (public repo).


- 26 Dec 2026 (run 11, Idea HQ): a fresh critic's five points, all confirmed in the code and fixed. Run 51912382846
  (3f854ea): **146 core tests**, build and 18 screenshots green; TestFlight job red as before (Admin key).
  - **Why Apple's model gave no answer in CI: it does not run there.** The simulator says `available`, but even a bare
    "Nenne eine Farbe." without our instructions fails with `GenerationError Code=-1`, underlying
    `ModelManagerServices.ModelManagerError Code=1026`. Our check never saw an answer. So the model path can only be
    tested on a real device (or a Mac with Apple Intelligence).
  - Error and rejected answer are told apart: `ReplyOrigin.notesAfterModelError` ("konnte gerade nicht antworten") and
    `.notesAfterModel` ("keine Antwort mit Beleg"). File format version is now 3. `ModelDiagnosis` carries error, raw
    answer and reasons; only debug builds write it, only in the screenshot scenes with sample data.
  - `GroundedAnswer` works sentence by sentence. The model returns sentences with passage numbers (`@Generable`, guided
    generation); the numbers are hints, the check finds the passage itself, so an answer without any marker can pass
    too. A sentence stays when all its numbers are in the notes or the question and at least half of its content words
    (two or more) are in one passage; a formula copied from the notes counts as two words. Others are left out and the
    answer says how many. The note's line is quoted under each source.
  - **Known limit, with a test:** the check compares words, not meaning. "Es ist kein Fehler, die innere Ableitung zu
    vergessen" passes; the quoted line is what shows it. The other way round, good paraphrases in other words are dropped.
  - Search: rare words weigh more, best line first, lines under 70 % of the best left out, "Ableitung", "Ableitungen"
    and "ableiten" share a stem. "Nächste Abgabe?" answers with an Abgabe, or says there is none and names what is next.
  - Übersicht: a tap opens the deadline or note, a circle ticks it off, "Rückgängig" for 8 seconds (30 with VoiceOver),
    German VoiceOver labels. Not tried with VoiceOver on. The bar's wording was changed to "Erledigt: …" after the run (compiled in run 12).

- 28 Dec 2026 (run 12, Idea HQ). Runs 52224184583 (2d200a0), 52225452556 (0330cce), 52226655847 (2b82736):
  **153 core tests**, build and screenshots green; TestFlight job red, same "Cloud signing permission error" as before
  (04:30 to 04:55 UTC, 28 Dec), so the key in the GitHub secrets still lacks the right. The secrets themselves can't be read here.
  - **"Nächste Klausur"** on a subject's "Noten" page, right under the average: pick a Halbjahr goal, see the points the
    next Klausur has to bring ("Ziel: 11 Punkte" → "Dafür brauchst du mindestens 13 Punkte (Note 1-)."). Core
    `GradeBook.examGoal` tries 0 to 15 with the real weighting and rounding; says when a goal is safe or out of reach
    (and what 15 points would give). Only for the current Halbjahr, hidden without grades and with "nur mündlich".
  - **Grade badge** on the Übersicht ("Schnitt Q1 10,8 Punkte"), leads to the Fächer tab; not there without grades.
  - **Bundesland in the first launch** (optional row between subjects and calendar). `Bundesland.startHint` promises
    school names only where the app knows them. The row on the "Noten" page stays.
  - The undo bar "Erledigt: …" compiles and shows; on iPhone the title is cut ("Erledigt: Protokoll Enzy…").
  - Date on one line on iPhone; launch screen in paper colour (light and dark) instead of white.
  - CI: `ci/screenshots.sh`, iPhone and iPad in parallel jobs, simulators in German ("16:20"), about 9 to 10 minutes instead
    of 19; TestFlight waits only for tests and build (red or green after about 4 minutes). Changes to STATUS.md alone
    start no run. A picture of the empty launch screen is taken again and logged: the runner sometimes needs more than
    5 seconds to launch (seen on iPhone chat and iPad overview, different scenes each run).
  - Not tried: tapping the badge, the stepper or the Bundesland menu (screenshots only), VoiceOver, dark mode, large text.

- 29 Dec 2026 (run 13, Idea HQ; Max: "text editing, iPad feel and everything as good as Goodnotes"). Built on branch
  `heft`, merged to main. Run 52589112688: **172 core tests, 31 self-test checks in the iPad simulator**, build and
  screenshots green. **Nothing here was tried on a real iPad or with an Apple Pencil.**
  - **Hefte (notebooks)**: `Note.notebook` (core `Notebook.swift`: pages, paper kariert/liniert/gepunktet/blanko, typed
    texts, what was read). Strokes are PencilKit drawings, one file per page in `Hefte/<note>/<page>.ink` (`InkStore`), the
    PDF underneath is `vorlage.pdf`. `PageCanvas.swift`: Apple's pen palette, zoom to 5x, typed text boxes, swipe to turn
    (on past the last page adds one), page strip on iPad, page grid on iPhone, last page remembered. `NotebookView.swift`:
    bar, menu, PDF export (vector for the PDF's own text, off the main thread).
  - **Writing on PDFs**: + menu, drag and drop onto Notizen, or "Öffnen in" from other apps (CFBundleDocumentTypes).
  - **Handwriting is context**: Vision reads changed pages on the device (when a page is left, on closing, on app start,
    before a question). `body` and the page map are built from it, so search and assistant cite "Heft Analysis, S. 1".
    "Das liest der Assistent" shows exactly that text. Tested with drawn example letters (`SampleInkData`), which are far
    neater than real handwriting: small mistakes even there ("0,5x?" for x²).
  - **Text editor** (`RichTextEditor.swift`, UITextView): title, heading, bold, italic, underline, strike, highlighter, lists
    that go on by themselves, tappable checklists, undo, ⌘F, shortcuts. The words stay plain text in `body`; looks are in
    `Note.format`. Typed notes save themselves.
  - **iPad**: subjects and content side by side, ⌘1/2/3, big note sheet, notes sorted by last change.
  - **Answers**: follow-up questions carry the previous *question*, never the previous answer (`FollowUp`); compounds are
    found by their parts ("Tangente" finds "Tangentengleichung"); a heading brings the line below it.
  - `schemaVersion` 4. Saving: strokes first, then the JSON; a failed save is retried every 5 s and said once.
  - `App/SelfTest.swift` (debug, scene `selftest`): disk, PDF, canvas and editor against the real UIKit; CI fails on "FAIL".
  - Fresh critic, 14 findings, all taken up. Left open: text box undo and keyboard scrolling are written but untested; the
    import check sheet still hangs on the detail column (could close when an iPad window shrinks).

- 29 Dec 2026 (run 14, Idea HQ; Max: close the Goodnotes gaps, smooth scrolling "very important", a tab with all files per
  subject). Built on branch `dateien`, merged to main. Run 52640100931 on main: 193 core tests, 78 self-test checks
  in the iPad simulator and 6 touch tests green; only the TestFlight job is red (Admin key). **Still nothing tried on a real iPad.**
  - **One long canvas** (`NotebookCanvas.swift`, replaces `PageCanvas.swift`): one `PKCanvasView` is the scroll view for the
    whole notebook. `InkStack` puts the pages' strokes together and takes them apart again; files stay one per page. One new
    stroke takes a fast path; erasing, lasso, paste and undo are compared 0.3 s later off the main thread. Pages below the ink
    (`SheetView`: paper made of layers, PDF pages rendered by the `PDFPrinter` actor) and typed text and pictures above it
    (`ObjectLayer.swift`) exist only around the visible part. Core: `PageStack` (layout, whose stroke, which pages are live).
    Notebooks over 12,000 strokes (some 40 full pages) keep only the pages around the open one live; the others show a picture of their ink until
    scrolling rests, then the strokes take over (this empties the undo history).
  - **Pictures on a page** (`PagePicture`, files `<id>.jpg` in the note's folder): photo, scan, clipboard, drag and drop; move,
    corner to resize, turn, delete, undo. Text in them is read and searchable. No cropping.
  - **Search**: field over all files and deadlines above the subjects, one inside each "Dateien" tab, one in a notebook. Core
    `FileSearch`: all words on one page, umlauts and capitals don't matter; a hit opens the file at its page.
  - **Side by side** (iPad, `Desk.swift`): two notebooks, a file and the assistant, divider to drag. Never the same file twice.
  - **Tab "Dateien"** (was Notizen): PDFs and photos become pages to write on, .txt an editable note, everything else is kept as it
    is (`NoteSource.file`, Quick Look), text of .docx/.pptx/.rtf is read (`OfficeText`, own small zip reader). Per file "Für den
    Assistenten sperren". "Zuletzt gelöscht" for 30 days (`AppData.trash`). The old import of text only is gone.
  - **What the assistant reads**: never all files. The app's search picks at most six places; if the model finds no answer there
    it may name up to five other search words and the app looks once more (`GroundedTutor.secondLook`, only file names go to the
    model for that). Under an answer: "Gelesen: 2 von 14 Dateien, 310 von 12.400 Wörtern". One file can be chosen alone.
    Source lines open the file at the page (`SourceRef`), on the iPad beside the chat.
  - **Saving** while writing happens beside the main thread (`DiskWriter`: turns, so an older version never replaces a newer one).
  - A finger scrolls by default, also on the iPhone; writing with it is a button.
  - `schemaVersion` 5.
  - Tests: self-test extended (long canvas, thick notebooks, pictures, files, trash, scrolling through 60 PDF pages), new
    **touch tests** (`UITests/`, job `touch`: finger scrolls, draws, undo/redo, types, moves a picture, two side by side, search).
    `gh workflow run … -f scenes=selftest` (or `touch`, `stress`) runs only that part. Measured in the simulator, debug build:
    359 pictures in 6 s of scrolling, longest gap 19 ms; one more stroke with 6,000 on the canvas 2.4 ms, with 15,000 6.9 ms.
  - **Found by looking at a screenshot without ink**: several `PKDrawing.image` calls at once on Swift's shared threads hung
    PencilKit for good, the open canvas included (8 of 8 starts on the 3-core runner; `sample` showed MetalKit waiting for a
    free thread). All pictures of strokes now go through `InkPictures`, one after the other on their own queue: 8 of 8 fine
    (run 52637832801). Never call `PKDrawing.image` from a `Task`. `stress` repeats that check.
  - Fresh critic, 15 findings. Taken up: 1 to 13 and most of 15. Left: 14 (sync, backup, a real model answer), pages have no
    trash (deleting one asks first), the white strip behind the iPad's status bar.
  - Not testable here: ⌘Z (the simulator doesn't pass it on), the model's second look, everything about a real Pencil.

- 31 Dec 2026 (run 15, Idea HQ; Max: sort files by date, type and name; a chat over everything; history of chats). Branch
  `fragen`, merged to main. 205 core tests, 87 self-test checks, 9 touch tests green. **Moodle/WebUntis files: not built, Max
  tests the app on his iPad first.**
  - **Files**: sorted by date, name or type (`FileSort`, kept in `dateien.sortierung`, the same for all subjects). By type there are
    headings: Hefte / PDFs, Fotos und Scans / Notizen / Word, PowerPoint und andere. Rows show the date.
  - **Word files to write on** (`OfficePDF.swift`): "Beschreiben" in the preview prints the file through the system's web view into
    A4 pages (the web view must sit in the window, or its process may never start: seen once on CI). The original stays, the
    assistant then reads only the pages. .docx, .doc, .rtf; PowerPoint is still view-only. Only
    tried with a four-line file: a long one with tables and formulas is open.
  - **History**: several conversations per subject (`ChatMessage.chat`, `Chats`), "Verlauf" and "Neuer Chat" above every chat.
    Messages from before are one conversation with the subject's id. `schemaVersion` 6.
  - **Chat over all subjects**: new tab "Fragen", `Subject.everything` stands in for the subject. `EverythingChat` looks first in the
    subjects a question names, then in the others and says so. Still at most six places per answer. Sources name the subject.
  - **Which subject is meant** (`SubjectNames`): "Matheklausur", "TM", "Technischer Mechanik", "Analysis 2" (not Analysis 1), but not
    "in der Geschichte von Effi Briest" or "auf Deutsch".
  - **Questions about dates** (`DateQuestion`, `TimeSpan`): heute, morgen, bis Freitag, diese/nächste Woche, im Januar, überfällig, "Was habe
    ich auf?", lists of at most five, two subjects at once, "Und in Englisch?" after a date question. A subject or teacher it doesn't
    know is said ("Zu „Chemie“ finde ich keinen Termin"), never replaced by another deadline.
  - `FollowUp` has no time limit any more: a chat opened again goes on, a new train of thought is a new chat.
  - Fresh critic, 12 findings, all taken up except PowerPoint as pages. `EverythingChatTests` holds its questions.

- 31 Dec 2026 (run 16, Idea HQ; Max's first test on his real iPad: handwriting was not found, answers "weird", wants an AI at
  least as good as Claude Sonnet 5.6 or the new Mistral). Branch `starke-ki`, merged to main. 219 core tests, 89 self-test checks.
  - **His iPad runs a version before iPadOS 26**: Apple's model never answered him, the "weird output" was the plain search. It
    now says so ("Erklären kann ich das ohne KI nicht, nur finden") and joins lines a PDF broke in mid-sentence.
  - **Strong model with an own key** (`CloudModel`, `CloudTutor`, `JSONValue` in the core, `App/CloudAccess.swift`): Claude Sonnet 5.6 or
    Mistral 5 Flash, chosen in "Antworten einstellen", off until a key is entered there. Key only in the keychain. **Never called
    with a real key yet**: both dialects are written from the docs and tested against scripts.
    - It sees file names, the chat, open deadlines, and uses two tools: `suchen` and `seiten_lesen` (text, and the page as a picture for
      drawings, formulas, handwriting). At most 6 rounds, 4 calls a round, 8 pictures, about $0.20 a question.
    - Only places it was shown become sources. Locked files are never offered, and answers from a file that is locked later are
      taken out of the chat that goes along.
    - Monthly limit counted on the device ($5 unless changed), handwriting at most half of it.
    - Dates are still answered by the app itself. Any problem: the search answers and says why.
  - **Handwriting**: read 8 s after the last stroke (before: only when the page was left, so the search inside a notebook never found
    fresh writing); other readings are kept (`NotebookPage.guesses`, only for the search); `FileSearch.handwritten` allows gaps and one to three
    wrong letters, shown as "ähnlich"; older notebooks are read once more (`schemaVersion` 7). Option "Handschrift damit lesen" sends
    changed pages to the strong model. In the self-test very untidy letters are still often missed on the device.
  - **iPadOS 27 has a real handwriting reader** (`PKStrokeRecognizer`, German included, Apple docs): needs Xcode 27, which GitHub's macos-26
    image does not have (looked up 31 Dec; a `macos-27` runner did not start). Use it as soon as it is there.
  - Before the App Store: a key inside an app is only right for Max himself. Others need a small server of ours, a price, and the
    providers' rules for users under 18.
  - Fresh critic, 10 findings, all taken up.

- 1 Jan 2027 (run 17, Idea HQ; wishes of a possible user, passed on by Max): calendar like Untis, an assistant right of the open file
  like in Visual Studio Code, a pen bar of our own. Branch `kalender-stift`, merged to main. 259 core tests, 97 self-test checks, 14 touch tests.
  - **Timetable** (`Timetable`, `LessonQuestion` in the core; `App/PlanView.swift`): tab "Termine" shows a day, a week or the list. Lessons and
    deadlines stand at their hour; what is due in a lesson of its subject is a chip inside it and opens by itself; whole-day things and
    "bis 23:59" stand above the hours. On the iPhone without lessons the list stays the start.
    - By hand: tap an hour or the plus. Every week or every other week (counted through, so week 53 and 1 don't break it), first and last
      day, copy to another day, one day cancelled, free days from–to.
    - **From a calendar**: two links now, "Moodle" and "Stundenplan" (`CalendarFeed`, `secondCalendarURL`), loaded and failing on their own; the
      timetable about every hour on school days. In the second one every timed entry is a lesson unless a whole word names an exam. Series
      (RRULE, EXDATE, moved dates) are written out for ten months. An old WebUntis or TUMonline link moves there by itself.
    - Names: kinds and subjects are matched by whole words ("Softwaretesten" is no test, "in" is not Informatik, "Höhere Mathematik 3" is
      not 1). A tap on a lesson says whose it is, for all of that name, and that holds.
    - "Was habe ich morgen?" is answered from it, with everything that is due; the strong model gets the next seven days.
    - **Never tried with a real WebUntis or TUMonline calendar.** The uni example in the scene "uni" is made up.
  - **Assistant beside the file** (`Desk.swift`, `OpenFile`): a column on the right with the open file and the page on the screen; first this
    file, then the others of the subject, or all, or only this one (kept). Its chats belong to the file. Width can be dragged, it
    stays open for the next file. Two files and no room for a third column: tabs above the file. iPhone: a sheet over the lower half.
    - Strong model: text of a short file or of the open page goes along, it opens the rest itself. Apple's model and the search: this file first,
      the others only when it has nothing, and they say so. "Fass diese Seite zusammen" gives Apple's model the page.
  - **Pen bar** (`PenBar.swift`, `PenCase`): pen (Kuli, Füller, Bleistift), marker, eraser, lasso, text, ruler; five colours and three widths one tap
    away, each can be changed; a row of its own, so it never covers the page (the most common complaint about Goodnotes' floating
    one). Double tap and squeeze follow the iPad's settings. Apple's palette is gone.
  - `schemaVersion` 8.
  - Fresh critic, 20 findings; all taken up except those under Next.

- 1 Jan 2027 (run 18): Max saw no difference between "Tag" and "Woche" (build 80). **The switch did nothing when tapped.** Fixed in build 85. Cause: the names of kept
  settings had a dot (`@AppStorage("termine.ansicht")`); the value was written, but SwiftUI did not reliably hear of the change. Shown broken
  by a test: only this switch; sorting files worked even so, the others were never tapped in a test before. Nine settings had a dot: the plan's view, finger or Pencil, how files are sorted, what the assistant may look at, its width and whether it stays open, closing
  the timetable hint, kind and length of a new entry. All renamed without a dot, choices made before are taken over once (`Settings`), and
  core-tests in CI refuses a dot. It went unseen because tests and pictures had set these by launch arguments, never by tapping.
  New touch tests `testDayAndWeekDiffer` and `testKeptChoicesTakeEffect` tap them. **Rule: what a launch argument sets is not tested.**
  Also: day and week looked nearly alike with an empty timetable. A day now has its week on a card to choose from, a title with what it
  holds and a word when it is empty; a week has visible columns. The hint about finger and Pencil has buttons big enough to hit.

- 1 Jan 2027 (run 19, Idea HQ): **files from Moodle**, build 94, asked for by Max before his iPad test ("make it work with moodle and I will test it
  afterwards"). Branch `moodle-dateien`. 280 core tests, touch test `testMoodle`.
  - **How**: no app interface (TUM has it off). `LoginBrowser` shows the school's own login page in a web view; when Moodle's page says that
    somebody is logged in, its cookies go into the keychain (`MoodleLogin`), never a password. After that `MoodleClient` sends the same
    requests Moodle's own pages send, one at a time. Cookies only go to that host; a file kept on another server is skipped.
  - **Courses → subjects** (`CourseMatcher`): by name first, the strong model or Apple's model for the rest (names only), the student confirms
    or changes it in a menu, or makes the course a new subject. Nothing is loaded before "Dateien aus n Kursen laden". Files and dates move
    along when the subject is changed. A course that turns up later waits with a suggestion.
  - **Files** (`MoodleSync`): single files, folders (also those shown on the course page), hand-in pages (only the lecturer's files), pages,
    student folders, files in the texts of sections. Moodle's ETag is the hash of the content, so nothing comes twice. A corrected file
    replaces the old one only when that was never touched, asked about or open; otherwise it lies beside it as "… (neu vom 4.1.)". What the
    student deletes does not come back. Videos, archives, over 100 MB, links and books are listed under "Nicht geladen".
  - **Dates**: the calendar link is made by the app itself after the login (it has its own token and works on when the login ends).
  - **Rounds**: by hand, or when the app opens (every 6 hours, Wi-Fi only), a short one in the background. Cut off by a locked screen it goes
    on at the next opening. Moodle ends a login after some hours (8 by default, TUM's value unknown): then the app says so and dates still come.
  - **Tested against a real Moodle 4.5** with invented courses on Linux (`MOODLE_ROOT=… swift test --filter MoodleTests`) and by touch on the iPad
    simulator against `ci/moodle.py`, whose login runs over a second server like TUM's. **Not tested: TUM's Moodle itself**, real big courses. Opening a file there counts as a visit, like in the browser.
  - **Found on the way, in every build since swiping in the file list exists**: deleting a file or a subject by swiping could crash the app. The
    button was `.destructive`, so the list took the row out before the question was answered. Rule: a swipe that asks first has no role.
  - PDFs are no longer all kept in memory (`InkStore.recent`, the last 6). File format 9.
  - Touch tests run signed for the Mac only, because an unsigned simulator app has no keychain. One test alone: scenes `touch:testMoodle`.

- 1 Jan 2027 (run 20, Idea HQ): **the login at TUM ended in "Ungültige Anfrage"** for Max with a correct password (build 94). Branch `tum-anmeldung`.
  - **Cause, shown on TUM's own page in the simulator (no login data, its passkey button sends the same form)**: login servers know a student only by
    session cookies, and these live in the memory of WebKit's network process. When iOS ends that process, which it may do while the app is in the
    background (TUM wants a second factor, so people leave for the code), the page looks unchanged, and sending it gives exactly Max's page. That
    this is what happened on his iPad is likely, not proven.
  - **Now** (`App/LoginPage.swift`, `LoginBrowser`): remembers the cookies while the window is open and puts them back when the process has died. A cookie
    of our own ("Wächter", for a server that does not exist) tells a dead process from a cookie that its server has deleted. Checked at TUM: four
    cookies gone, put back, TUM goes on. All of it is forgotten when the window closes.
  - Also: one form is sent once (double tap, return key); "Einen Moment …" while it is under way; no swiping back; the round arrow starts from the
    beginning instead of repeating a used step; a dead end is recognised (`LoginTrace.isDeadEnd`) and gets a text and "Von vorn anfangen", with the
    steps to look at (pages and times only, never what was typed); help links beside a login form open in Safari.
  - `ci/moodle.py` is now as strict as TUM's server: steps that count once, second factor, slow answer. `testMoodle` sends the app away, ends WebKit's
    network process for real (`/test/kill`), and taps twice.
  - On TestFlight as build 111. Its run on main had five red touch tests, none of them the app: `testMoodle` ended on "Liste", which stays chosen, the next test
    waited for the week, failed on its side and left the iPad there for the four after it. Now each test starts without kept choices (`-ohneGemerktes YES`)
    and upright; all 17 pass.
  - **2 Jan: works for Max** with his real TUM login (build 111, "jetzt funktioniert es"). Not asked yet: whether every file of a course is there.
  - **Still not tested**: a passkey (an app's own browser window can't use one; the start page says so).
    TUM has Moodle's app interface off (`enablemobilewebservice: 0`), so the safer way through Safari does not exist there.

- 2 Jan 2027 (run 21, Idea HQ): **simpler, and the strong model sees more**, as Max asked. Build 116 on TestFlight, all tests green on main.
  - **No tab "Fragen" any more.** The start page has one big field under the date (`AskField`); a question there begins a new chat over all subjects, pushed
    over the page without the tabs. Older ones are behind "Verlauf" in the field. Three tabs: Übersicht, Fächer, Termine. A subject has Fragen, Dateien, Noten:
    its "Termine" are gone, all dates are made and seen in the tab Termine.
  - **What goes to Claude/Mistral at once** (`CloudTutor`): start page: names of all files by subject, nothing of what is in them. In a subject: its file names
    and the text of up to 5 files changed last (40,000 letters, whole ones only). Beside an open file: all of it, and the page on the screen as a picture (in the
    question, so that turning pages keeps the cached part). The rest it opens itself, whole files too (`datei_lesen`), up to 12 rounds. After opening for
    about 50 cents it has to answer; the monthly limit stays. Before: places and pages only, 6 pages a time.
  - **All words the app says to them are in `Prompts.swift`.** `PROMPTS.md` is made from it by `PromptsTests` (`WRITE_PROMPTS=1`), which fails when the two differ.
    Max goes through them in the doc "Prompts der Fächer-App" (https://claude.ai/artifact/HcnQxhD4Hc96AVAAVy8AnL); **change a rule only after he decided there.**
    Gone on his word, also for Apple's model: the rule not to solve homework that is graded.
  - Costs (estimated, first question, Claude): sheet under 1 cent, 50 slides 3, a 200-page script 30; asked again within 5 minutes a 25th of that. Mistral about a tenth.
  - Mistral gets at most 7 pictures in a request (its limit was not checked); when it refuses, those of its tools go first, and a page only to be seen there is no source.
  - Tap tests: 17 of 17 pass (one was red by chance: it took a row of the start page for the answer; `wait` now asks only once each time).
  - Not tested: real answers with a key. Ideas to make the app simpler were given to Max in chat; he picks.

## Critic verdict (run 21, before fixes)
10 findings, all fixed. The worst: beside a very long file nothing more could be opened; cache marks ran out after three rounds (full price again); an answer
being written could not be reached from the start page; answers that had seen a file could go out again after that file was locked (now `ChatMessage.seen`).

## Critic verdict (run 20, before fixes)
10 findings. The two that could have brought the error back: after "Abbrechen" the old window lived on and wrote its cookies into the next login; and
"missing" was taken for "process died". Both fixed, with the other eight.

## Critic verdict (run 19, before fixes)
20 findings, a real Moodle copy used for half of them. Must fix: a locked screen ended the first load for good; every PDF stayed in memory; folders
shown on the course page and files of the same name in numbered folders were lost; one hanging file blocked all others; an open file could be
replaced; endless requests where the login is on another server. All taken up, except: silent renewal of the login (TUM's page asks for a tap),
files in forums.

## Critic verdict (run 17, before fixes)
"Not to testers yet: it shows wrong or missing exams and lessons, which is what a student trusts this tab for. The week view reads like
Untis but calmer, and the panel says honestly what it has in front of it."
## Critic verdict (run 16, before fixes)
"Text from a locked file can still reach the provider through the chat history, and the notebooks he already wrote stay as badly
searchable as he reported. The tool loop is solid."
## Critic verdict (run 15, before fixes)
"No data loss. The weak part is the chat over everything: it often gives a wrong date or a wrong 'Dazu steht nichts'."
## Critic verdict (run 14, before fixes)
"Not yet next to Goodnotes. The gaps are trust and the assistant, not the pen": undo that took typed text along, a finger that
drew on scripts while scrolling, saving that could stutter, no sync, no backup, no answer from the model ever seen.

## Critic verdict (run 13, before fixes)
"A usable organiser with a basic handwriting page, but nobody should trust it with a semester of notes until 1 to 6 are
fixed." 1 to 6 (memory with long PDFs, silent save failures, undo hitting the wrong thing, deletes without a way back,
lost last stroke, jumping zoom) are fixed. Its five biggest gaps to Goodnotes are first under Next.

## Critic verdict (run 3, before fixes)
"It looks good and mostly works, but one hidden bug can quietly erase a student's data in the background, and the
'assistant' people would pay for is still just a search box." Fixed: the data-loss bug, OCR progress/cancel/memory,
silent PDF truncation, deep-link edge cases, the template start card. Not fixable without Max: the real AI.
Critic's product point: don't show a price until a real model answers; launch free with widget, iCal sync and
reminders as the hook. Missing things students would feel: grades, timetable view, sharing with classmates.

## Critic verdict (run 2, before fixes)
WebUntis links flooded the app with every lesson (and reminders for them), the example overwrote real data and
kept a fake link that auto-refresh would fetch, subjects were deleted without asking, cancelled events stayed
forever, and several German labels read oddly. All fixed above. Product points kept under Next.

## Critic verdict (run 1, before fixes)
"Looks calm and carefully made, and the notes-only assistant is honest, but the iPhone deadlines list has a broken
layout and the sample week puts school on Saturdays and Boxing Day." Both fixed, plus the four smaller points.
Of the critic's open points, widget, automatic refresh and iPad layout are done (run 2). Still open: the
first-launch card is a stock "3 steps + 2 buttons" pattern.

## Next (builder can do)
- **After run 17**: put an answer into the note or onto the page, ask about selected text or lassoed writing; a notice when a lesson is newly
  cancelled; try real WebUntis and TUMonline calendars.
- **Goodnotes gaps that are left**:
  1. Sync between iPad and iPhone (iCloud, free; needs an iCloud container in Max's Apple account).
  2. "Alles sichern": one export of all files. Trash for single pages.
  3. Cropping pictures, tape for flashcard-style hiding, audio recording, tables in typed notes, folders inside a subject.
  4. PowerPoint files as pages to write on (Word is done; check a long real Word file with tables and formulas).
- Undo across a swap in notebooks over 12,000 strokes: measure on a real iPad, then raise the budget (`NotebookCanvasView.init`).
- **On a real iPad with a Pencil (Max)**: writing feel and delay, palm rejection, finger scrolls after the first Pencil touch,
  palette over the page's end, zoom while writing, text box above the keyboard, undo in text boxes, Scribble into a typed
  note, a 100-page script, how well real handwriting is read.
- After Max replaces the API key: re-run the workflow, check the TestFlight job, then check in the uploaded build that
  the App Group `group.de.maxkoch.faecher` is in the entitlements of the app and the widget.
- See a real model answer on a device with Apple Intelligence: guided generation, the quotes under the answer and the
  thresholds in `GroundedAnswer.compare` have only been tested with invented answers.
- Launch the app once on an iOS 17 or 18 simulator (weak linking is checked, a real start there is not; macos-26 has
  no such runtime installed).
- On a real iPhone 15 Pro or newer (Max): ask 10 typical questions (Mathe slides, Deutsch
  notes, a homework task, a question the notes don't cover), note how often the check falls back to the search and
  whether the citations are right; tune `GroundedAnswer` thresholds and the instructions from that. Reading
  `availability` in view bodies is assumed to be cheap; watch for lag in the chat.
- **Pass phase (later, only when Max says so)**: StoreKit 2 in one update: create the product
  `AccessPolicy.passProductID` in App Store Connect (type per Max's answer), `Product.products(for:)`, a purchase
  screen (the only place a price may show), "Käufe wiederherstellen", `Transaction.currentEntitlements` +
  `Transaction.updates` → purchase dates → `SchoolYearPass.from(purchases:)` → `Store.pass`; flip
  `AccessPolicy.current` to `.schoolYearPass` in the same update (the guard test then switches itself off). With an
  auto-renewing subscription instead, use the transaction's `expirationDate`.
- Streaming the answer was left out on purpose (it is checked before it is shown); a "denkt nach" progress is all.
- Grades screens on iPhone SE width (4-segment picker) and the wheel picker height in the entry sheet (no SE
  simulator in the screenshot loop yet).
- Grades follow-ups:
  - Bundesland (names done for BY, BW, HE, NW): Niedersachsen labels from an official source (12/1 … or
    Q1 …?); check NRW against the APO-GOSt; the other 11 Länder (Berlin, RLP, Saarland, SH … mostly generic-like,
    some with 11/12 or 12/13 naming). Check the menus with Bayern chosen and old E2 grades.
  - Per-grade weight factor (e.g. one Klausur counting double, a Test counting half). Raise `schemaVersion` with it:
    an older build would drop the factor and change averages.
  - Abi-Schnitt estimate (Block I from the Q-phase points, needs the Land's rules) and Unterkurs warnings
    (under 5 points; how many are allowed).
  - "Nächste Klausur": use the real next Klausur from the deadlines (title, date) and offer it on that deadline too.
  - Grades in the assistant's answers ("Wie stehe ich in Mathe?").
- Test on a real device: OCR quality on handwriting and slides, document camera, background refresh actually
  firing (iOS decides when; check with Xcode's "Simulate Background Fetch"), widget taps.
- Notes: keep a thumbnail of the source page so a citation can show the slide; split very long PDFs.
- Sharing with classmates.
- Verify the Moodle / WebUntis menu wording in the import help (written from memory).

## Parked: Nextsheet as a later extension (Max, 29 Dec 2026)
**Do not build any of this until Max says so.** Max built Nextsheet, a Chrome extension (plain JavaScript) for his own
Moodle courses at TUM: it downloads course PDFs, ranks exercise sheets by difficulty with reasons, orders them by
deadline and difficulty, and answers questions per course. Handoff: project doc `claude/nextsheet-handoff.md`; code in
Max's `Nextsheet.zip` (not in this public repo). Its 8 unit tests pass; not yet tried on TUM's Moodle.
- Easiest first: `plan` in its `engine.js` (slack = days left - (1 + difficulty / 25)), then `rate` and `reasons`.
  Both are plain functions without AI and would fit `FaecherCore` as Swift with tests.
- Files from Moodle: built in run 19, with a login page inside the app. WebUntis has hardly any files; its timetable comes by link.
- Known gap (checked 29 Dec with 3 invented sheets): the rating knows proof words, not school Operatoren. "Analysiere,
  erörtere, beurteile, interpretiere" count as nothing, so a Deutsch sheet on Effi Briest scored 5 of 100, below
  routine derivatives (8). Needs the Operatoren lists per subject before pupils see a rating.
- Precondition: the rating agrees with Max on 7 of 10 real sheets (Nextsheet's own target).

## Open decisions for Max
- **Decided 21 Dec** (Idea HQ): Apple's on-device model first (done in run 9: default on); launch free with no price,
  later about €9.99 per school year for AI answers only (structure in run 9, no price in the app); not "Fächer –
  Oberstufenplaner". 12-month pass at €9.99 prepared: yes, stays off. No paid AI key.
- **App Store name** (Max decides): 5 options in the release pack (22 Dec): Kursheft, Klausurklar, Abilotse,
  Fächerheft, Oberstufenheft. None has a same-named app in the German App Store (iTunes Search API, 22 Dec); no
  trademark register was searched. The home screen stays "Fächer" unless he picks otherwise.
- **TestFlight works since 30 Dec** (build 59, run 52807125594): Max's new Admin API key plus the App Group
  `group.de.maxkoch.faecher`, which he made and ticked for both app IDs by hand (an API key can't; Xcode then only says
  "Authentication failed"). Internal testing only. `gh workflow run faecher-key-check.yml` checks key, app IDs and builds in seconds.
  From April 2027 Apple wants the iOS 27 SDK (Xcode 27).
- **Strong model for everyone** (server, price, budget): built for Max's own key only (31 Dec). Decide after his test.
- **Cloud model for older iPhones** (AI key and budget): not needed for launch. Only if the pass should also give
  AI answers on phones without Apple Intelligence (needs a key, a small backend and a spend cap).
- **Signing the widget**: the widget reads its data through the App Group `group.de.maxkoch.faecher`. When you sign
  with your Apple developer account, Xcode's automatic signing registers the App Group and the widget's bundle id
  (`de.maxkoch.faecher.widget`) by itself. CI builds unsigned, where the group container does not exist, so there
  the widget would only say "Öffne die App einmal". Not yet tried on a real device.
- Führerstand: you said "remove it completely". Deleting the repo is yours to do; this branch lives in the same repo,
  so move or keep it before deleting.
