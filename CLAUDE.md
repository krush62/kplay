# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

kplay is a Flutter jukebox UI for a Raspberry Pi 4B, run on the device through [flutter-pi](https://github.com/ardera/flutter-pi). Development also happens on Windows and Linux desktop (`windows/` and `linux/` runners). There is no web runner: the app depends on `dart:io` and spawning processes, so it cannot run as a web build.

Target hardware and OS:

- Raspberry Pi OS Lite (64-bit) with no desktop. flutter-pi draws directly to the display, and X is started only to show Chromium.
- A Waveshare DSI LCD (C) touchscreen at 1024x600. `gesture_detect.py` and `switch_to_chrome.sh` assume that resolution.
- A HiFiBerry Digi2 Pro GPIO hat is the only audio output. Onboard and HDMI audio are disabled in `config.txt`, so VLC uses the HiFiBerry by default.
- Setup steps are in the README.

## Commands

```bash
flutter pub get
flutter analyze                      # strict lint set, see below
flutter run -d windows               # or -d linux
dart run build_runner build          # regenerate lib/utils/database.g.dart after changing tables in database.dart
flutter test                         # single test: flutter test test/database_test.dart --plain-name "<test name>"
```

About the tests:

- The tests don't need VLC. Database tests use an in-memory Drift database, so the machine needs the sqlite3 library. The scan tests use empty files, so exiftool and ffprobe are optional.
- There is no smoke test of `MyApp`: building `KPlay` starts VLC and opens the real database file. To check VLC behavior, write a temporary test that calls `AudioPlayerState.init()`. On Windows, set `PathProviderPlatform.instance = PathProviderWindows()` first, otherwise path_provider has no implementation in tests.
- `test/audio_player_http_test.dart` runs a fake VLC HTTP server on a random port (`AudioPlayerState.httpPort`).
- `flutter analyze` reports a deprecation note for every `package:flutter/material.dart` import. Its replacement, `material_ui`, needs Flutter 3.47 or newer, so don't migrate until the Linux build machine runs that version.

Code generation needs drift_dev 2.31 or newer with Flutter 3.50: the analyzer in older versions crashes on the SDK's dot-shorthand syntax, and `build_runner` then hangs without output.

Release builds for the Pi are made on a Linux machine, because `flutter build linux` needs a Linux host. Day-to-day development happens on Windows. To build, either clone the repo on the Linux machine or copy `assets/`, `lib/`, `linux/`, `pubspec.yaml` and `pubspec.lock` over. The lock file pins the package versions, so the build uses the same ones as development. One-time setup: `flutter pub global activate flutterpi_tool`, with `~/.pub-cache/bin` on PATH.

```bash
flutter build linux
flutterpi_tool build --arch=arm64 --cpu=pi4 --release
scp -r build/flutter_assets/ <user>@<pi>:/home/<user>/kplay
```

On the Pi, `startup.sh` runs `flutter-pi --release ~/kplay/flutter_assets/`. GitHub releases ship as a `.tar.gz` that the README's install step extracts into `~/kplay`, so the archive must contain `flutter_assets/` at its top level.

## Runtime dependencies (external processes)

The app shells out to these programs. They must be on PATH, or at the hardcoded Windows paths:

- **VLC**: the audio backend. Windows path: `C:\Program Files\VideoLAN\VLC\vlc.exe`.
- **exiftool**: tag metadata and embedded cover art.
- **ffprobe** (ffmpeg): fallback when exiftool gives no track duration.
- **Chrome** (Windows only, hardcoded path): opens YouTube and YT Music.

## Architecture

**Audio backend (`lib/utils/audio_player_state.dart`).** `AudioPlayerState` is an all-static singleton. On startup it launches VLC as a detached process with its HTTP interface (`-I http`) and a random password, generated per run and shown on the System page. It then polls `http://localhost:8080/requests/status.json` every 500 ms. Each poll result is parsed into `AudioBackendState`, which updates static `ValueNotifier`s that the UI listens to. Every command (play, pause, next, seek, enqueue, delete) is a GET request with a `command=` query parameter.

- All requests go through `_vlcRequest` and `_sendCommand`, which use one shared Dart `HttpClient` (no process per request, which matters for power on the Pi). They send the password as basic auth, treat an HTTP error from VLC (such as 401) as a failure, and apply connect and max-time limits.
- A poll is skipped while the previous one is still running.
- After 3 failed polls in a row, the state resets to `disconnected`.
- If VLC answered before and then stays unreachable for 5 seconds, it is killed and restarted with the same password. `AudioPlayerState.events` then sends `restarted`, and `main.dart` reloads the playlist and calls `restoreState`, which continues the previous track at the same position. The track is continued only after the first crash in 10 minutes, so a file that crashes VLC can't cause a crash loop. After 3 restarts in 10 minutes, or 3 failed start attempts, it sends `restartFailed` and gives up. `killVlc()` (exit and shutdown) turns restarting off.
- If VLC can't be started at all, `startFailed` is set, and `main.dart` skips its 3-minute wait for VLC.

To load a playlist, `setPlaylist` writes an `.m3u8` file to the app cache directory and enqueues it. It then reads `playlist.json` and maps VLC's leaf playlist IDs to DB tracks by position. That mapping (`AudioPlayerState.playlist`, `PlaylistEntry.playlistId`) is how `selectTrack` and `removeTrackFromPlaylist` address individual tracks. `setPlaylist` empties the mapping first and returns false if VLC rejects the file or the IDs can't be mapped, so a stale ID never selects the wrong track.

Details of VLC's HTTP API that matter when changing this code:

- `pl_random`, `pl_repeat` and `pl_loop` flip the current setting instead of setting it, so calling one twice undoes it. `status.json` reports the current `random`, `repeat` and `loop` flags; read them before sending a toggle.
- `seek&val=` takes absolute seconds (`60`), a relative offset (`%2B10` or `-5`, since `+` must be URL-encoded) or a percentage (`50%25`).
- `volume` ranges from 0 to 512.
- `in_enqueue` adds media to the playlist and `in_play` plays it immediately. Build media URLs with `Uri.file(path)`: `Uri.encodeFull` leaves `#` and `?` unencoded, and VLC then fails to open the file. VLC decodes an `input=` query value once and does not turn `+` into a space, so wrap the URL in `Uri.encodeComponent`, not `encodeQueryComponent`.

**Database (`lib/utils/database.dart`, Drift/SQLite).** The tables are base folders, tracks, playlists and a playlist-tracks join table. A special playlist titled `"all"` is created by `databaseCheck()`, and every track belongs to it. `getAllTracks()` and `getFavoriteTracks()` query through that playlist. Favorites are an `isFavorite` column on tracks, not a separate playlist. `MutableTrack` is the app-side copy of a `TableTrack`; only `isFavorite` can change. `schemaVersion` is 2: `migration.onUpgrade` adds the tracks' `fileModified`/`fileSize` columns and the key-value `TableSettings` (the Settings page's scan options) to version-1 databases. A table change needs a new `schemaVersion` and an upgrade step, or existing on-device DBs break (the file is named `kplay_db4`); `test/database_test.dart` opens a real version-1 file to test the upgrade. `docs/db_structure.txt` is outdated and does not match the Drift tables.

