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

## Critic verdict (run 1, before fixes)
"Looks calm and carefully made, and the notes-only assistant is honest, but the iPhone deadlines list has a broken
layout and the sample week puts school on Saturdays and Boxing Day." Both fixed, plus the four smaller points.
Still open from the critic: no home-screen widget, no automatic background refresh of the iCal link, iPad overview
is a centred column with lots of empty space, first-launch card is a stock "3 steps + 2 buttons" pattern.

## Next (builder can do)
- Fix whatever the critic and CI found.
- Home-screen widget (next 3 deadlines).
- iPad: two-column overview (feed left, week right) instead of one centred column.
- Import: refresh the saved link automatically on app start (at most every 6 h); pick a subject for unmatched events.
- Notes: import text from a PDF (PDFKit) and photos (Vision OCR) so lecture slides can be searched.
- Verify the Moodle / WebUntis menu wording in the import help (written from memory).

## Open decisions for Max
- **AI key and budget**: which model (plan says Haiku 5.5, about €0.05 per busy student month), and who pays.
  Until then the stand-in answers only from notes. Needs a small backend to keep the key off the phone (costs money).
- Final name (working title "Fächer-Assistent", home screen "Fächer") and price (€2.99/month, free 15 questions/day?).
- Attach `idea-lab-apps` to the scheduled task (or say the app may stay on this branch).
- Führerstand: you said "remove it completely". Deleting the repo is yours to do; this branch lives in the same repo,
  so move or keep it before deleting.
