# Prüfer-Duplex: status, 28 December 2026

An iPhone app in which an AI examiner asks out loud, cuts in and grades: oral law exam (Bavaria) and medical M3, one case each.
Max agreed on 26 Dec to keep code and cases in this public repo. No lawyer or doctor has checked the cases; the app says so.
No TestFlight job, no key, no price, no network code. Student contact, TestFlight and prices need Max's yes.

## Works, checked by CI
- Core: 53 tests on Linux, all pass; two of them hold the known keyword weakness (own words are missed).
- Mac build in Debug and Release, FoundationModels weak-linked, runs from iOS 17 by its build settings (never started on 17).
- A whole typed law exam runs through the real app screens in the simulator and gets the same 17 points as the core alone.
- Screenshots: light, dark, large text and the largest text size.

## Fixed on 28 December after a fresh critic
False alarms, retractions, punctuation and empty quotes were first reproduced with failing tests (`FairnessTests`), then fixed. Lag and dead
recognition have tests for the rule (`HearingTests`), not for Apple's recogniser. The speech and screen parts compile and have pictures, but **nothing here was tried with a real voice or the real model**.
- **Refusing is not advocating.** "Diuretika vermeide ich", "Furosemid wäre hier gefährlich", "früher sechs Monate, heute ein Jahr" and
  "grundsätzlich ..., aber nach § 477" are no longer cut off (`ErrorMention`). The reverse was broken too and is fixed: "Ich gebe Nitro,
  damit er keine Schmerzen hat" used to pass as a refusal. Of 41 unseen phrases 35 were right at first try; that is the error rate to
  expect from word rules, the rest is the model's job.
- **Taking it back counts:** "Stimmt, kein Furosemid" or "mein Fehler" is enough. Insisting is not.
- **The model confirms errors before they cost the grade.** The examiner still cuts in at once. No or failing model: keywords count.
- **Quotes must support the point.** Fillers, names and repeated question words are thrown out; one short quote for three points too.
  A quote sharing no word with the expectation is not thrown out (own words look like that) but needs a second yes from the model.
- **Same time limit, 8 seconds, in the exam and the own-words test** (the test had 30).
- **Dead speech recognition is reported.** The earlier claim that a pause and restart was enough was wrong: errors were swallowed and silence
  was graded. Now: message, pause, "Noch einmal versuchen" or "Tippen". Not graded: voice without words, no sound, a second empty turn in a row.
- **Recogniser lag is not silence:** the shorter of "no new word" and "microphone quiet" counts; a full stop at the end of a partial is ignored.
- Thinking pause 4.5 s (was 2.5), 7 s after up to three words, 30 s before the first; "Fertig" ends at once.
- The screen stays on during an exam. The start screen, greeting and result say whether a language model or only a word search runs.
- Largest text: the question shrinks until it fits.

## Never tried. Needs a real iPhone
- Microphone, German speech recognition, the spoken voice, interruption delay, headphones, phone calls.
- **Apple's language model on answers in own words, on confirming errors and on the second look at quotes. The idea stands or falls with this.** It cannot run on CI: the simulator says
  "ready", then every one of 24 requests fails (error 1026). Fallback worked: keywords took over.

## Max: the test on your iPhone
You need an iPhone 15 Pro or newer with iOS 26 and Apple Intelligence switched on, device language and Siri in German.
Getting the app onto the phone, one of two ways:
- **With a Mac (any borrowed one, Xcode 26 or newer):**
  1. Install Homebrew (brew.sh), then `brew install xcodegen`.
  2. `git clone https://github.com/MaximilianKoch08/idea-lab-apps && cd idea-lab-apps/pruefer-duplex && xcodegen generate && open PrueferDuplex.xcodeproj`
  3. Plug in the iPhone. In Xcode: target PrueferDuplex, Signing & Capabilities, choose your team (a free Apple ID is enough, the app then runs 7 days).
  4. On the iPhone: Settings, Privacy & Security, Developer Mode on. Choose the iPhone at the top in Xcode, press Run.
- **Without a Mac:** TestFlight. Say yes to it, then the job from `faecher-assistent` is copied here. It stays blocked until the App Store Connect
  key has the Admin role (same open point as for Fächer) and the app `de.maxkoch.prueferduplex` exists in App Store Connect.

