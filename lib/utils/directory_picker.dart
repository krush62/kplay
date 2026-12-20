import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

class DirectoryPicker extends StatefulWidget {
  final Function(String dir) onDirectorySelected;
  final Function() discard;
  static String? lastDir;

  const DirectoryPicker({super.key, required this.onDirectorySelected, required this.discard});


  @override
  State<DirectoryPicker> createState() => _DirectoryPickerState();
}

typedef FolderShortcut = ({String label, Directory dir, IconData icon});

// Places to start from: the home folder, and where USB drives are mounted (Raspberry Pi OS: /media/<user>),
// or the drives on Windows. Only places that exist are returned. [environment] and [windows] are for tests.
Future<List<FolderShortcut>> folderShortcuts({final Map<String, String>? environment, final bool? windows}) async
{
  final Map<String, String> env = environment ?? Platform.environment;
  final bool isWindows = windows ?? Platform.isWindows;
  final List<FolderShortcut> candidates = <FolderShortcut>[];
  final String? home = homeFolderPath(environment: env, windows: isWindows);
  if (home != null)
  {
    candidates.add((label: "Home", dir: Directory(home), icon: Icons.home));
  }
  if (isWindows)
  {
    for (int letter = "C".codeUnitAt(0); letter <= "Z".codeUnitAt(0); letter++)
    {
      final String drive = "${String.fromCharCode(letter)}:";
      candidates.add((label: drive, dir: Directory("$drive\\"), icon: Icons.storage));
    }
  }
  else
  {
    final String? user = env["USER"];
    if (user != null)
    {
      candidates.add((label: "USB (/media/$user)", dir: Directory("/media/$user"), icon: Icons.usb));
    }
    candidates.add((label: "USB (/media)", dir: Directory("/media"), icon: Icons.usb));
    candidates.add((label: "/mnt", dir: Directory("/mnt"), icon: Icons.storage));
  }
  // All checks at once: on Windows, a missing drive can take a moment to answer.
  final List<bool> exists = await Future.wait(candidates.map((final FolderShortcut place) => place.dir.exists()));
  final List<FolderShortcut> shortcuts = <FolderShortcut>[
    for (int i = 0; i < candidates.length; i++)
      if (exists[i]) candidates[i],
  ];
  // /media only if the user's own USB folder isn't there.
  if (shortcuts.any((final FolderShortcut place) => place.dir.path.startsWith("/media/")))
  {
    shortcuts.removeWhere((final FolderShortcut place) => place.dir.path == "/media");
  }
  return shortcuts;
}

String? homeFolderPath({final Map<String, String>? environment, final bool? windows})
{
  return (environment ?? Platform.environment)[(windows ?? Platform.isWindows) ? "USERPROFILE" : "HOME"];
}

// The subfolders of a folder, or the error that occurred while listing them.
class _DirectoryListing
{
  final List<Directory> subDirs;
  final String? error;

  const _DirectoryListing({required this.subDirs, this.error});
}

class _DirectoryPickerState extends State<DirectoryPicker>
{
  final ValueNotifier<Directory?> currentDir = ValueNotifier<Directory?>(null);
  // null while the current folder is being listed.
  final ValueNotifier<_DirectoryListing?> listing = ValueNotifier<_DirectoryListing?>(null);
  final ValueNotifier<List<FolderShortcut>> shortcuts = ValueNotifier<List<FolderShortcut>>(<FolderShortcut>[]);

  @override
  void initState() {
    super.initState();
    _openStartDirectory();
    // Checking the drives can take a moment on Windows, so the start folder doesn't wait for it.
    folderShortcuts().then((final List<FolderShortcut> places) {
      if (mounted)
      {
        shortcuts.value = places;
      }
    });
  }

  // The last folder opened, or else the home folder.
  Future<void> _openStartDirectory() async
  {
    final String? lastDir = DirectoryPicker.lastDir;
    final String? home = homeFolderPath();
    final Directory startDir;
    if (lastDir != null && await Directory(lastDir).exists())
    {
      startDir = Directory(lastDir);
    }
    else if (home != null && await Directory(home).exists())
    {
      startDir = Directory(home);
    }
    else
    {
      startDir = await getApplicationDocumentsDirectory();
    }
    if (mounted)
    {
      await _openDirectory(startDir);
    }
  }

