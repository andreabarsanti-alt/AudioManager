# AudioManager

A Mac app for audio files: a player you can control from your phone, and a tool that splits a long recording
(such as a concert) into songs. macOS 13.3 or later, Apple silicon and Intel.

## Install

Download `AudioManager.zip` from the [latest release](https://github.com/andreabarsanti-alt/AudioManager/releases/latest),
unzip it and move the app to Applications. The app isn't notarised by Apple: the first time, macOS blocks it; allow it in
System Settings > Privacy & Security > **Open Anyway**. Later versions install from inside the app.

## Player

- **Folders…** adds folders of audio (MP3, M4A/AAC, WAV, AIFF, FLAC, CAF, and QTA from Voice Memos). Playing and splitting never change these files.
- Queue, shuffle, repeat, media keys. Closing the window keeps the music and the phone remote going; Quit ends them.
- **Phone remote…** shows a code to scan with the phone, on the same Wi-Fi. The phone can control playback only.
  If the Mac's address changes, scan again. The connection is plain HTTP: use it on networks you trust.
  A sleeping Mac can't answer the phone.

## Splitting

**Split…** on a recording finds the songs by listening for applause, speech and quiet pauses. Drag the edges in the
waveform, split, join, name the songs or paste a setlist, then **Export songs**. They go to a new folder next to
the recording, "<recording> - songs"; nothing is overwritten.

- MP3, M4A/AAC and QTA (saved as M4A): the audio is copied, not encoded again. MP3 cuts fall within 1/40 of a second.
- WAV, AIFF, FLAC: the same samples as the original. M4A can be chosen instead, for smaller files.
- Songs played without a pause, and long drum solos, need a hand.

**Suggest titles** listens to the words sung in each song and suggests what it is, also for covers:

- The words are recognised on the Mac (Whisper; a 574 MB model is downloaded the first time). Short phrases from them,
  at most 16 per search, go to [LRCLIB](https://lrclib.net), a free lyrics database. The recording is never sent.
- A song is suggested only when its whole lyrics fit what was heard. Instrumentals, unclear vocals and songs that
  never sing their title usually get no suggestion.
- Songs you export with a title are remembered, and recognised in later recordings.
- Intel Macs take much longer: expect a minute or more per song.

## Sync between Macs

**Sync…** keeps cuts and song titles (never recordings) in a branch of a private GitHub repository of your own, called
`audiomanager` unless you change it. The branch must exist; the Mac must be signed in to GitHub for git
(`gh auth login`) and have the Command Line Tools. Clone it, or choose a folder where it is checked out. Changes are
committed as you work; Sync pulls and pushes. A recording is recognised by its content, wherever each Mac keeps it.
If the same recording's cuts were changed on two Macs, Sync stops and changes nothing. Without Sync, everything stays in
`~/Library/Application Support/AudioManager`.

## Build and test

`scripts/build-app.sh` makes `build/AudioManager.app`; `tests/run.sh` checks it.
`scripts/release.sh <version> "notes"` builds in `dist/`, tags and publishes a release.

Speech recognition: [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT, see THIRD-PARTY.txt).
