# AudioManager

Swift package in `app/` (AppKit + WKWebView; one dependency, the whisper.cpp binary framework), pages in `web/` (plain JS, no build step). README.md has the features.

- Works with any recording: don't tune to one person's files, and no link to the Repertoire app (Andrea, 2026-12-28).
- `Server.swift` serves both the Mac window (`index.html`) and the phone (`remote.html`) through `API.swift`. Two keys: the
  window's (new at each launch, everything) and the phone's (playback only). New calls that touch files are window-only.
- `Player` is main thread only. `Analysis` measures a recording once, then `songs` turns the measurements into cuts.
- Originals are only read. Exports never overwrite. MP3 is cut by copying frames, M4A by passthrough.
- `--port` puts the app in test mode: no real preferences or caches are used (add `--store <folder>` for saved cuts,
  `--mute`, `--headless`). `AM_SNAPSHOT=<png>` saves a picture of the Mac window.
- Test: `scripts/build-app.sh && tests/run.sh <folder>`; reusing the folder skips making the test audio.
- Titles: `Speech` (whisper.cpp, separate 30 s pieces, or it loops after instrumentals) → `Titles.phrases` → LRCLIB title
  search → keep songs whose full lyrics share word triples with what was heard. LRCLIB rate-limits: keep `Lookup` serial,
  and tune ranking offline: `tests/rank-titles.swift` (compile with Titles.swift and System.swift) ranks saved transcripts
  in `heard/` against `truth.txt` ("file prefix|title"). On 20 live covers: 14 right, 6 without a suggestion, 0 wrong.
- `--model <file>` points to an existing speech model. Quitting while listening uses `_exit` (whisper aborts otherwise).
- Data: `DataFolder` (cuts keyed by the recording's content, known songs as JSONL). AppData repo, branch `audiomanager`,
  checkout `~/Projects/AppData/AudioManagerData` (follow the app-development-guidelines skill). The repository URL is a
  setting, never in the code. Never test on the real folder: `--data <folder>` picks another; `tests/sync.py` makes its own.
- Work directly on `main`. Release: `scripts/release.sh <version> "notes"`; `Update.swift` installs it from GitHub.
- The code is public: no recordings, transcripts or personal paths in it.