  // Lists the subfolders without blocking the UI. Folders that can't be read (no permission,
  // unmounted drive) show an error instead, and ".." still works.
  Future<void> _openDirectory(final Directory dir) async
  {
    currentDir.value = dir;
    listing.value = null;
    _DirectoryListing result;
    try
    {
      final List<Directory> subDirs = await dir.list().where((final FileSystemEntity entity) => entity is Directory).cast<Directory>().toList();
      subDirs.sort((final Directory a, final Directory b) => a.path.compareTo(b.path));
      result = _DirectoryListing(subDirs: subDirs);
    }
    on FileSystemException catch (e)
    {
      result = _DirectoryListing(subDirs: <Directory>[], error: e.osError?.message ?? e.message);
    }
    // Ignore the result if another folder was opened in the meantime.
    if (mounted && currentDir.value == dir)
    {
      listing.value = result;
    }
  }

  @override
  void dispose()
  {
    currentDir.dispose();
    listing.dispose();
    shortcuts.dispose();
    super.dispose();
  }

  InkWell _getRow({required final Directory dir, required final Function(Directory dir) onTap, final String? title})
  {
    return InkWell(
      onTap: () {onTap(dir);},
      child: Row(
        children: <Widget>[
          const Icon(Icons.folder, size: 32,),
          const SizedBox(width: 16,),
          Expanded(child: Text(title ?? path.basename(dir.path), style: const TextStyle(fontSize: 32), maxLines: 1, overflow: TextOverflow.ellipsis,),),
        ],
      ),
    );
  }

  void _directorySelected(final Directory dir)
  {
    if (currentDir.value == null || dir.path != currentDir.value?.path)
    {
      DirectoryPicker.lastDir = dir.path;
      _openDirectory(dir);
    }
  }

  @override
  Widget build(final BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ValueListenableBuilder<Directory?>(
            valueListenable: currentDir,
            builder: (final BuildContext context, final Directory? dir, final Widget? child) {
              if (dir == null)
              {
                return const SizedBox.shrink();
              }
              else
              {
                return Text(dir.path, style: const TextStyle(fontSize: 24),);
              }
            },
          ),
          ValueListenableBuilder<List<FolderShortcut>>(
            valueListenable: shortcuts,
            builder: (final BuildContext context, final List<FolderShortcut> places, final Widget? child) {
              if (places.isEmpty)
              {
                return const SizedBox.shrink();
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final FolderShortcut place in places)
                      Padding(
                        padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
                        child: ActionChip(
                          avatar: Icon(place.icon),
                          label: Text(place.label, style: const TextStyle(fontSize: 20),),
                          onPressed: () {_directorySelected(place.dir);},
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          Expanded(
            child: SingleChildScrollView(
              child: ValueListenableBuilder<_DirectoryListing?>(
                valueListenable: listing,
                builder: (final BuildContext context, final _DirectoryListing? dirListing, final Widget? child) {
                  final Directory? dir = currentDir.value;
                  if (dir == null || dirListing == null)
                  {
                    return const Center(child: CircularProgressIndicator(),);
                  }
                  else
                  {
                    final List<Widget> rows = <Widget>[];
                    rows.add(_getRow(dir: dir.parent, onTap: _directorySelected, title: ".."));
                    if (dirListing.error != null)
                    {
                      rows.add(Text("Cannot read this folder: ${dirListing.error}", style: TextStyle(fontSize: 24, color: Theme.of(context).colorScheme.error),));
                    }
                    for (final Directory d in dirListing.subDirs) {
                      rows.add(_getRow(dir: d, onTap: _directorySelected));
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: rows,
                    );
                  }
                },
              ),
            ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: IconButton.filled(
                  onPressed: () {
                    widget.discard();
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.tertiaryContainer,
                  ),
                  icon: const Text("CANCEL", ),
                ),
              ),
              const SizedBox(width: 16,),
              Expanded(
                child: ValueListenableBuilder<_DirectoryListing?>(
                  valueListenable: listing,
                  builder: (final BuildContext context, final _DirectoryListing? dirListing, final Widget? child) {
                    final Directory? dir = currentDir.value;
                    if (dir == null)
                    {
                      return const SizedBox.shrink();
                    }
                    else
                    {
                      // A folder that can't be read can't be scanned either.
                      final bool usable = dirListing != null && dirListing.error == null;
                      return IconButton.filled(
                        onPressed: usable ? () {
                          widget.onDirectorySelected(dir.path);
                        } : null,
                        style: IconButton.styleFrom(
                          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                        ),
                        icon: const Text("USE THIS FOLDER"),
                      );
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