**Library scan (`lib/utils/file_helper.dart`).** The Settings page triggers `getAllMetaData()`. It walks each base folder for the enabled extensions (.m4a/.mp3/.ogg/.opus/.flac, in any letter case). Files whose size and modification time match the stamps stored with their track are skipped; tracks from before schema version 2 have stamp 0, so the first scan reads everything. The others are read with one exiftool run per 200 files (`-json`, file list on stdin, `-api StructFormat=JSONQ` so number-like titles stay text), then ffprobe for files still without a duration. If a base folder can't be read, the scan throws a `FileSystemException` and changes nothing; unreadable subfolders are skipped. `insertBaseFolder` rejects a folder that is the same as, inside or around an existing one (`pathsOverlap` in `helpers.dart`), and the scan skips a file it already found under an earlier base folder. When tags are missing, it parses the filename (`Artist - Title (Album)`) or uses the parent folder name. `insertTracks()` then syncs the DB in one transaction, so a failure leaves it unchanged:

- It removes only tracks whose file no longer exists on disk. Tracks the current scan settings skip are kept, so unticking an extension doesn't delete them.
- It inserts new tracks and adds them to `"all"`.
- It updates existing tracks by path without touching `isFavorite`, because the scan always builds tracks with `isFavorite: false`. Cover art is not stored in the DB; it is read on demand with `exiftool -b -Picture/-coverart`.

ExifTool tag names differ by format, which is why `file_helper.dart` keeps a tag list for each extension (`_formatTags`):

- **Year:** mp3 `Year`, then `RecordingTime` (ID3v2.4); m4a `ContentCreateDate`; ogg/opus/flac `Date`. The year is the first four digits, since dates look like `2019:05:01`.
- **Album artist:** mp3 `Band`, other formats `AlbumArtist`.
- **Cover art:** m4a `CoverArt`, other formats `Picture`.
- **Duration:** mp3, m4a and flac use exiftool's `Duration#`. Ogg Vorbis and Opus use ffprobe, because exiftool reports a wrong duration for Ogg Vorbis and none for Opus. The mp3 value is exiftool's estimate when the file has no VBR header.

The README's tool table says FFmpeg is for album art, but in the code FFmpeg only provides ffprobe for durations; exiftool supplies the cover art.

**UI state flow (`lib/main.dart`).** A global `late AppDatabase appdb` is set in `main()`. `_KPlayState` owns the shared `ValueNotifier`s: all and favorite track lists, playlist type, current track and cover image. It passes them down to the four pages (Player, Browser/Playlist, Settings, System) chosen through a bottom `NavigationBar`. Changing the track lists or the playlist type calls `_populatePlayerPlaylist`. The cover is loaded only when the track ID changes, and a cover that arrives after the track changed again is dropped. That method waits up to 3 minutes for VLC to come up, then pushes the list to VLC, turns on shuffle, and advances and pauses. The current track is derived from VLC's `currentplid` through the poll loop, not set directly by the UI.

**Exit codes as IPC (Linux/Pi).** The System page's YouTube and YT Music buttons call `exit(2)` and `exit(3)`. `example_scripts/startup.sh` checks flutter-pi's exit code and launches Chromium in kiosk mode under X. `gesture_detect.py` watches for an edge swipe and runs `switch_from_chrome.sh` to return to kplay. Keep these exit codes in sync with the script if you change them. On Windows the buttons launch Chrome directly instead.

## Code style

`analysis_options.yaml` enables a very strict rule set. Conventions the existing code follows, which `flutter analyze` mostly enforces:

- Write explicit types everywhere (`always_specify_types`), including generic type arguments on collection literals and `ValueNotifier<T>(...)`, and closure parameter types.
- Mark parameters and locals `final` (`prefer_final_parameters`, `prefer_final_locals`).
- Use package imports only (`package:kplay/...`), never relative imports.
- Add trailing commas in multi-line argument lists.
- `print` is disallowed; use `stdout.writeln`.
- Braces go on their own line (Allman style) for classes, methods and control flow. The linter doesn't enforce this, but most of the codebase uses it.
- The UI uses a dark Material 3 theme from `lib/kplay_theme.dart` with the bundled Homenaje font (`assets/google_fonts/`).
