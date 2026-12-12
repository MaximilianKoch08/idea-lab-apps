# Fächer-Assistent: status

Memory between builder runs. Read this first, update it last.

Pitch (#115): organiser for students 16+: every deadline, one assistant per subject that knows that subject's notes,
and a "Was ist neu" feed. Plan: the app pays for the AI; free with a daily limit, or €2.99 a month.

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
- Grades tracker per subject (Oberstufe points 0–15, average per Halbjahr): the critic's top "would feel it" gap,
  fully offline, no decision needed.
- Assigning an unmatched event: offer "für künftige Importe merken" (add the event's course name as an alias).
- Sample data reads a bit staged (perfect badges); make it messier.
- Test on a real device: OCR quality on handwriting and slides, document camera, background refresh actually
  firing (iOS decides when; check with Xcode's "Simulate Background Fetch"), widget taps.
- Notes: keep a thumbnail of the source page so a citation can show the slide; split very long PDFs.
- Real AI tutor that answers from the notes and cites them (blocked on the key/budget decision below).
- Verify the Moodle / WebUntis menu wording in the import help (written from memory).

## Open decisions for Max
- **Signing the widget**: the widget reads its data through the App Group `group.de.maxkoch.faecher`. When you sign
  with your Apple developer account, Xcode's automatic signing registers the App Group and the widget's bundle id
  (`de.maxkoch.faecher.widget`) by itself. CI builds unsigned, where the group container does not exist, so there
  the widget would only say "Öffne die App einmal". Not yet tried on a real device.
- **AI key and budget**: which model (plan says Haiku 5.5, about €0.05 per busy student month), and who pays.
  Until then the stand-in answers only from notes. Needs a small backend to keep the key off the phone (costs money).
- **Price per school year** (critic's idea): about €9.99 per school year instead of €2.99/month, with only the AI
  answers behind the paywall (deadlines, import, widget free). Fits how students think (one payment per year).
- Run 3 critic: launch free first (widget, iCal sync, reminders, OCR notes), show no price until a real model
  answers.
- Final name (working title "Fächer-Assistent", home screen "Fächer") and price (€2.99/month, free 15 questions/day?).
- Führerstand: you said "remove it completely". Deleting the repo is yours to do; this branch lives in the same repo,
  so move or keep it before deleting.
