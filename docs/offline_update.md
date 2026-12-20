# Updating kplay on an Offline Raspberry Pi

This guide brings a new kplay version to a Pi that has no network access, on a USB stick. Steps marked **One time** are only needed when updating from the June 2025 version (the one with the YouTube buttons on the System page). Skip them for later updates.

You need:
- a PC with internet access
- a USB stick formatted as FAT32 or exFAT
- a USB keyboard for the Pi

## What changes on the Pi

| What | Change |
|---|---|
| `~/kplay/flutter_assets` | replaced by the new version |
| Library database | upgraded automatically at the first start. **The old version can't open it afterwards**, so step 4 backs it up. |
| `~/bin/startup.sh` | **One time:** replaced. It no longer starts the gesture watcher or Chromium. |
| `~/bin/gesture_detect.py`, `switch_to_chrome.sh`, `switch_from_chrome.sh` | **One time:** no longer used. Step 4 moves them into the backup. |
| `~/.bash_profile`, `config.txt` | unchanged |
| Installed packages | nothing new: VLC, ExifTool, FFmpeg and SQLite are already installed |

## 1. Get the new version (on the PC)

### Option A: GitHub release
1. Set a new version in `pubspec.yaml`, e.g. `version: 1.1.0+2`. The System page shows it, so you can see that the update worked. Commit and push.
2. Push a tag with the same version:
   ```bash
   git tag v1.1.0
   git push origin v1.1.0
   ```
3. On GitHub, open *Actions*. The *Release* workflow runs the tests and builds the app. This takes several minutes.
4. When it has finished, the release `v1.1.0` has the file `kplay-v1.1.0.tar.gz`. Download it.

If the workflow fails, use option B.

