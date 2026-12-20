import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/database.dart';
import 'package:path/path.dart' as p;

void main()
{
  late Directory tempDir;
  late AppDatabase db;
  late int folderId;

  setUpAll(()
  {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async
  {
    tempDir = await Directory.systemTemp.createTemp('kplay_db_test');
    db = AppDatabase(NativeDatabase.memory());
    expect(await db.databaseCheck(), isTrue);
    expect(await db.insertBaseFolder(tempDir.path), isTrue);
    folderId = (await db.select(db.tableBaseFolders).get()).single.id;
  });

  tearDown(() async
  {
    await db.close();
    await tempDir.delete(recursive: true);
  });

  Future<String> createFile(final String name) async
  {
    final File file = await File(p.join(tempDir.path, name)).create();
    return file.path;
  }

  TableTracksCompanion scanned(final String path, {final String title = 'Title'})
  {
    return TableTracksCompanion.insert(baseFolderId: folderId, path: path, title: title, album: 'Album', artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: false);
  }

  Future<List<String>> trackNames() async
  {
    return (await db.getAllTracks()).map((final TableTrack t) => p.basename(t.path)).toList()..sort();
  }

  test('new tracks are added to the "all" playlist', () async
  {
    final String a = await createFile('a.mp3');
    final String b = await createFile('b.mp3');
    expect(await db.insertTracks(tracks: <TableTracksCompanion>[scanned(a), scanned(b)]), isTrue);
    expect(await trackNames(), <String>['a.mp3', 'b.mp3']);
  });

  test('a rescan keeps favorites and updates the other fields', () async
  {
    final String a = await createFile('a.mp3');
    await db.insertTracks(tracks: <TableTracksCompanion>[scanned(a)]);
    final TableTrack track = (await db.getAllTracks()).single;
    expect((await db.toggleFavorite(track.id, false))?.isFavorite, isTrue);

    await db.insertTracks(tracks: <TableTracksCompanion>[scanned(a, title: 'New Title')]);
    final TableTrack rescanned = (await db.getAllTracks()).single;
    expect(rescanned.isFavorite, isTrue);
    expect(rescanned.title, 'New Title');
    expect((await db.getFavoriteTracks()).single.id, track.id);
  });

  test('a rescan removes tracks whose file is gone but keeps unscanned existing files', () async
  {
    final String kept = await createFile('kept.flac');
    final String gone = await createFile('gone.mp3');
    final String found = await createFile('found.mp3');
    await db.insertTracks(tracks: <TableTracksCompanion>[scanned(kept), scanned(gone), scanned(found)]);
    await File(gone).delete();

    // e.g. ".flac" unticked in the settings: only found.mp3 is scanned.
    expect(await db.insertTracks(tracks: <TableTracksCompanion>[scanned(found)]), isTrue);
    expect(await trackNames(), <String>['found.mp3', 'kept.flac']);
  });

  test('deleteTrack removes the track and its playlist entry', () async
  {
    final String a = await createFile('a.mp3');
    final String b = await createFile('b.mp3');
    await db.insertTracks(tracks: <TableTracksCompanion>[scanned(a), scanned(b)]);
    final TableTrack trackA = (await db.getAllTracks()).firstWhere((final TableTrack t) => t.path == a);

    expect(await db.deleteTrack(MutableTrack.fromTableTrack(trackA)), isTrue);
    expect(await trackNames(), <String>['b.mp3']);
    expect(await (db.select(db.tableTracks)..where((final $TableTracksTable t) => t.id.equals(trackA.id))).get(), isEmpty);
    expect(await (db.select(db.tablePlaylistTracks)..where((final $TablePlaylistTracksTable t) => t.trackId.equals(trackA.id))).get(), isEmpty);
  });

  test('deleteBaseFolder removes the folder with all its tracks', () async
  {
    final String a = await createFile('a.mp3');
    await db.insertTracks(tracks: <TableTracksCompanion>[scanned(a)]);
    final TableBaseFolder folder = (await db.select(db.tableBaseFolders).get()).single;

    expect(await db.deleteBaseFolder(folder), isTrue);
    expect(await db.getAllTracks(), isEmpty);
    expect(await db.select(db.tableBaseFolders).get(), isEmpty);
  });
}
