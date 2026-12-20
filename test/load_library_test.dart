import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/main.dart';
import 'package:kplay/utils/database.dart';
import 'package:path/path.dart' as p;

void main()
{
  late Directory tempDir;

  setUpAll(()
  {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async
  {
    tempDir = await Directory.systemTemp.createTemp('kplay_library_test');
  });

  tearDown(() async
  {
    await tempDir.delete(recursive: true);
  });

  test('loads all tracks and the favorites', () async
  {
    final AppDatabase db = AppDatabase(NativeDatabase.memory());
    try
    {
      expect(await db.databaseCheck(), isTrue);
      expect(await db.insertBaseFolder(tempDir.path), isTrue);
      final int folderId = (await db.select(db.tableBaseFolders).get()).single.id;
      final List<TableTracksCompanion> tracks = <TableTracksCompanion>[];
      for (final String name in <String>['a.mp3', 'b.mp3'])
      {
        final File file = await File(p.join(tempDir.path, name)).create();
        tracks.add(TableTracksCompanion.insert(baseFolderId: folderId, path: file.path, title: name, album: 'Album', artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: false));
      }
      expect(await db.insertTracks(tracks: tracks), isTrue);
      final TableTrack trackB = (await db.getAllTracks()).firstWhere((final TableTrack track) => track.title == 'b.mp3');
      await db.toggleFavorite(trackB.id, false);

      final LibraryTracks? library = await loadLibrary(db);
      expect(library, isNotNull);
      expect(library!.all.map((final MutableTrack track) => track.title), <String>['a.mp3', 'b.mp3']);
      expect(library.favorites.map((final MutableTrack track) => track.title), <String>['b.mp3']);
    }
    finally
    {
      await db.close();
    }
  });

  test('returns null for a damaged database file', () async
  {
    final File file = File(p.join(tempDir.path, 'damaged.db'));
    await file.writeAsString('This is not an SQLite database. ' * 100);
    final AppDatabase db = AppDatabase(NativeDatabase(file));
    try
    {
      expect(await loadLibrary(db), isNull);
    }
    finally
    {
      try
      {
        await db.close();
      }
      catch (_)
      {
        // The database never opened.
      }
    }
  });
}
