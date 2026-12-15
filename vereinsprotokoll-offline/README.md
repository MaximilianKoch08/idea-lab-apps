# Vereinsprotokoll (#108)

**Status:** MVP built, not yet compiled on a Mac (see [`STATUS.md`](STATUS.md)). · **Type:** iOS app (iPhone and iPad,
iOS 17+) · **Idea Lab score:** 3.8

Record a German club meeting on the iPhone and get the minutes in the usual Vereinsprotokoll form, ready to print and
sign. Recording, transcript and protocol never leave the device: no server, no account, no network calls.

## Who it is for
The Schriftführer or Schriftführerin of one of Germany's ~600,000 clubs. Often not young, not techy, writing minutes by
hand during the meeting and typing them up at night. The app uses "Sie", large buttons and plain sentences.

## How it works
1. **Prepare:** create the meeting (Mitgliederversammlung, Jahreshauptversammlung, außerordentliche MV,
   Vorstandssitzung). The usual agenda is filled in and can be edited. Club name, Protokollführung and the Satzung's
   rules come from the settings.
2. **Record:** the phone lies on the table. One big button, "Nächster TOP", marks where each agenda item starts.
   Pause, resume, "zurück" for a mis-tap. Keeps recording with the screen locked; a phone call pauses it and the app
   says so.
3. **Transcribe:** Apple's speech recognition for German with `requiresOnDeviceRecognition = true`, in chunks cut at
   the TOP changes. If the device cannot recognise German offline, the app says so plainly and the user types the
   notes; it never falls back to Apple's servers.
4. **Review each TOP:** the transcript part, an editable text for the protocol (a draft by Apple Intelligence on
   iOS 26 devices that have it, otherwise the most informative sentences of the transcript), and resolutions the app
   recognised in the speech ("mit zwölf Ja-Stimmen, drei Nein-Stimmen und einer Enthaltung angenommen"). A recognised
   resolution is only a proposal until the user confirms it.
5. **Protocol:** preview as a sheet of paper, "Prüfhinweise" listing what is missing before signing (end time,
   Protokollführung, quorum, vote counts, acceptance of an election, unconfirmed proposals …), PDF (A4) via the share
   sheet, or plain text.

## Rules built in
- Beschlussfähigkeit per Satzung: no minimum (BGB default), fixed number, percentage, more than half.
- Majority of votes cast, abstentions not counted (§ 32 BGB, BGH II ZR 154/81); Satzungsänderung three quarters
  (§ 33 BGB). Both configurable (majority of those present, two thirds …), because the Satzung decides (§ 40 BGB).
- Flags more votes than members present and an announced result that contradicts the count.

## Code
- `Core/`: Swift package `VereinsprotokollCore`, Foundation only, tested on Linux (`swift test`, 121 tests).
- `App/`: SwiftUI app, `project.yml` for XcodeGen. Bundle id `de.maxkoch.vereinsprotokoll`.
- Workflow: `.github/workflows/vereinsprotokoll-offline.yml` (core tests on Linux, simulator build, screenshots).
