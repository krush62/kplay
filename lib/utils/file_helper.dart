

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/helpers.dart';
import 'package:path/path.dart' as p;


class SimpleTrackInfo {
  final String album;
  final String artist;
  final String title;

  SimpleTrackInfo({required this.album, required this.artist, required this.title});
}

class ExtendedTrackInfo {
  String? title;
  String? album;
  String? artist;
  String? albumArtist;
  int? pubYear;
  int? duration;
}

SimpleTrackInfo _extractTrackInfo(final String filePath)
{
  String fileName = filePath.split(Platform.pathSeparator).last;
  fileName = fileName.substring(0, fileName.lastIndexOf('.'));
  final int dashIndex = fileName.indexOf(' - ');
  if (dashIndex == -1) {
    final String directoryPath = Directory(filePath).parent.path;
    return SimpleTrackInfo(
        album: directoryPath.split(Platform.pathSeparator).last,
        artist: "${directoryPath.split(Platform.pathSeparator).last} Team",
        title: fileName,);
  }
  final String artist = fileName.substring(0, dashIndex).trim();
  final String titleWithAlbum = fileName.substring(dashIndex + 3).trim(); //+3 to remove ' - '
  String album = "";
  String title = "";
  final int lastOpenParenthesis = titleWithAlbum.lastIndexOf('(');
  if (lastOpenParenthesis != -1)
  {
    final int lastCloseParenthesis = titleWithAlbum.lastIndexOf(')');
    if (lastCloseParenthesis > lastOpenParenthesis)
    {
      album = titleWithAlbum.substring(lastOpenParenthesis + 1, lastCloseParenthesis).trim();
      title = titleWithAlbum.substring(0, lastOpenParenthesis).trim();
    }
  }
  if (album.isEmpty)
  {
    final String directoryPath = Directory(filePath).parent.path;
    album = directoryPath.split(Platform.pathSeparator).last;
    title = titleWithAlbum.trim();
  }

  return SimpleTrackInfo(album: album, artist:artist, title: title);
}

Future<Uint8List?> getImageForTrack({required final String path}) async
{
  Uint8List? imageData;

  final Map<String, String>
  extensionMap = <String, String>{
    ".m4a": "coverart",
    ".mp3": "Picture",
    ".ogg": "Picture",
    ".opus": "Picture",
    ".flac": "Picture",
  };
  final String extension = p.extension(path).toLowerCase();
  if (extensionMap.containsKey(extension))
  {
    final String arg = extensionMap[extension]!;
    try
    {
      final ProcessResult exifToolResult = await Process.run("exiftool", <String>["-b", "-$arg", path], stdoutEncoding: null);

      // Without cover art exiftool succeeds with empty output; that must show the placeholder, not a broken image.
      if (exifToolResult.exitCode == 0 && exifToolResult.stdout is Uint8List && (exifToolResult.stdout as Uint8List).isNotEmpty)
      {
        imageData = exifToolResult.stdout as Uint8List;
      }

    }
    catch (e)
    {
      stdout.writeln("Error reading image for file $path");
    }
  }


  return imageData;

}

// The tags exiftool reads for one audio format. Where a list has several tags, the first one present wins.
class _FormatTags
{
  final List<String> albumArtist;
  final List<String> year;
  // exiftool's Duration is exact for these formats. For Ogg Vorbis it is wrong and Opus has none, so those use ffprobe.
  final bool durationFromExiftool;

  const _FormatTags({required this.albumArtist, required this.year, required this.durationFromExiftool});
}

const Map<String, _FormatTags> _formatTags = <String, _FormatTags>{
  ".mp3": _FormatTags(albumArtist: <String>["Band"], year: <String>["Year", "RecordingTime"], durationFromExiftool: true),
  ".m4a": _FormatTags(albumArtist: <String>["AlbumArtist"], year: <String>["ContentCreateDate"], durationFromExiftool: true),
  ".ogg": _FormatTags(albumArtist: <String>["AlbumArtist"], year: <String>["Date"], durationFromExiftool: false),
  ".opus": _FormatTags(albumArtist: <String>["AlbumArtist"], year: <String>["Date"], durationFromExiftool: false),
  ".flac": _FormatTags(albumArtist: <String>["AlbumArtist"], year: <String>["Date"], durationFromExiftool: true),
};

const List<String> _exiftoolTags = <String>["Title", "Artist", "Album", "Band", "AlbumArtist", "Year", "RecordingTime", "ContentCreateDate", "Date"];

