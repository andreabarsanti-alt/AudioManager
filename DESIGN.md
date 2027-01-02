# Design

How AudioManager works and why. Files are in `app/Sources/AudioManager/` unless a folder is given.

## App and server

- AppKit + WKWebView. The only dependency is the whisper.cpp binary framework.
- `Server.swift` serves the Mac window (`web/index.html`) and the phone (`web/remote.html`), both through `API.swift`.
- Two keys: the window's (new at each launch, allows everything) and the phone's (playback, and reading the library
  with its covers).
- `Player` is main thread only.

## Tabs of the Mac window

- `web/tabs.js`: Play, Split and Tags (Andrea, 2026-12-28: separate from playing). Split and Tags first show a list to choose from.
- Split works only on recordings added by hand (Andrea, 2026-12-28: not on the library). `Recordings.swift` keeps their paths in the
  preferences. They can be played, so `Library.url` and `track` also find them, but `Library.all` never has them.
- Both editors can be open at once and go on working while hidden, so each has its own job counter (`recordJob`, `tagJob`), and
  a late answer is dropped when something else was opened. Unsaved tags are never dropped without asking.

## Library

- `Library.swift` reads the tags of each file once. Its cache is dropped when `Track` gets a new field, so the first scan
  after such an update reads all files again.
- A first scan of thousands of files takes minutes. Files are read 16 at a time (three times as fast from a hard disk), and what has been
  read is shown and kept in the cache every 20 seconds. Connecting or ejecting a drive with library folders scans again.
- `skipped`: folders left out inside a library folder. One that was itself added still counts, so a folder in a left-out one can be kept.
- `BackupCatalog.swift` reads Backup Manager's lists of files (`data/files/<volume id>.tsv`) and never writes there. Its data folder comes from
  that app's preferences. Drives are matched by volume id, since names change. It only finds folders: the scan reads the files. Songs that
  are on several drives are not looked for (Andrea, 2026-12-29).
