import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/main.dart';
import 'package:kplay/settings_page.dart';
import 'package:kplay/utils/database.dart';
import 'package:path/path.dart' as p;

void main()
{
  setUp(() async
  {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    appdb = AppDatabase(NativeDatabase.memory());
    await appdb.databaseCheck();
  });

  tearDown(() async
  {
    await appdb.close();
  });

  // Database calls complete outside the test's fake clock.
  Future<void> settle(final WidgetTester tester) async
  {
    for (int i = 0; i < 10; i++)
    {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
  }

  Future<void> openSettings(final WidgetTester tester, {final ValueNotifier<List<MutableTrack>>? allTracks, final ValueNotifier<List<MutableTrack>>? favoriteTracks}) async
  {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            errorCallback: ({required final String message, final int seconds = 1}) {},
            allPlaylistTracks: allTracks ?? ValueNotifier<List<MutableTrack>>(<MutableTrack>[]),
            favoritePlaylistTracks: favoriteTracks ?? ValueNotifier<List<MutableTrack>>(<MutableTrack>[]),
            baseFolderNotifier: ValueNotifier<List<TableBaseFolder>>(<TableBaseFolder>[]),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Finder extensionTile(final String extension)
  {
    return find.ancestor(of: find.text(extension), matching: find.byType(CheckboxListTile));
  }

  bool? isChecked(final WidgetTester tester, final Finder tile)
  {
    return tester.widget<CheckboxListTile>(tile).value;
  }

  testWidgets('scan options keep their values when Settings is opened again', (final WidgetTester tester) async
  {
    await openSettings(tester);
    // The "Recursive" checkbox comes first and has no title of its own.
    final Finder recursiveTile = find.byType(CheckboxListTile).first;
    expect(isChecked(tester, recursiveTile), isTrue);
    expect(isChecked(tester, extensionTile('ogg')), isTrue);

    await tester.tap(extensionTile('ogg'));
    await tester.tap(recursiveTile);
    await settle(tester);
    expect(await tester.runAsync(() => appdb.getSetting('scan.extensions')), '.flac,.m4a,.mp3,.opus');
    expect(await tester.runAsync(() => appdb.getSetting('scan.recursive')), 'false');

    await openSettings(tester);
    expect(isChecked(tester, find.byType(CheckboxListTile).first), isFalse);
    expect(isChecked(tester, extensionTile('ogg')), isFalse);
    expect(isChecked(tester, extensionTile('mp3')), isTrue);
  });

  testWidgets('removing a folder asks first and names its tracks and favorites', (final WidgetTester tester) async
  {
    final Directory tempDir = (await tester.runAsync(() => Directory.systemTemp.createTemp('kplay_settings_test')))!;
    // A short folder name: the test font is wide, and a long name would push the delete button out of its row.
    final Directory musicDir = Directory(p.join(tempDir.path, 'Music'));
    try
    {
      await tester.runAsync(() async
      {
        await musicDir.create();
        expect(await appdb.insertBaseFolder(musicDir.path), isTrue);
        final int folderId = (await appdb.select(appdb.tableBaseFolders).get()).single.id;
        final List<TableTracksCompanion> tracks = <TableTracksCompanion>[];
        for (final String name in <String>['a.mp3', 'b.mp3'])
        {
          final File file = await File(p.join(musicDir.path, name)).create();
          tracks.add(TableTracksCompanion.insert(baseFolderId: folderId, path: file.path, title: name, album: 'Album', artist: 'Artist', albumArtist: 'Album Artist', pubYear: 2000, duration: 20, isFavorite: false));
        }
        expect(await appdb.insertTracks(tracks: tracks), isTrue);
        await appdb.toggleFavorite((await appdb.getAllTracks()).first.id, false);
      });
      final ValueNotifier<List<MutableTrack>> allTracks = ValueNotifier<List<MutableTrack>>(<MutableTrack>[]);
      final ValueNotifier<List<MutableTrack>> favoriteTracks = ValueNotifier<List<MutableTrack>>(<MutableTrack>[]);
      await openSettings(tester, allTracks: allTracks, favoriteTracks: favoriteTracks);
      expect(allTracks.value, hasLength(2));

      // Cancelling keeps the folder and its tracks.
      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      expect(find.text("Do you want to remove this folder?"), findsOneWidget);
      expect(find.textContaining("Its 2 tracks (1 favorite) are removed from the library."), findsOneWidget);
      await tester.tap(find.byIcon(Icons.cancel));
      await tester.pumpAndSettle();
      await settle(tester);
      expect(find.text("Do you want to remove this folder?"), findsNothing);
      expect(await tester.runAsync(() => appdb.select(appdb.tableBaseFolders).get()), hasLength(1));
      expect(allTracks.value, hasLength(2));

      // Confirming removes the folder and its tracks.
      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check));
      await settle(tester);
      // The progress overlay stays up for at least 500 ms.
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);
      expect(await tester.runAsync(() => appdb.select(appdb.tableBaseFolders).get()), isEmpty);
      expect(await tester.runAsync(() => appdb.getAllTracks()), isEmpty);
      expect(allTracks.value, isEmpty);
      expect(favoriteTracks.value, isEmpty);
    }
    finally
    {
      await tester.runAsync(() => tempDir.delete(recursive: true));
    }
  });
}