// Files per exiftool run: few enough to show progress, many enough that starting exiftool doesn't dominate.
const int _exiftoolChunkSize = 200;

// Turns the tags exiftool read for a file (names in lower case) into track info. Tags the file's format
// doesn't use are ignored, and blank values count as missing.
@visibleForTesting
ExtendedTrackInfo trackInfoFromTags({required final String path, required final Map<String, String> tags})
{
  final ExtendedTrackInfo info = ExtendedTrackInfo();
  final _FormatTags? format = _formatTags[p.extension(path).toLowerCase()];
  if (format == null)
  {
    return info;
  }

  String? firstTag(final List<String> names)
  {
    for (final String name in names)
    {
      final String? value = tags[name.toLowerCase()]?.trim();
      if (value != null && value.isNotEmpty)
      {
        return value;
      }
    }
    return null;
  }

  info.title = firstTag(<String>["Title"]);
  info.artist = firstTag(<String>["Artist"]);
  info.album = firstTag(<String>["Album"]);
  info.albumArtist = firstTag(format.albumArtist);
  // Dates come as "2019", "2019:05:01" or "2019-05-01T07:00:00Z"; the year is the first four digits.
  final String? year = firstTag(format.year);
  if (year != null)
  {
    final RegExpMatch? match = RegExp(r'\d{4}').firstMatch(year);
    if (match != null)
    {
      info.pubYear = int.parse(match.group(0)!);
    }
  }
  if (format.durationFromExiftool)
  {
    // Requested as Duration# (seconds as a number) instead of the formatted "0:03:25", which is rounded too.
    info.duration = double.tryParse(firstTag(<String>["Duration"]) ?? "")?.round();
  }
  return info;
}

// Reads the tags of many files with a single exiftool run. Returns the tags (names in lower case) per path;
// files exiftool can't read get no entry, and without exiftool the result is empty.
Future<Map<String, Map<String, String>>> _readTags(final List<String> paths) async
{
  final Map<String, Map<String, String>> tagsByPath = <String, Map<String, String>>{};
  // exiftool reports the paths with '/' on Windows, so match them normalized.
  final Map<String, String> pathByNormalized = <String, String>{
    for (final String path in paths) p.normalize(path): path,
  };
  try
  {
    // The file list goes through stdin ("-@ -"): no command line length limit, and with
    // "-charset filename=utf8" names with non-ASCII characters also work on Windows.
    // JSONQ quotes all values, so a title like "1.50" isn't turned into the number 1.5.
    final Process process = await Process.start("exiftool", <String>[
      "-json", "-api", "StructFormat=JSONQ", "-charset", "filename=utf8",
      for (final String tag in _exiftoolTags) "-$tag",
      "-Duration#",
      "-@", "-",
    ],);
    final Future<String> output = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
    final Future<void> errors = process.stderr.drain<void>();
    process.stdin.add(utf8.encode(paths.join("\n")));
    await process.stdin.close();
    final String json = await output;
    await errors;
    // exiftool exits with 1 if some files could not be read, but still prints the others.
    await process.exitCode;

    final dynamic decoded = jsonDecode(json.isEmpty ? "[]" : json);
    if (decoded is List<dynamic>)
    {
      for (final dynamic entry in decoded)
      {
        if (entry is Map<String, dynamic> && entry["SourceFile"] is String)
        {
          final String? path = pathByNormalized[p.normalize(entry["SourceFile"] as String)];
          if (path != null)
          {
            tagsByPath[path] = <String, String>{
              for (final MapEntry<String, dynamic> tag in entry.entries)
                if (tag.key != "SourceFile") tag.key.toLowerCase(): tag.value.toString(),
            };
          }
        }
      }
    }
  }
  on ProcessException
  {
    stdout.writeln("exiftool could not be started, using file names only");
  }
  on FormatException
  {
    stdout.writeln("Could not read the exiftool output");
  }
  return tagsByPath;
}

Future<int?> _readDurationWithFfprobe(final String path) async
{
  try
  {
    final ProcessResult ffProbeResult = await Process.run("ffprobe", <String>["-v", "error", "-show_entries", "format=duration", "-of", "default=noprint_wrappers=1:nokey=1", path]);
    if (ffProbeResult.exitCode == 0)
    {
      return double.tryParse(ffProbeResult.stdout.toString().trim())?.toInt();
    }
  }
  on ProcessException
  {
    // ffprobe is not installed.
  }
  return null;
}