Then:
1. **Own-words test, 2 minutes.** On the start screen hold your finger on the line "Alles bleibt auf diesem iPhone. Version 0.1.0" for two seconds.
   Tap "Run with the model". It has to show at least 14 of 18, 0 wrong answers credited, 0 errors, and at least 7 of 8 errors judged right. Tap "Share the result as text" and send it to the chat.
2. **Speech.** Law case, "Sprechen". Answer the first question: "Frau Kern könnte einen Anspruch aus Paragraf 437 Nummer 1, 439 BGB haben." Is the text right?
3. **Interruption.** At question 4 say: "Frau Kern muss beweisen, dass der Mangel von Anfang an da war, das ist der Grundsatz." The examiner should cut in
   around "da war". Does it feel immediate? Then say "Der Käufer muss grundsätzlich beweisen, aber nach Paragraf 477 wird vermutet": it must stay quiet. Does its own voice ever appear as your text?
4. **Pauses and noise.** Think for three seconds mid-answer: it must wait. Try once with music on: if "Ich höre Ihre Stimme, aber es kommen keine
   Wörter an" appears although you said nothing, tell the chat (threshold: 6 s of loud sound, `HearingCheck`).
5. Better voice: Settings, Accessibility, Read & Speak (Spoken Content), Voices, German, download an "Enhanced" or "Premium" one. The app takes the best installed.

If test 1 fails: stop, or decide about a cloud model (key, budget, privacy text). Do not extend the word lists.

## How it is built
- `Core/` (package PrueferCore, no Apple-only code): cases, engine, grading, and new on 28 Dec:
  - `LiveExam`: keyword search on every update, so dangerous steps are cut off without waiting for a model. The model reads an answer when it is
    finished, and before "you are rambling" or "no thesis", so a right answer in plain words is not cut off. Slow (8 s) or failing model: keywords.
  - `PointFinder`, `PointSheet`: the model only says which expected points were covered, with a quote. A quote that is not in the answer
    word for word, or says nothing, is thrown away. It writes no examiner lines and no grade.
  - `SpokenForm`: "Paragraf vierhundertsiebenunddreißig Nummer eins" becomes "437 Nr 1"; "§" is read as "Paragraf".
  - `TranscriptAssembler`: tentative and final results into words with times. `OwnWordsTrial`: 18 points plus 18 wrong answers as controls.
- `App/`: `SpeechInput` (iOS 26 SpeechAnalyzer/SpeechTranscriber, else SFSpeechRecognizer on the device only, else typing), `ExaminerVoice`
  (AVSpeechSynthesizer), `AppleFinder` (FoundationModels, guided generation), `ExamModel` (one sitting), views, `SceneView` (CI pictures).
- **Echo choice:** no voice processing. The microphone stays on, but its sound goes nowhere while the examiner speaks. The examiner may interrupt the
  student, not the other way round, so nothing is lost, the sound stays clean and the examiner is never transcribed.
  Cost: words said in the first moment of the interruption are lost, which is what being interrupted means. The button "Gleich antworten" skips the voice.
- **Design:** one table, two sides. The edge between examiner (dark) and candidate (light) moves with who has the floor, carries the
  voice level, and comes down red when the examiner cuts in.
- **Swift leads, the JavaScript prototype is retired** (https://claude.ai/artifact/9qMGsZfVEy5JQHTPq5LL3v, not updated). Its recorded run still checks,
  exactly and over 7114 steps, the rules and the point search. Finding errors deliberately differs; the 12 candidates keep their grades and
  are interrupted up to 5 words later.
- Case files: new optional field `ausser` on an error: patterns that make the same words correct. Legal and medical content unchanged.

## Critic pass (self-review of the pictures, no second agent)
Fixed: typed text disappeared behind the examiner's side when the keyboard was up; the edge did not move while listening; the cut sentence
showed one clipped line; big grey dead buttons while the examiner speaks.
Open: would a stranger pay? Not yet, one case per subject is a demo. Many cases checked by professionals are the product.
Also open: only one examiner of the panel speaks; the word rules cannot know every way to say no; a loud room may look like an unheard voice.

## Next
1. Max runs the test above. 2. If 14 of 18: a law graduate and a doctor check the two cases, then the side-by-side with ChatGPT voice and 6 students
(both need Max's yes). 3. If not: stop or cloud model.
