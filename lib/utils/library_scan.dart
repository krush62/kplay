import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/file_helper.dart';

// The file types the Settings page offers. All are scanned until the user unticks one.
const List<String> scanExtensions = <String>[".flac", ".m4a", ".mp3", ".ogg", ".opus"];
const String _settingExtensions = "scan.extensions";
const String _settingRecursive = "scan.recursive";

typedef ScanSettings = ({Set<String> extensions, bool recursive});

// What a scan changed in the library.
typedef ScanResult = ({int added, int updated, int removed});

// Thrown when the scan read the files but the database could not be updated. The database is then unchanged.
class LibraryUpdateException implements Exception
{
  const LibraryUpdateException();
}

Future<ScanSettings> loadScanSettings(final AppDatabase db) async
{
  final String? extensions = await db.getSetting(_settingExtensions);
  final String? recursive = await db.getSetting(_settingRecursive);
  return (
    extensions: (extensions == null) ? scanExtensions.toSet() : extensions.split(",").where(scanExtensions.contains).toSet(),
    recursive: recursive == null || recursive == "true",
  );
}

Future<void> saveScanSettings(final AppDatabase db, final ScanSettings settings) async
{
  await db.setSetting(_settingExtensions, scanExtensions.where(settings.extensions.contains).join(","));
  await db.setSetting(_settingRecursive, settings.recursive.toString());
}

// One scan at a time: a refresh from Settings during the start-up scan waits for it instead of writing the same tracks twice.
Future<void> _lastScan = Future<void>.value();

// Scans the base folders with the saved scan settings and syncs the database (see getAllMetaData and insertTracks).
// [status] gets progress labels for the Settings page. Throws a FileSystemException if a base folder can't be read,
// and a LibraryUpdateException if the database can't be updated; the library is unchanged in both cases.
Future<ScanResult> scanLibrary({required final AppDatabase db, final ValueNotifier<String?>? status})
{
  final Future<ScanResult> scan = _lastScan.then((final void _) => _scan(db: db, status: status ?? ValueNotifier<String?>(null)));
  _lastScan = scan.then((final ScanResult _) {}, onError: (final Object _) {});
  return scan;
}

Future<ScanResult> _scan({required final AppDatabase db, required final ValueNotifier<String?> status}) async
{
  final ScanSettings settings = await loadScanSettings(db);
  final List<TableBaseFolder> baseFolders = await db.select(db.tableBaseFolders).get();
  final Map<String, FileStamp> before = await db.getFileStamps();
  // Only new and changed files are read, so every scanned track is either added or updated.
  final List<TableTracksCompanion> tracks = await getAllMetaData(extensions: settings.extensions.toList(), baseFolders: baseFolders, recursive: settings.recursive, updateLabelNotifier: status, knownFiles: before);
  status.value = "Updating database...";
  if (!await db.insertTracks(tracks: tracks))
  {
    throw const LibraryUpdateException();
  }
  final Set<String> after = (await db.getFileStamps()).keys.toSet();
  final int updated = tracks.where((final TableTracksCompanion track) => before.containsKey(track.path.value)).length;
  return (
    added: tracks.length - updated,
    updated: updated,
    removed: before.keys.where((final String path) => !after.contains(path)).length,
  );
}

bool scanChangedLibrary(final ScanResult result)
{
  return result.added + result.updated + result.removed > 0;
}

String describeScanResult(final ScanResult result)
{
  final List<String> parts = <String>[
    if (result.added > 0) "${result.added} added",
    if (result.updated > 0) "${result.updated} changed",
    if (result.removed > 0) "${result.removed} removed",
  ];
  return parts.isEmpty ? "The library is up to date" : "Library updated: ${parts.join(", ")}";
}