- `Quality`: the data rate is the size of the sound divided by its length, so covers don't count. It is an average.
- `web/library.js` groups the files into albums, artists and folders, for both pages. `buildLibrary` runs when the library changed.
- An album is its name plus its artist: the album artist, or else the artist of more than half of its songs in that folder
  (guests don't split a record). Without either, only files of one folder belong together, so two "Greatest Hits" stay apart.
- An album's songs go under its artist. Those of a collection go under their own artists.
- Order in an album: disc, folder (only without disc numbers), track number, file name.
- `Artwork.swift` makes covers of at most 320 pixels, in memory only. Pages ask for them when they come near the screen,
  three at a time. This is the only thing read from a file that the phone's key allows (Andrea, 2026-12-28).

## Finding the songs

- `Analysis.measure` measures a recording once: level, flatness (applause and noise) and dips (speech), 4 values a second.
- `Analysis.songs` turns the measurements into cuts, so changing the sensitivity doesn't measure again. Noise or speech
  alone can mean a pause; quietness is only a hint, as songs have quiet parts.
- Nothing is forced: a recording without pauses is one song.

## Exporting

`Splitter.export` writes the ticked songs and `Export.swift` handles the formats, without losing quality:

| Original | Cut | With a fade |
|---|---|---|
| MP3 | whole frames copied, within 1/40 s | `global_gain` lowered in the faded frames, in 1.5 dB steps; checksums updated |
| M4A, AAC, QTA | passthrough | decoded and saved as Apple Lossless (.m4a, larger), as copied AAC can't change volume |
| WAV, AIFF, FLAC, CAF (as WAV) | same samples, rate and depth | samples scaled, with dither at 16 bits |

- The only lossy encode is the user's own choice of "M4A (smaller, re-encoded)".
- QTA (Voice Memos) can also hold a spatial track and data tracks: only the main audio track is exported.
- Fades are straight lines, shortened when longer than the song, and saved with the recording's cuts.

## Vinyl records

`Records.swift` gets a record's track list from MusicBrainz and places it on the recording:

- The service allows one request a second and is often busy (503): `Service` takes turns and asks again, up to 10 times.
  So it runs as a background job, like the titles; the page asks for the status.
- Vinyl editions are searched first (`format:*vinyl*`; `format:vinyl` finds nothing). The side is what comes before the
  track's last digits ("A1", "ONE 1"). Lengths differ by several seconds between editions.
- `fit` finds the best sequence of starts and ends for one playing speed (±5%): lengths near the listed ones, changes
  where it is quiet, little music left out. Breaks are free where the side changes. It is tried on every run of
  neighbouring sides, and the best score tells which were recorded.
- Without all the track lengths, only titles go to the songs already cut.
- `Song.track` keeps the record's number. Export uses these numbers only when every ticked song has a different one.

## Tags

- `TagFile` reads and writes tags in existing files; `Tags` only writes them in new exports. A change is written to a
  temporary file next to the original, the sound in both is compared byte by byte, and only then is the file replaced.
- Frames, atoms and chunks it doesn't know are copied as they are. An unexpected structure is refused, never repaired.
- M4A: the sound must not move, as the index points into it. A changed index goes to the end of the file and leaves
  free space where it was.
- `DataFolder.keepingCuts`: new tags change the key a recording is known by, so its cuts are filed under the new key too.
  The old ones stay, for copies of the recording on other Macs.
- Comments and pictures: only the comment without a description (or ffmpeg's `TXXX` one) and the front cover (or else the first
  picture) are shown and changed. The others belong to programs or to the user, and stay.
- Covers go between page and app by a name made from their content. Replaced ones are kept in memory until the editor closes, so
  they can be put back exactly.
- `web/tags.js`: every change goes through `edit`, which makes undo work for all. Tools are entries of `TOOLS`: questions and a
  function from a file to its new values; preview and undo come with that. They work on ticked files the filter shows.
- Renaming never replaces a file (`RENAME_EXCL`). A file's id comes from its path, so `Library.renamed` keeps the earlier id
  working: for the queue, the Split tab and the editor.
- `TagEditor.match` pairs files and tracks by title, length (±5%) and number, for the best total. The user checks it.
- `AcoustID.swift` recognises published songs, only in Tags (Andrea, 2026-12-28: not in Split). `fpcalc`, Chromaprint's own program, is in
  `Contents/Helpers`; `build-app.sh` downloads it and checks its checksum.
- AcoustID wants two keys: the application's (`AcoustID.builtIn`, made to be public; asked for while empty) and, from 2027, each
  person's own, which stays in the preferences and never goes in the code or back to the page.
- A song is on many releases. `rank` prefers the record that most files of a folder and album are on, then plain albums to
  compilations, then the earliest edition. Only fits of 80% and more are ticked at first.
- `CoverArt` asks for the edition's front, then for any edition of the record. The archive may redirect to http, which macOS
  refuses, so that is turned into https.
- The search dialog is shared with vinyl records: `openRecord` in `web/split.js`. The editor is `web/tags.js`.

## Suggesting titles

1. `Speech` (whisper.cpp) hears the words, in separate 30 s pieces: otherwise it loops after instrumentals.
2. `Titles.phrases` picks short phrases, used for an LRCLIB title search.
3. Only songs whose full lyrics share word triples with what was heard are kept.

- LRCLIB rate-limits: keep `Lookup` serial.
- Tune the ranking offline: `tests/rank-titles.swift` (compile with `Titles.swift` and `System.swift`) ranks saved
  transcripts in `heard/` against `truth.txt` ("file prefix|title"). On 20 live covers: 14 right, 6 without a
  suggestion, 0 wrong.
- Quitting while listening uses `_exit`: whisper aborts otherwise.

## Assistant

`Assistant.swift` and `web/assistant.js` are the same in PhotoCatalog, BackupManager and AudioManager (but for the app's name in the first): change all three together. What the model can do here is in
`assistant-tools.js`. The page has the conversation (in memory only) and the loop; the app only asks the service (`assistant/send`, `stop`, `settings`).

- **Tools** are the page's own requests. One that changes something has `prepare` (checks, and counts by itself) and `ask`: it runs only after the click on **Do it**, since file names come from anywhere and may
  try to steer the model. Keep it so for new ones.
- No tool writes to a file: `edit_tags` only goes through `edit` in the tag editor, so the cells show as changed, Undo works, and saving is the user's. Playing and the queue don't ask.
- Only for the window's key, never the phone's. An answer can take minutes, so its requests have no time limit in the page.
- **Claude Code** (`cli`, the default): `claude -p` for each step, without its own tools, settings or saved sessions, answering by a JSON schema (`say`, `calls`). It gets a clean environment, so that no key in it is used.
  It must never cost extra: `Assistant.plan` refuses before each request unless Claude Code is signed in with a claude.ai plan, and `noteLimits` stops until the limit resets once extra usage is in use, or is allowed and 95 % of the
  plan is used. Claude Code tells this only with an answer, so the one that crosses the limit can't be held back.
- **A local model or another service** (`openai`): OpenAI's chat completions with tools. The key is in the Keychain, one per address, so it never goes to another service or back to the page. https only, but for this Mac; no redirects.
- The history is only added to, and every tool call gets a result, also when stopped. Saving the settings starts a new conversation.
- Test: `ASSISTANT_TEST='{"kind":"openai","base":"http://127.0.0.1:<port>/v1","model":"x"}'` (environment) uses a made-up service, without the settings and the Keychain.

## Data and updates

- `DataFolder` keeps cuts keyed by the recording's content, and known songs as JSONL. Never recordings.
- It syncs with the `audiomanager` branch of the private AppData repository. The repository URL is a setting.
- `Sync.swift`: commit, fetch, check of the data version, rebase, push; the same for the button and for `AutoSync`. One sync at a time per
  checkout (`audiomanager-sync.lock`), but the data itself is only locked for commit and rebase, so saving never waits for the network.
- `AutoSync` runs 1 s after opening, on coming back (at most once a minute), on leaving, 3 s after a task (`DataFolder.taskEnded`) and on
  quitting. The last three only when something is unsent. It waits while `Splitter.active` or `TagEditor.active`. Scanning the library doesn't
  use the data. The setting is `autoSync` in the preferences; it is off with `--port`, `--data`, `--store` or `AM_SNAPSHOT`, unless
  `AM_AUTOSYNC` is `sends` or `receives`.
- The page saves whole cuts, so an old page would undo another Mac's changes. An automatic sync that brings cuts of the recording open in
  Split therefore waits until it is closed; after one by hand the page reads them again. Nothing else from the data is kept in memory,
  so nothing is reloaded, and the player isn't involved.
- Quitting: `stop` ends git with its helpers (each command is a process group) after 4 s, and the app quits by 5 s. A rebase is marked with
  `.git/audiomanager-rebase`, so that one cut short is undone at the next start, while one made by hand is left alone.
- A conflict is kept in `.git/audiomanager-paused.json` until a sync by hand works, for all accounts of the checkout. Told once.
- `Git.dataFormat`: raise it when older versions can't handle the data any more, and then also write `data-format.json`
  (`{"version": N}`). Versions that know less neither pull nor push.
- `Update.swift` installs new versions from the GitHub releases. There are two zips: `AudioManager.zip`
  (universal; versions up to 0.0.3 only know this name, so keep it) and `AudioManager-AppleSilicon.zip`. A copy without Intel
  code takes the second, or the first if a release doesn't have it.

## Tests

`tests/run.sh` checks Apple silicon and Intel at the same time, without sound, on audio made by `make-concerts.sh`:
`player.py`, `split.py` (cuts, exports, fades), `vinyl.py` (a made-up record, with a stand-in for MusicBrainz),
`tags.py` (every format, sound and other tags unchanged), `qta.py`, `sync.py` and `sync-page.js` (make their own repository; the automatic syncs too, with the app told to come back, leave and quit through `/api/data/event`), `library.js` (albums, covers, the queue; Mac and phone), `backup.js` (made-up lists of Backup Manager) and `ui.js` (pages).