### Option B: Build on the Linux machine
The build needs Flutter 3.47.x. Older versions lack the Dart 3.13 that the project's `pubspec.lock` needs, and on Flutter 3.50 `flutterpi_tool` can't be installed yet ([flutterpi_tool issue #103](https://github.com/ardera/flutterpi_tool/issues/103)), so don't run `flutter upgrade`. Check the version with `flutter --version`. If it isn't 3.47.x, switch to 3.47.9 (`~/flutter` is where the README installs Flutter):
```bash
cd ~/flutter
git fetch --tags
git checkout 3.47.9
flutter --version
flutter pub global activate flutterpi_tool 0.13.0
```
Then build:
```bash
cd kplay                 # the project folder, updated with git pull or copied from the development machine
flutter pub get
flutter build linux
flutterpi_tool build --arch=arm64 --cpu=pi4 --release
mkdir -p dist
rm -rf dist/flutter_assets
cp -a build/flutter-pi/pi4-64 dist/flutter_assets
tar -czf kplay-update.tar.gz -C dist flutter_assets
```
`flutterpi_tool` writes the bundle to `build/flutter-pi/pi4-64`, and the archive must contain it as `flutter_assets/` at its top level. `tar -tzf kplay-update.tar.gz | head -3` shows it.

## 2. Prepare the USB stick (on the PC)

Copy these to the stick:
- the archive from step 1
- **One time:** `example_scripts/startup.sh` from the repository. It keeps Linux line endings, even in a Windows checkout.

Copy the archive, not an unpacked `flutter_assets` folder: FAT32 and exFAT don't keep Linux file permissions, and the archive does.

## 3. Stop kplay (on the Pi)

1. Plug in the USB keyboard.
2. On the System page, tap *Exit*. kplay and VLC end, and the command prompt appears on the screen. You're logged in automatically.
3. **One time:** stop the gesture watcher, which the old `startup.sh` started in the background:
   ```bash
   pkill -f gesture_detect.py
   ```
4. Check that nothing is left. This should print nothing:
   ```bash
   pgrep -af "flutter-pi|vlc|gesture_detect"
   ```

## 4. Mount the stick and back up

Raspberry Pi OS Lite doesn't mount USB sticks by itself. Find the stick, usually `sda` with the partition `sda1`:
```bash
lsblk -o NAME,SIZE,FSTYPE,LABEL
sudo mkdir -p /mnt/usb
sudo mount /dev/sda1 /mnt/usb
ls /mnt/usb
```

Find the library database:
```bash
find ~/.local/share -name 'kplay_db4*'
```
It's normally `~/.local/share/flutter-pi/kplay_db4.sqlite`. If `find` shows another folder, use that folder in the next command and in the rollback.

Back up the database folder, the app and the old scripts:
```bash
mkdir -p ~/kplay_backup
cp -a ~/.local/share/flutter-pi ~/kplay_backup/
mv ~/kplay/flutter_assets ~/kplay_backup/
cp -a ~/bin/startup.sh ~/kplay_backup/
```
**One time:** move the scripts that are no longer used:
```bash
mv ~/bin/gesture_detect.py ~/bin/switch_to_chrome.sh ~/bin/switch_from_chrome.sh ~/kplay_backup/
```
Put a copy of the backup on the stick as well:
```bash
tar -czf /mnt/usb/kplay_backup.tar.gz -C ~ kplay_backup
```

## 5. Install the new version

Use the file name of your archive:
```bash
tar -xzf /mnt/usb/kplay-v1.1.0.tar.gz -C ~/kplay
ls ~/kplay/flutter_assets
```
The folder must exist and must not be empty. Warnings like "time stamp … is in the future" are harmless: the Pi has no clock battery and no network time, so its clock may be behind.

**One time:** install the new startup script:
```bash
cp /mnt/usb/startup.sh ~/bin/startup.sh
chmod +x ~/bin/startup.sh
cat ~/bin/startup.sh
```
It should show only these lines:
```bash
#!/bin/bash

echo "Starting application"
pgrep -f flutter-pi > /dev/null || flutter-pi --release ~/kplay/flutter_assets/
echo "finished application"

exit 0
```

Unmount the stick, then restart:
```bash
sudo umount /mnt/usb
sudo reboot
```

## 6. The first start

- The database upgrade happens automatically and takes only a moment.
- **One time:** the old database has no file sizes and dates, so the first library scan reads every file once with ExifTool. It runs in the background while you use the player, and for a large library it can take a while. When it has finished, a message like "Library updated: 1234 changed" appears. Later starts only read new or changed files, and show a message only when something changed.
- If the Pi is switched off during the scan, nothing breaks: the scan writes to the database only once, at the end. The next start scans again.

Check that everything works:
- The System page shows the new version (e.g. "Version: 1.1.0+2") and a Reboot button.
- The Browser shows album headers and an A–Z strip. Tapping an album header plays that album.
- On the Settings page, check *Recursive* and the *Extensions* once. They're now saved, and they start with all file types and *Recursive* on.
- Play a track, then tap Reboot on the System page and confirm. After the restart, the same track waits paused at the same position.

## 7. Clean up (optional, later)

Once the new version has run well for a while, delete the backup:
```bash
rm -r ~/kplay_backup
```

**One time:** Chromium, X and the gesture watcher's Python package are no longer used. They do no harm, so remove them only if you need the space. Without network you can't install them again.
```bash
sudo apt purge chromium xorg xterm python3-evdev
sudo apt autoremove --purge
```
`apt` lists the packages it will remove and asks before it does. Read the list before you answer.

## If kplay doesn't start

The new version comes with a newer Flutter engine, which the Pi's own `flutter-pi` program runs, as it ran the old one. If the command prompt shows an error after the restart instead of kplay, the Pi's `flutter-pi` may be too old for the new engine.

The archive also contains a newer `flutter-pi`, but it needs GStreamer and Vulkan libraries that the original setup didn't install. Check whether the Pi has them:
```bash
ldd ~/kplay/flutter_assets/flutter-pi | grep "not found"
```
- If this prints nothing, try the newer `flutter-pi`: `~/kplay/flutter_assets/flutter-pi --release ~/kplay/flutter_assets/`. If kplay starts, keep using it: run `nano ~/bin/startup.sh` and, on the line that starts kplay, change `|| flutter-pi --release` to `|| ~/kplay/flutter_assets/flutter-pi --release`.
- If it lists missing libraries, they can't be installed without network. Roll back as described below.

## Rolling back

If the new version doesn't work, go back to the old one. The database backup must be restored as well, because the old version can't open the upgraded database. Changes made since the update, such as new favorites, are lost.

1. Plug in the keyboard. Tap *Exit* on the System page and confirm. If kplay didn't start at all, the command prompt is already there.
2. Restore the backup:
   ```bash
   pkill flutter-pi; pkill vlc
   rm -r ~/kplay/flutter_assets ~/.local/share/flutter-pi
   cp -a ~/kplay_backup/flutter_assets ~/kplay/
   cp -a ~/kplay_backup/flutter-pi ~/.local/share/
   cp -a ~/kplay_backup/startup.sh ~/bin/
   ```
3. **One time:** bring back the old scripts:
   ```bash
   cp -a ~/kplay_backup/gesture_detect.py ~/kplay_backup/switch_to_chrome.sh ~/kplay_backup/switch_from_chrome.sh ~/bin/
   ```
4. Restart: `sudo reboot`

If `~/kplay_backup` is gone, unpack the copy from the stick first: `tar -xzf /mnt/usb/kplay_backup.tar.gz -C ~` (mount the stick as in step 4).
