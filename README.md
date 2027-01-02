# AudioManager

A Mac app for audio files: a player you can control from your phone, and a tool that splits a long recording
(such as a concert) into songs. macOS 13.3 or later, Apple silicon and Intel.

## Install

Download `AudioManager.zip` from the [latest release](https://github.com/andreabarsanti-alt/AudioManager/releases/latest),
unzip it and move the app to Applications. On a Mac with Apple silicon (M1 or later) you can take
`AudioManager-AppleSilicon.zip` instead: the same app, half the size. `AudioManager.zip` works on every Mac, Intel too. The app isn't notarised by Apple: the first time, macOS blocks it; allow it in
System Settings > Privacy & Security > **Open Anyway**. Later versions install from inside the app, of the same kind.

The window has three tabs: **Play**, **Split** and **Tags**. Each keeps what is open in it while you use another.

## Player

- **Folders…** adds folders of audio (MP3, M4A/AAC, WAV, AIFF, FLAC, CAF, and QTA from Voice Memos). Playing and splitting never change these files; only **Tags** does, when you save.
- The library shows **Albums** (cover, name, artist and year), **Artists**, **Songs** and **Folders**, on the Mac and on the
  phone. It opens where you left it. **Sort by** puts albums in order of name, artist or year, and on the phone also songs;
  in Songs on the Mac, click a column's name instead. Songs show their format and data rate (kbps, of the sound alone); an album and
  the song playing also the sample rate and bit depth. What has no year comes last.
- **More** on a song, or a right-click, has Play next, Add to queue, Go to album, Go to artist, Open in Tags
  and Show in Finder. An artist's albums are closed until you click them.
- Covers come from the files, or from a `cover.jpg`, `folder.jpg`, `front.jpg` or `album.jpg` (or .png) next to them. Artist, album and year come from
  the tags: if an album is in pieces, give all its songs the same album artist in **Tags**.
- **From Backup Manager…**, in **Folders…**, is there if you use [Backup Manager](https://github.com/andreabarsanti-alt/BackupManager) on this Mac. It lists the
  folders with audio on the drives it has scanned; tick what you want, and untick folders inside to leave them out. A drive has to be connected
  to add from it. When it is away its songs leave the library, and they come back with it.
- Queue (drag a song by its handle to move it, on the phone too), shuffle, repeat, media keys. Closing the window keeps the music and the phone remote going; Quit ends them.
- **Phone remote…** shows a code to scan with the phone, on the same Wi-Fi. The phone can browse the library and control playback, nothing else.
  If the Mac's address changes, scan again. The connection is plain HTTP: use it on networks you trust.
  A sleeping Mac can't answer the phone.

## Splitting

In the **Split** tab, add recordings with **Add recordings…**: files from anywhere, or a folder of them. Nothing from the
library is there by itself. Removing one from the list keeps the file and its cuts. Click one, and the app finds the songs by listening for applause,
speech and quiet pauses. Drag the edges in the waveform, split, join, name the songs or paste a setlist, then **Export
songs**. They go to a new folder next to the recording, "<recording> - songs"; nothing is overwritten.

- MP3, M4A/AAC and QTA (saved as M4A): the audio is copied, not encoded again. MP3 cuts fall within 1/40 of a second.
- WAV, AIFF, FLAC: the same samples as the original. M4A can be chosen instead, for smaller files.
- **Fade in** and **Fade out** (off at first) soften both ends of every exported song. No quality is lost:
  MP3 fades change the volume stored in the file, WAV, AIFF and FLAC stay lossless, and M4A and QTA songs are saved as
  Apple Lossless (larger files, still .m4a). Without fades they are copied as before.
- Songs played without a pause, and long drum solos, need a hand.

**Vinyl record…** is for a recording of a record. Type its name (and artist) and choose your edition:

- The track list comes from [MusicBrainz](https://musicbrainz.org), a free music database. Only the names you type are
  sent. It is often busy, so a search can take a while.
- The track lengths help to find each gap, also when gaps are short or the turntable runs a little fast or slow. The app
  works out which sides were recorded; choose others in the menu next to the message.
- Titles, artist, album and track numbers are filled in. The sound isn't corrected or changed.
- Songs that run into each other are cut by length alone, so check those by ear. Editions without track lengths give
  only the titles.
- **Undo**, next to the message, brings your earlier cuts back.
- Record to WAV or FLAC for the best quality.

**Suggest titles** listens to the words sung in each song and suggests what it is, also for covers:

- The words are recognised on the Mac (Whisper; a 574 MB model is downloaded the first time). Short phrases from them,
  at most 16 per search, go to [LRCLIB](https://lrclib.net), a free lyrics database. The recording is never sent.
- A song is suggested only when its whole lyrics fit what was heard. Instrumentals, unclear vocals and songs that
  never sing their title usually get no suggestion.
- Songs you export with a title are remembered, and recognised in later recordings.
- Intel Macs take much longer: expect a minute or more per song.

## Tags

In the **Tags** tab, tick any albums, artists, folders or songs and press **Edit**, or click one to open it. You can also list
only what lacks a title, artist, album, year or number. Up to 5000 files open at once, in a table:

- **One file:** click a cell and type. Return goes down, Tab goes right. Text pasted from a spreadsheet or a track list fills
  the cells below and beside.
- **Many files:** what you type on the left goes to all the ticked files; so does the cover. Shift-click ticks a range, and the
  filter hides what the tools should leave alone. A right-click copies a cell or a cover to the ticked files.
- **Fields:** title, artist, album, album artist, year, genre, track and disc number, composer, comment, and the cover.
- **Tools**, each showing what it would change first: Number tracks, Find and replace (also with regular expressions),
  Capitals and spaces, Copy a field, Tags from file names, and Rename files.
- **Find on MusicBrainz…** looks up a record, vinyl editions first, and matches the ticked files to its tracks by title,
  length and number. Check the matches, or pick others in the list. It also fills in a missing genre and cover.
- **Recognise by sound…** finds out what published songs are, whatever their files are called. Your Mac makes a fingerprint of
  the sound, and only that and the length go to [AcoustID](https://acoustid.org), never the recording. Check what it found, pick another
  album if needed, then use it. It doesn't know your own concerts or cover versions. It needs free keys from AcoustID: the app
  asks for them the first time.
- **Find cover…** gets the front cover of a record from the [Cover Art Archive](https://coverartarchive.org).
- **Undo** and **Redo** go through all your changes. No tag is written until **Save**. The sound stays exactly the same, and so do
  other pictures and all other tags. **Put the earlier tags back**, next to the message after saving, does just that.
- Renaming happens at once, never replaces another file, and can be put back too.
- For MP3, M4A/M4B, WAV, AIFF and FLAC. Not for QTA, CAF and AAC files.

## Assistant

**Assistant** (⇧⌘A) shows or hides a column on the right where you ask in your own words: "play an hour of something calm", "which albums have songs without a year?". It searches the library, plays, fills the queue,
and opens files in **Tags** and fills in what you ask for. It never writes to a file: check the table, then press **Save**. The phone can't use it.

By default it is Claude through [Claude Code](https://claude.com/claude-code), signed in on this Mac with a claude.ai plan: no key and no extra cost, it counts towards the plan's
limits. It stops if Claude Code is not signed in with a plan, and, as soon as Claude Code reports it, when going on would use paid extra usage. **Settings** in the column takes another Claude model, or instead a
model on your Mac (such as [Ollama](https://ollama.com), at `http://localhost:11434/v1`) or any other service that takes OpenAI's chat completions; a key for it is kept in the Keychain. What you ask and the titles, artists, albums and names of files and folders it looks up are sent to whoever answers, never the sound.

## Sync between Macs

**Sync…** keeps cuts and song titles (never recordings) in a branch of a private GitHub repository of your own, called
`audiomanager` unless you change it. The branch must exist; the Mac must be signed in to GitHub for git
(`gh auth login`) and have the Command Line Tools. Clone it, or choose a folder where it is checked out. Changes are
committed as you work; Sync pulls and pushes. A recording is recognised by its content, wherever each Mac keeps it.
If the same recording's cuts were changed on two Macs, Sync stops and changes nothing. A newer version may change how the
data is stored: then Sync asks you to update AudioManager on this Mac first.

It also syncs by itself: when you open the app, come back to it, leave it, after a long task, and when you quit (which can
then take up to 5 seconds). Playing is never affected. Choose in the AudioManager menu, **Automatic Sync**: *Sends Too*,
*Only Receives* or *Off*. Offline, it just tries again later. After a conflict it stops until you press Sync successfully.
New cuts of a recording you have open in Split come in when you close it.

Without a repository, everything stays in
`~/Library/Application Support/AudioManager`.

## Build and test

`scripts/build-app.sh` makes `build/AudioManager.app` and the Apple silicon one, `build/AppleSilicon/AudioManager.app`; `tests/run.sh` checks it. [DESIGN.md](DESIGN.md) explains how it works.

Speech recognition: [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT, see THIRD-PARTY.txt).
