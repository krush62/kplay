import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/database.dart';
import 'package:path/path.dart' as p;

// The tables of schema version 1, as the app created them before version 2 added file stamps and settings.
const List<String> _schemaV1 = <String>[
  'CREATE TABLE "table_base_folders" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "title" TEXT NOT NULL UNIQUE)',
  'CREATE TABLE "table_tracks" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "base_folder_id" INTEGER NOT NULL REFERENCES table_base_folders (id), "path" TEXT NOT NULL UNIQUE, "title" TEXT NOT NULL, "album" TEXT NOT NULL, "artist" TEXT NOT NULL, "album_artist" TEXT NOT NULL, "pub_year" INTEGER NOT NULL, "duration" INTEGER NOT NULL, "is_favorite" INTEGER NOT NULL CHECK ("is_favorite" IN (0, 1)))',
  'CREATE TABLE "table_playlists" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, "title" TEXT NOT NULL UNIQUE)',
  'CREATE TABLE "table_playlist_tracks" ("playlist_id" INTEGER NOT NULL REFERENCES table_playlists (id), "track_id" INTEGER NOT NULL REFERENCES table_tracks (id), PRIMARY KEY ("playlist_id", "track_id"))',
  "INSERT INTO table_base_folders (id, title) VALUES (1, '/music')",
  "INSERT INTO table_playlists (id, title) VALUES (1, 'all')",
  "INSERT INTO table_tracks VALUES (7, 1, '/music/song.mp3', 'Song', 'Album', 'Artist', 'Album Artist', 2001, 180, 1)",
  'INSERT INTO table_playlist_tracks VALUES (1, 7)',
];

// Opens a database file like the app did with schema version 1.
class _SchemaV1 implements QueryExecutorUser
{
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(final QueryExecutor executor, final OpeningDetails details) async
  {
    await executor.ensureOpen(this);
    for (final String statement in _schemaV1)
    {
      await executor.runCustom(statement);
    }
  }
}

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

  test('a failing sync changes nothing', () async
  {
    final String kept = await createFile('kept.mp3');
    final String gone = await createFile('gone.mp3');
    await db.insertTracks(tracks: <TableTracksCompanion>[scanned(kept), scanned(gone)]);
    await File(gone).delete();

    // The duplicate path makes the insert fail after gone.mp3 was already removed.
    final String newFile = await createFile('new.mp3');
    expect(await db.insertTracks(tracks: <TableTracksCompanion>[scanned(kept, title: 'Changed'), scanned(newFile), scanned(newFile)]), isFalse);
    expect(await trackNames(), <String>['gone.mp3', 'kept.mp3']);
    expect((await db.getAllTracks()).map((final TableTrack t) => t.title), everyElement('Title'));
  });

  test('insertBaseFolder rejects folders that overlap an existing one', () async
  {
    final String outer = tempDir.path;
    final String inner = p.join(outer, 'inner');
    expect(await db.insertBaseFolder(inner), isFalse);
    expect(await db.insertBaseFolder('$outer${p.separator}'), isFalse);
    expect((await db.findOverlappingBaseFolder(inner))?.title, outer);

    final String separate = '${outer}_other';
    expect(await db.findOverlappingBaseFolder(separate), isNull);
    expect(await db.insertBaseFolder(separate), isTrue);
    expect((await db.select(db.tableBaseFolders).get()).length, 2);
  });

  test('getFileStamps returns the stored size and modification time', () async
  {
    final String a = await createFile('a.mp3');
    final TableTracksCompanion track = scanned(a).copyWith(fileModified: const Value<int>(1234), fileSize: const Value<int>(56));
    await db.insertTracks(tracks: <TableTracksCompanion>[track]);
    expect(await db.getFileStamps(), <String, FileStamp>{a: (modified: 1234, size: 56)});
  });

  test('settings are stored and overwritten', () async
  {
    expect(await db.getSetting('scan.recursive'), null);
    await db.setSetting('scan.recursive', 'false');
    await db.setSetting('scan.recursive', 'true');
    expect(await db.getSetting('scan.recursive'), 'true');
  });

  test('a version 1 database is upgraded and keeps its tracks and favorites', () async
  {
    final File file = File(p.join(tempDir.path, 'v1.sqlite'));
    final NativeDatabase v1 = NativeDatabase(file);
    try
    {
      await v1.ensureOpen(_SchemaV1());
    }
    finally
    {
      await v1.close();
    }

    final AppDatabase upgraded = AppDatabase(NativeDatabase(file));
    try
    {
      final TableTrack track = (await upgraded.getAllTracks()).single;
      expect(<Object>[track.id, track.title, track.isFavorite, track.fileModified, track.fileSize], <Object>[7, 'Song', true, 0, 0]);
      expect((await upgraded.getFavoriteTracks()).single.id, 7);
      await upgraded.setSetting('scan.recursive', 'false');
      expect(await upgraded.getSetting('scan.recursive'), 'false');
      expect((await upgraded.customSelect('PRAGMA user_version').getSingle()).read<int>('user_version'), 2);
    }
    finally
    {
      await upgraded.close();
    }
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

  test('sorts albums and titles without regard to case', () async
  {
    final List<TableTracksCompanion> tracks = <TableTracksCompanion>[];
    for (final (String album, String title) entry in <(String, String)>[('beta', 'b'), ('Alpha', 'Z'), ('Gamma', 'a'), ('Alpha', 'a')])
    {
      final String path = await createFile('${entry.$1}-${entry.$2}.mp3');
      tracks.add(TableTracksCompanion.insert(baseFolderId: folderId, path: path, title: entry.$2, album: entry.$1, artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: false));
    }
    expect(await db.insertTracks(tracks: tracks), isTrue);
    expect((await db.getAllTracks()).map((final TableTrack t) => '${t.album}/${t.title}'), <String>['Alpha/a', 'Alpha/Z', 'beta/b', 'Gamma/a']);
  });

  test('deleting a track removes it from the library and the "all" playlist', () async
  {
    final String path = await createFile('song.mp3');
    expect(await db.insertTracks(tracks: <TableTracksCompanion>[scanned(path)]), isTrue);
    final TableTrack track = (await db.getAllTracks()).single;
    expect(await db.deleteTrack(MutableTrack.fromTableTrack(track)), isTrue);
    expect(await db.getAllTracks(), isEmpty);
    expect(await db.select(db.tablePlaylistTracks).get(), isEmpty);
    expect(await db.deleteTrack(MutableTrack.fromTableTrack(track)), isFalse);
  });
}