// Scans the base folders and reads the tags of new and changed files. A file whose size and modification
// time match its entry in [knownFiles] is skipped and not part of the result.
Future<List<TableTracksCompanion>> getAllMetaData({required final List<String> extensions, required  final List<TableBaseFolder> baseFolders, required final bool recursive, required final ValueNotifier<String?> updateLabelNotifier, final Map<String, FileStamp> knownFiles = const <String, FileStamp>{}}) async
{
  final List<String> pathsToRead = <String>[];
  final Map<String, int> baseFolderIds = <String, int>{};
  final Map<String, FileStamp> stamps = <String, FileStamp>{};
  for (final TableBaseFolder baseFolder in baseFolders)
  {
    updateLabelNotifier.value = 'Looking for changes: "${truncateFront(text: baseFolder.title, maxChars: 64)}"';
    final Set<String> paths = await _getFileListFromFolder(folder: baseFolder.title, recursive: recursive, extensions: extensions);
    for (final String path in paths)
    {
      // Base folders added before overlapping ones were rejected can contain the same file twice.
      if (baseFolderIds.containsKey(path))
      {
        continue;
      }
      final FileStat stat = await File(path).stat();
      if (stat.type == FileSystemEntityType.notFound)
      {
        continue;
      }
      final FileStamp stamp = (modified: stat.modified.millisecondsSinceEpoch, size: stat.size);
      baseFolderIds[path] = baseFolder.id;
      if (knownFiles[path] != stamp)
      {
        pathsToRead.add(path);
        stamps[path] = stamp;
      }
    }
  }

  final List<TableTracksCompanion> tracks = <TableTracksCompanion>[];
  for (int chunkStart = 0; chunkStart < pathsToRead.length; chunkStart += _exiftoolChunkSize)
  {
    updateLabelNotifier.value = "Reading tags: $chunkStart / ${pathsToRead.length} files";
    final List<String> chunk = pathsToRead.sublist(chunkStart, min(chunkStart + _exiftoolChunkSize, pathsToRead.length));
    final Map<String, Map<String, String>> tagsByPath = await _readTags(chunk);
    for (final String path in chunk)
    {
      final SimpleTrackInfo trackInfo = _extractTrackInfo(path);
      final ExtendedTrackInfo exTrack = trackInfoFromTags(path: path, tags: tagsByPath[path] ?? <String, String>{});
      int? duration = exTrack.duration;
      if (duration == null)
      {
        updateLabelNotifier.value = 'Reading duration: "${truncateFront(text: path, maxChars: 64)}"';
        duration = await _readDurationWithFfprobe(path);
        if (duration == null)
        {
          stdout.writeln("Could not determine duration for file $path");
        }
      }
      final String album = exTrack.album ?? trackInfo.album;
      final FileStamp stamp = stamps[path]!;
      tracks.add(TableTracksCompanion.insert(
        baseFolderId: baseFolderIds[path]!,
        title: exTrack.title ?? trackInfo.title,
        artist: exTrack.artist ?? trackInfo.artist,
        album: album,
        albumArtist: exTrack.albumArtist ?? "$album Team",
        path: path,
        pubYear: exTrack.pubYear ?? 1970,
        duration: duration ?? 0,
        isFavorite: false,
        fileModified: Value<int>(stamp.modified),
        fileSize: Value<int>(stamp.size),
      ),);
    }
  }
  return tracks;
}


// Throws a FileSystemException if the base folder itself cannot be read (e.g. an unmounted drive).
// Unreadable subfolders (e.g. lost+found) are skipped.
Future<Set<String>> _getFileListFromFolder({required final String folder, required final bool recursive, required final List<String> extensions}) async
{
  final Set<String> files = <String>{};
  final List<Directory> pendingDirs = <Directory>[Directory(folder)];

  while (pendingDirs.isNotEmpty)
  {
    final Directory dir = pendingDirs.removeLast();
    try
    {
      await for (final FileSystemEntity entity in dir.list(followLinks: false))
      {
        if (entity is File)
        {
          final String extension = p.extension(entity.path).toLowerCase();
          if (extensions.contains(extension))
          {
            files.add(entity.path);
          }
        }
        else if (recursive && entity is Directory)
        {
          pendingDirs.add(entity);
        }
      }
    }
    on FileSystemException
    {
      if (dir.path == folder)
      {
        rethrow;
      }
      stdout.writeln("Skipping unreadable folder ${dir.path}");
    }
  }

  return files;
}

Future<bool> deleteFile({required final String path}) async
{
  try
  {
    final File file = File(path);
    await file.delete();
    return true;
  }
  catch (e)
  {
    return false;
  }

}
