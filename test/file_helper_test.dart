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

  Future<List<TableTracksCompanion>> scan({required final String folder, final List<String> extensions = const <String>['.mp3'], final bool recursive = true})
  {
    return getAllMetaData(extensions: extensions, baseFolders: <TableBaseFolder>[TableBaseFolder(id: 1, title: folder)], recursive: recursive, updateLabelNotifier: ValueNotifier<String?>(null));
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

  test('falls back to the folder name without " - " in the file name', () async
  {
    await createFile(p.join('My Album', 'Song.mp3'));
    final TableTracksCompanion track = (await scan(folder: library.path)).single;
    expect(track.title.value, 'Song');
    expect(track.album.value, 'My Album');
    expect(track.albumArtist.value, isNot(contains('null')));
  });
}
