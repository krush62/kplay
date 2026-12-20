import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/database.dart';
import 'package:kplay/utils/file_helper.dart';
import 'package:path/path.dart' as p;

// The test files are empty, so exiftool (if installed) finds no tags and the
// metadata falls back to the file and folder names.
void main()
{
  late Directory library;

  setUp(() async
  {
    library = await Directory.systemTemp.createTemp('kplay_scan_test');
  });

  tearDown(() async
  {
    await library.delete(recursive: true);
  });

  Future<List<TableTracksCompanion>> scan({required final String folder, final List<String> extensions = const <String>['.mp3'], final bool recursive = true, final Map<String, FileStamp> knownFiles = const <String, FileStamp>{}})
  {
    return getAllMetaData(extensions: extensions, baseFolders: <TableBaseFolder>[TableBaseFolder(id: 1, title: folder)], recursive: recursive, updateLabelNotifier: ValueNotifier<String?>(null), knownFiles: knownFiles);
  }

  Future<void> createFile(final String relativePath) async
  {
    await File(p.join(library.path, relativePath)).create(recursive: true);
  }

  Set<String> names(final List<TableTracksCompanion> tracks)
  {
    return tracks.map((final TableTracksCompanion t) => p.basename(t.path.value)).toSet();
  }

  test('matches extensions in any letter case', () async
  {
    await createFile('a.mp3');
    await createFile('B.MP3');
    await createFile('c.Mp3');
    await createFile('d.flac');
    expect(names(await scan(folder: library.path)), <String>{'a.mp3', 'B.MP3', 'c.Mp3'});
  });

  test('only descends into subfolders when recursive', () async
  {
    await createFile('top.mp3');
    await createFile(p.join('sub', 'deep.mp3'));
    expect(names(await scan(folder: library.path)), <String>{'top.mp3', 'deep.mp3'});
    expect(names(await scan(folder: library.path, recursive: false)), <String>{'top.mp3'});
  });

  test('scans files under overlapping base folders only once', () async
  {
    await createFile(p.join('inner', 'song.mp3'));
    final List<TableTracksCompanion> tracks = await getAllMetaData(
      extensions: <String>['.mp3'],
      baseFolders: <TableBaseFolder>[TableBaseFolder(id: 1, title: library.path), TableBaseFolder(id: 2, title: p.join(library.path, 'inner'))],
      recursive: true,
      updateLabelNotifier: ValueNotifier<String?>(null),
    );
    expect(tracks.length, 1);
    expect(tracks.single.baseFolderId.value, 1);
  });

  test('skips files whose size and modification time did not change', () async
  {
    await createFile('a.mp3');
    await createFile('b.mp3');
    final List<TableTracksCompanion> firstScan = await scan(folder: library.path);
    final Map<String, FileStamp> knownFiles = <String, FileStamp>{
      for (final TableTracksCompanion t in firstScan) t.path.value: (modified: t.fileModified.value, size: t.fileSize.value),
    };
    final FileStat stat = await File(p.join(library.path, 'a.mp3')).stat();
    expect(knownFiles[p.join(library.path, 'a.mp3')], (modified: stat.modified.millisecondsSinceEpoch, size: 0));

    expect(await scan(folder: library.path, knownFiles: knownFiles), isEmpty);

    await File(p.join(library.path, 'b.mp3')).writeAsBytes(<int>[1, 2, 3]);
    final List<TableTracksCompanion> rescan = await scan(folder: library.path, knownFiles: knownFiles);
    expect(names(rescan), <String>{'b.mp3'});
    expect(rescan.single.fileSize.value, 3);
  });

  test('throws when the base folder is missing', ()
  {
    expect(scan(folder: p.join(library.path, 'missing')), throwsA(isA<FileSystemException>()));
  });

  test('falls back to "Artist - Title (Album)" file names', () async
  {
    await createFile('Some Artist - Some Title (Some Album).mp3');
    final TableTracksCompanion track = (await scan(folder: library.path)).single;
    expect(track.artist.value, 'Some Artist');
    expect(track.title.value, 'Some Title');
    expect(track.album.value, 'Some Album');
    expect(track.albumArtist.value, 'Some Album Team');
    expect(track.isFavorite.value, isFalse);
  });

  group('trackInfoFromTags', ()
  {
    test('uses the album artist and year tags of the format', ()
    {
      final ExtendedTrackInfo mp3 = trackInfoFromTags(path: '/m/a.mp3', tags: <String, String>{'title': 'T', 'artist': 'A', 'album': 'L', 'band': 'B', 'albumartist': 'not for mp3', 'recordingtime': '2019-05-01'});
      expect(<Object?>[mp3.title, mp3.artist, mp3.album, mp3.albumArtist, mp3.pubYear], <Object?>['T', 'A', 'L', 'B', 2019]);

      final ExtendedTrackInfo m4a = trackInfoFromTags(path: '/m/a.M4A', tags: <String, String>{'band': 'not for m4a', 'albumartist': 'B', 'contentcreatedate': '2018:05:01 07:00:00Z', 'date': '1999'});
      expect(<Object?>[m4a.albumArtist, m4a.pubYear], <Object?>['B', 2018]);

      final ExtendedTrackInfo flac = trackInfoFromTags(path: '/m/a.flac', tags: <String, String>{'albumartist': 'B', 'date': '2017'});
      expect(<Object?>[flac.albumArtist, flac.pubYear], <Object?>['B', 2017]);
    });

    test('prefers Year over RecordingTime for mp3', ()
    {
      expect(trackInfoFromTags(path: '/m/a.mp3', tags: <String, String>{'year': '2001', 'recordingtime': '2019'}).pubYear, 2001);
    });

    test('takes the duration from exiftool except for Ogg Vorbis and Opus', ()
    {
      expect(trackInfoFromTags(path: '/m/a.mp3', tags: <String, String>{'duration': '205.97'}).duration, 206);
      expect(trackInfoFromTags(path: '/m/a.flac', tags: <String, String>{'duration': '75'}).duration, 75);
      expect(trackInfoFromTags(path: '/m/a.ogg', tags: <String, String>{'duration': '13.18'}).duration, null);
      expect(trackInfoFromTags(path: '/m/a.opus', tags: <String, String>{'duration': '75'}).duration, null);
    });

    test('treats blank values and unreadable years as missing', ()
    {
      final ExtendedTrackInfo info = trackInfoFromTags(path: '/m/a.mp3', tags: <String, String>{'title': '  ', 'year': 'unknown'});
      expect(info.title, null);
      expect(info.pubYear, null);
    });

    test('returns nothing for other formats', ()
    {
      final ExtendedTrackInfo info = trackInfoFromTags(path: '/m/a.wav', tags: <String, String>{'title': 'T'});
      expect(info.title, null);
    });
  });

  test('falls back to the folder name without " - " in the file name', () async
  {
    await createFile(p.join('My Album', 'Song.mp3'));
    final TableTracksCompanion track = (await scan(folder: library.path)).single;
    expect(track.title.value, 'Song');
    expect(track.album.value, 'My Album');
    expect(track.albumArtist.value, isNot(contains('null')));
  });
}
