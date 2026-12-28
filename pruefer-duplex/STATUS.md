# Prüfer-Duplex: status, 28 December 2026

An iPhone app in which an AI examiner asks out loud, cuts in and grades: oral law exam (Bavaria) and medical M3, one case each.
Max agreed on 26 Dec to keep code and cases in this public repo. No lawyer or doctor has checked the cases; the app says so.
No TestFlight job, no key, no price, no network code. Student contact, TestFlight and prices need Max's yes.

## Works, checked by CI
- Core: 36 tests on Linux, all pass; two of them hold the known keyword weakness (own words are missed).
- Mac build in Debug and Release (Xcode 26.6), FoundationModels weak-linked, runs from iOS 17 by its build settings (never started on 17).
- A whole typed law exam runs through the real app screens in the simulator and gets the same 17 points as the core alone.
- Screenshots: light, dark, large text.

## Never tried. Needs a real iPhone
- Microphone, German speech recognition, the spoken voice, interruption delay, headphones, phone calls.
- **Apple's language model on answers in own words. The idea stands or falls with this.** It cannot run on CI: the simulator says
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
   Tap "Run with the model". It has to show at least 14 of 18, 0 wrong answers credited, 0 errors. Tap "Share the result as text" and send it to the chat.
2. **Speech.** Law case, "Sprechen". Answer the first question: "Frau Kern könnte einen Anspruch aus Paragraf 437 Nummer 1, 439 BGB haben." Is the text right?
3. **Interruption.** At question 4 say: "Frau Kern muss beweisen, dass der Mangel von Anfang an da war, das ist der Grundsatz." The examiner should cut in
   before you finish. Does it feel immediate? Does its own voice ever appear as your text?
4. Better voice: Settings, Accessibility, Read & Speak (Spoken Content), Voices, German, download an "Enhanced" or "Premium" one. The app takes the best installed.

If test 1 fails: stop, or decide about a cloud model (key, budget, privacy text). Do not extend the word lists.

## How it is built
- `Core/` (package PrueferCore, no Apple-only code): cases, engine, grading, and new on 28 Dec:
  - `LiveExam`: keyword search on every update, so dangerous steps are cut off without waiting for a model. The model reads an answer when it is
    finished, and before "you are rambling" or "no thesis", so a right answer in plain words is not cut off. Slow (8 s) or failing model: keywords.
  - `PointFinder`, `PointSheet`: the model only says which expected points were covered, with a quote. A quote that is not in the answer
    word for word is thrown away. It writes no examiner lines and no grade.
  - `SpokenForm`: "Paragraf vierhundertsiebenunddreißig Nummer eins" becomes "437 Nr 1"; "§" is read as "Paragraf".
  - `TranscriptAssembler`: tentative and final results into words with times. `OwnWordsTrial`: 18 points plus 18 wrong answers as controls.
- `App/`: `SpeechInput` (iOS 26 SpeechAnalyzer/SpeechTranscriber, else SFSpeechRecognizer on the device only, else typing), `ExaminerVoice`
  (AVSpeechSynthesizer), `AppleFinder` (FoundationModels, guided generation), `ExamModel` (one sitting), views, `SceneView` (CI pictures).
- **Echo choice:** no voice processing. The microphone stays on, but its sound goes nowhere while the examiner speaks. The examiner may interrupt the
  student, not the other way round, so nothing is lost, the sound stays clean and the examiner is never transcribed.
  Cost: words said in the first moment of the interruption are lost, which is what being interrupted means. The button "Gleich antworten" skips the voice.
- **Design:** one table, two sides. The edge between examiner (dark) and candidate (light) moves with who has the floor, carries the
  voice level, and comes down red when the examiner cuts in.
- The JavaScript reference engine stays in the artifact https://claude.ai/artifact/9qMGsZfVEy5JQHTPq5LL3v; its recorded results are the parity test here.

## Critic pass (self-review of the pictures, no second agent)
Fixed: typed text disappeared behind the examiner's side when the keyboard was up; the edge did not move while listening; the cut sentence
showed one clipped line; big grey dead buttons while the examiner speaks.
Open: would a stranger pay? Not yet, one case per subject is a demo. Many cases checked by professionals are the product.
Also open: only one examiner of the panel speaks; long questions scroll at the largest text sizes; if speech recognition stops mid-exam there is no
message, only silence (pause and continue restarts it).

## Next
1. Max runs the test above. 2. If 14 of 18: a law graduate and a doctor check the two cases, then the side-by-side with ChatGPT voice and 6 students
(both need Max's yes). 3. If not: stop or cloud model.
