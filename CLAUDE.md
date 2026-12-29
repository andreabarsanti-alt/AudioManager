# AudioManager

A Mac app that plays audio files, with a phone remote, and splits long recordings into songs.
Swift package in `app/`, pages in `web/` (plain JS, no build step).

- `README.md`: features, for users. Update it when something they can see changes.
- `DESIGN.md`: how each part works and why. Read the section on a part before changing it, and update it afterwards.

## Rules

- Sound quality comes first (Andrea, 2026-12-28): never add a lossy encode the user didn't pick.
- The sound in an original never changes. Only the tag editor writes to existing files, when the user saves,
  or renames them, when the user asks. Exports never overwrite.
- Works with any recording: don't tune to one person's files, and no link to the Repertoire app (Andrea, 2026-12-28).
- The code is public: no recordings, transcripts, personal paths or data repository URL in it.
- API calls that touch files are for the Mac window only; the phone's key allows playback only,
  and reading the library with small covers.
- Never test on the real data folder: use `--data <folder>` or `--store <folder>`.
- Work directly on `main`. For data, sync, releases and updates, follow the app-development-guidelines skill.

## Commands

- Build and test: `scripts/build-app.sh && tests/run.sh <folder>`. Reusing the folder skips making the test audio.
  Needs ffmpeg, python3, node 20+ and Playwright's headless Chromium.
- Release: `scripts/release.sh <version> "notes"`, from a clean `main`. It pushes and publishes.
- Options of the app's executable:
  - `--port <n>`: test mode, without the real preferences or caches. Add `--store <folder>` for saved cuts, `--mute`, `--headless`.
  - `--data <folder>`: another data folder. `--model <file>`: an existing speech model.
  - `--backup <folder>`: Backup Manager's data folder; without it a test finds none.
  - `--records <url>`: a stand-in for MusicBrainz, AcoustID and the Cover Art Archive (test mode only).
  - `AM_AUTOSYNC=sends|receives` (environment): automatic sync, which is off in all of these modes. Only with a throwaway repository.
  - `AM_SNAPSHOT=<png>` (environment): saves a picture of the Mac window.
