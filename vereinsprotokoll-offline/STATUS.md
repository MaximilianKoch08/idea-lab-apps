# Vereinsprotokoll: status

Memory between builder runs. Read this first, update it last.

Pitch: record a German club meeting on the iPhone and get proper minutes (Protokoll) in the standard form, with
quorum, votes and signature lines. Nothing leaves the phone: on-device speech recognition, on-device summaries
(Apple Intelligence where available, otherwise an extractive summary), no server, no account. Data protection
authorities warned about cloud AI minutes in 2026; Sally does it in the cloud, no on-device rival found.

**Where the code lives:** `idea-lab-apps/vereinsprotokoll-offline/` on `main`. Workflow:
`.github/workflows/vereinsprotokoll-offline.yml`, runs on pushes to main that touch this folder. Bundle id
`de.maxkoch.vereinsprotokoll`, Xcode project and scheme `Vereinsprotokoll`, home screen name "Vereinsprotokoll",
iOS 17, iPhone and iPad.

## Done
- 15 Dec 2026 (run 1): MVP. Core tests green locally (98, Swift 6.0.3 on Linux). **The app has not been compiled
  yet** (no Mac here; GitHub Actions was blocked by billing on 14 Dec, see wohnflaechen-check/STATUS.md). First push
  will tell.
  - Core `VereinsprotokollCore` (Foundation only):
    - Models: Meeting (Verein, Art, Datum, Ort, Beginn/Ende as clock times, Versammlungs-/Sitzungsleitung,
      Protokollführung, stimmberechtigte Mitglieder, anwesend, Gäste, Einladung with date and form-/fristgerecht,
      Tagesordnung, Satzung rules copied at creation, recording with TOP markers, transcript). AgendaItem (number,
      title, notes + where they came from, transcript excerpt, confirmed resolutions, unconfirmed drafts).
      Resolution (Antrag, kind einfach/Satzungsänderung/Wahl/Entlastung, Kandidat, Annahme der Wahl, votes
      gezählt/einstimmig/offen, announced result, the words heard). Tolerant JSON decoding; one broken meeting does
      not take the others with it.
    - Quorum: none / fixed count / percent (rounded up) / more than half; German sentence ("Die Versammlung ist mit
      23 von 41 stimmberechtigten Mitgliedern beschlussfähig.", "Der Vorstand ist mit 4 von 5 …").
    - Votes: majority of votes cast, abstentions not counted, tie fails; Satzungsänderung ≥ 3/4 of votes cast;
      configurable to 2/3 and to "of those present". Flags more votes than present, negative numbers, an announced
      result that contradicts the count. Lines like "Abstimmung: 18 Ja, 2 Nein, 1 Enthaltung – angenommen",
      "einstimmig bei 2 Enthaltungen angenommen", "Wahl: … – gewählt".
    - Transcript → TOPs by marker (midpoint of each segment; speech before the first marker goes to TOP 1; going
      back to an earlier TOP works). Words → sentence segments; chunk plan (≤ 55 s, cut at TOP changes) for
      on-device recognition.
    - Vote extractor: einstimmig (also "bei zwei Enthaltungen"), "mit 12 Ja-Stimmen, 3 Nein-Stimmen und einer
      Enthaltung", "17 dafür, 2 dagegen", "ohne Gegenstimmen", "Wer ist dagegen? Drei.", number words 0–99,
      angenommen/abgelehnt/gewählt/entlastet, the motion from the strongest sentence before ("beantragt", "stellt den
      Antrag"), kind (Satzung/Entlastung/Wahl), candidate name ("Frau Sabine Wendt") and "nimmt die Wahl an".
      Results are drafts with notes ("Gegenstimmen wurden nicht genannt"); only confirmed ones are printed. A new
      transcription does not propose votes already confirmed.
    - Extractive summary: filler removal (äh, ähm, also, genau, sozusagen …), scoring by repeated content words,
      figures and club vocabulary, questions and procedure down-weighted, near-duplicates skipped, original order.
      Also the instructions and prompt for Apple's model (transcripts over 6,000 characters are pre-shortened).
    - Minutes renderer (blocks + plain text) and Prüfhinweise (fehlt / prüfen) with a suggested end time from the
      recording. Agenda templates per meeting kind.
    - JSON store: a damaged file is moved to `vereinsprotokoll-beschaedigt-<datum>.json` in Documents (reachable in
      the Files app) and the app starts empty; if it cannot be moved, saving is blocked.
  - App (SwiftUI, iOS 17): list (Anstehend / Protokolle, empty state with one sentence and a button), new meeting
    sheet (kind, date, start, usual agenda), meeting page (details, agenda, recording, transcript, TOPs, protocol),
    details form, agenda editor, recording screen (AVAudioRecorder AAC 22 kHz mono into Documents/Aufnahmen,
    excluded from backups; big "Nächster TOP", pause/resume, undo last TOP change, level bar, interruption notice,
    markers saved immediately), transcription (SFSpeechRecognizer de-DE, `requiresOnDeviceRecognition`, chunks via
    AVAudioFile, punctuation; plain message and manual notes if not supported), TOP review (editable text, drafts
    with the words heard and "Prüfen und übernehmen"/"Verwerfen", resolution editor with live evaluation, listen to
    the TOP), protocol preview as a sheet with Prüfhinweise and "21:05 Uhr eintragen", PDF (A4, UIGraphicsPDFRenderer,
    serif) via ShareLink, copy as text. Settings: club defaults, quorum for MV and board, majorities, what this device
    can do. Apple Intelligence summaries behind `#if canImport(FoundationModels)` and `#available(iOS 26.0, *)`.
  - Look: list/form look of iOS, one deep green, serif for the protocol text, left-aligned, dark mode, iPad column.
    App icon: a protocol sheet with a resolution bar and two signature lines on green.
  - Screenshot scenes (`-screenshotScene`): empty, list, recording, review, protocol, settings (+ protocol in dark
    mode). Sample: Kleingartenverein Am Mühlbach e.V., Jahreshauptversammlung 13.03.2026, 41 members, 23 present,
    Entlastung 18/1/4, Kassenwartin Sabine Wendt 20/1/2, Wasserumlage 18 → 24 € 14/7/2.

- 15 Dec 2026 (run 1, second part): fixes from an independent review. Core tests green (121). App still not
  compiled.
  - Recording survives the app being killed: linear PCM 16 kHz/16 bit mono in `.caf` (readable after an abrupt
    stop, ~115 MB per hour) instead of AAC `.m4a`. At launch, unfinished recordings are recovered up to the last
    readable moment ("Aufnahme wiederhergestellt", alert + note on the meeting page + Prüfhinweis); TOP markers past
    the end are dropped; a missing file removes the recording.
  - Re-recording writes a new file (time in the name); the old one is deleted only after the new `stop()`.
  - Screen stays on while recording and transcribing (`isIdleTimerDisabled`); locking still works for recording.
  - Transcription: "no speech" pieces count as empty, real failures are kept as `untranscribedChunks`; the meeting
    page says "Abschrift mit Lücken: X von Y Abschnitten nicht erkannt" with "Nur die fehlenden Abschnitte erneut
    versuchen" (merges into the existing transcript); Prüfhinweis lists where.
  - Phone call: on `.ended` + `.shouldResume` the recording resumes by itself, the gap (position, length) is stored,
    the current TOP is marked again, the meeting page and the Prüfhinweise show the gap.
  - Votes: "einstimmig abgelehnt" is its own mode ("Alle dagegen" in the editor); "einstimmig … abgelehnt" is only
    printed when nobody voted yes; the extractor no longer turns "einstimmig abgelehnt" into angenommen.
  - Extractor: outcome words only count in vote talk (counts, einstimmig, "Wer ist dafür?") or with the motion as
    subject ("Der Antrag ist angenommen"). "Die Gemeinde hat unseren Förderantrag abgelehnt", "Wie letztes Jahr
    beschlossen" and "Der Vorstand wurde 2024 gewählt" are no longer proposals.
  - Legal wording: board quorum defaults to "Nicht festgelegt" (Prüfhinweis "Bitte Satzungsregel eintragen"); no
    "beschlussfähig" sentence when the invitation is marked not proper (the protocol says it must be checked);
    "können unwirksam sein" instead of "in der Regel unwirksam"; no invented "Ohne Aussprache." for empty TOPs;
    minutes in past tense (also the model prompt: Präteritum); new kinds Zweckänderung (consent of all members,
    absent ones in writing, § 33 Abs. 1 S. 2 BGB, configurable) and Auflösung (3/4 of votes cast, § 41 BGB);
    Entlastung: § 34 BGB note in the editor and a Prüfhinweis when everyone present voted.
  - DSGVO: "Aufnahme löschen …" on the meeting page (suggested once the protocol is complete); transcript and
    protocol stay. Consent hint before recording: "Wenn jemand widerspricht, nehmen Sie nicht auf."

## Next (builder can do)
- FIRST: check the first CI run (app never compiled) and look at the screenshots.
- APIs to double-check once it compiles: `LanguageModelSession(instructions:)` with a `String` and
  `respond(to:)` (Summarizer.swift), `AVAudioApplication.requestRecordPermission` (Recorder.swift),
  `SFTranscriptionSegment.substringRange` mapping with punctuation (Transcriber.swift), that
  AVAudioFile really reads a `.caf` whose recorder was killed (test by force-quitting during a recording), and the
  "no speech" error code 1110 in `kAFAssistantErrorDomain`.
- Test a real recording (an hour, several speakers) for chunking speed and recognition quality; tune the chunk length.
- Elections with several candidates (votes per candidate, Stichwahl, Blockwahl); today one candidate per Wahl.
- Attendance changing during the evening: present count per vote (people arrive late and leave early); today all
  votes use the meeting's "anwesend".
- Anwesenheitsliste: names of members present, as an attachment to the protocol.
- Storage: PCM is ~115 MB per hour; after transcription, offer to compress to AAC (or delete) to save space.
- "Genehmigung des Protokolls der letzten Versammlung" as a ready-made resolution.
- Satzungsänderung: field for the old and new wording side by side.
- Export of all protocols of a year as one PDF for the Vereinsregister / Kassenprüfung.

## Open decisions for Max
- **GitHub Actions billing** (blocks every app): no job starts since 14 Dec ("recent account payments have failed or your
  spending limit needs to be increased"). Fix it under GitHub → Settings → Billing, or make idea-lab-apps public
  (Actions are free then). Until then this app has never been compiled and has no screenshots.
- **Name and price**: working title "Vereinsprotokoll". Builder suggests free for the first protocol, then a
  one-time unlock around €19.99 (one club, one person, a few meetings a year; a subscription would feel wrong for a
  Schriftführer). Nothing built for payment yet. Check the name for trademarks.
- **Apple Intelligence test**: the summary path (FoundationModels) only runs on an iPhone 15 Pro or newer with
  iOS 26 and Apple Intelligence switched on (German supported). Older iPhones get the extractive summary, which is
  honest but choppy. Someone has to try a real meeting on such an iPhone; CI compiles that path only when the runner
  has Xcode 26 (the workflow picks the newest Xcode).
- **On-device German speech**: `supportsOnDeviceRecognition` for de-DE is true on recent iPhones, but not every
  device; on those the app offers manual notes only (by design, never the server). Worth checking on an older iPhone
  a typical Schriftführer owns (iPhone 11–13).
- **TestFlight app record**: there is no App Store Connect record for `de.maxkoch.vereinsprotokoll`, so the workflow
  has no TestFlight job. Once you create the record, add the same `testflight` job as in wohnflaechen-check.
- **Legal wording**: the app cites §§ 32, 33, 40 BGB, says abstentions do not count, that a board does not usually
  change the Satzung, that resolutions of a meeting called improperly "können unwirksam sein" and that the app
  "ersetzt keine Rechtsberatung". Please have someone who knows Vereinsrecht (e.g. from a Landessportbund or
  Bezirksverband der Gartenfreunde) read the Prüfhinweise and the settings footers.
- **Recording consent**: recording a meeting needs the consent of those present (§ 201 StGB). The recording screen
  says "Sagen Sie vor dem Start an, dass aufgenommen wird, und fragen Sie, ob alle einverstanden sind. Wenn jemand
  widerspricht, nehmen Sie nicht auf." A sentence
  in the protocol ("Die Versammlung ist mit der Tonaufnahme einverstanden; sie wird nach Genehmigung des Protokolls
  gelöscht.") (the "Aufnahme löschen" button is built). Your call on wording.
- **Backups**: audio is excluded from iCloud/computer backups (privacy); the protocols themselves are backed up with
  the device like any app data. Fine, or exclude everything?

## Decided by the builder (15 Dec)
- Board quorum defaults to "Nicht festgelegt" with a Prüfhinweis until the club enters its Satzung rule: safer than
  stating a rule the Satzung may not have.
