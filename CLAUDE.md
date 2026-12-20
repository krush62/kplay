# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

kplay is a Flutter jukebox UI for a Raspberry Pi 4 with a 1024x600 DSI touchscreen, run on the device through [flutter-pi](https://github.com/ardera/flutter-pi). Development also happens on Windows and Linux desktop (`windows/` and `linux/` runners). The `web/` folder is untracked scaffolding. The app depends on `dart:io` and spawning processes, so it cannot run as a web build.

## Commands

```bash
flutter pub get
flutter analyze                      # strict lint set, see below
flutter run -d windows               # or -d linux
dart run build_runner build          # regenerate lib/utils/database.g.dart after changing tables in database.dart
flutter test                         # single test: flutter test test/widget_test.dart --plain-name "<test name>"
```

`test/widget_test.dart` is still the default Flutter counter template, so it fails against the real app. There are no meaningful tests yet.

Release build for the Pi (one-time setup: `flutter pub global activate flutterpi_tool`):

```bash
flutter build linux
flutterpi_tool build --arch=arm64 --cpu=pi4 --release
scp -r build/flutter_assets/ <user>@<pi>:/home/<user>/kplay
```

## Runtime dependencies (external processes)

The app shells out to these programs. They must be on PATH, or at the hardcoded Windows paths:

- **VLC**: the audio backend. Windows path: `C:\Program Files\VideoLAN\VLC\vlc.exe`.
- **curl** (`curl.exe` on Windows): all VLC control goes through it.
- **exiftool**: tag metadata and embedded cover art.
- **ffprobe** (ffmpeg): fallback when exiftool gives no track duration.
- **Chrome** (Windows only, hardcoded path): opens YouTube and YT Music.

## Architecture

**Audio backend (`lib/utils/audio_player_state.dart`).** `AudioPlayerState` is an all-static singleton. On startup it launches VLC as a detached process with its HTTP interface (`-I http`) and a random password, generated per run and shown on the System page. It then polls `http://localhost:8080/requests/status.json` with curl every 500 ms. Each poll result is parsed into `AudioBackendState`, which updates static `ValueNotifier`s that the UI listens to. Every command (play, pause, next, seek, enqueue, delete) is a curl call that passes a `command=` query parameter. To load a playlist, the app writes an `.m3u8` file to the app cache directory and enqueues it. It then reads `playlist.json` and maps VLC's leaf playlist IDs to DB tracks by position. That mapping (`PlaylistEntry.playlistId`) is how `selectTrack` and `removeTrackFromPlaylist` address individual tracks.

**Database (`lib/utils/database.dart`, Drift/SQLite).** The tables are base folders, tracks, playlists and a playlist-tracks join table. A special playlist titled `"all"` is created by `databaseCheck()`, and every track belongs to it. `getAllTracks()` and `getFavoriteTracks()` query through that playlist. Favorites are an `isFavorite` column on tracks, not a separate playlist. `MutableTrack` is the app-side copy of a `TableTrack`; only `isFavorite` can change. `schemaVersion` is 1 and there are no migration steps, so a schema change breaks existing on-device DBs unless you add a migration (the DB file is currently named `kplay_db4`). `docs/db_structure.txt` is outdated and does not match the Drift tables.

**Library scan (`lib/utils/file_helper.dart`).** The Settings page triggers `getAllMetaData()`. It walks each base folder for the enabled extensions (.m4a/.mp3/.ogg/.opus/.flac) and reads tags with exiftool. When tags are missing, it parses the filename (`Artist - Title (Album)`) or uses the parent folder name. `insertTracks()` then syncs the DB: it deletes tracks whose paths disappeared, inserts new ones (adding them to `"all"`), and updates existing ones by path. Cover art is not stored in the DB; it is read on demand with `exiftool -b -Picture/-coverart`.

**UI state flow (`lib/main.dart`).** A global `late AppDatabase appdb` is set in `main()`. `_KPlayState` owns the shared `ValueNotifier`s: all and favorite track lists, playlist type, current track and cover image. It passes them down to the four pages (Player, Browser/Playlist, Settings, System) chosen through a bottom `NavigationBar`. Changing the track lists or the playlist type calls `_populatePlayerPlaylist`. That method waits up to 3 minutes for VLC to come up, then pushes the list to VLC, turns on shuffle, and advances and pauses. The current track is derived from VLC's `currentplid` through the poll loop, not set directly by the UI.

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
