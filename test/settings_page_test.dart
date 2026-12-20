import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/main.dart';
import 'package:kplay/settings_page.dart';
import 'package:kplay/utils/database.dart';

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

  Future<void> openSettings(final WidgetTester tester) async
  {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            errorCallback: ({required final String message, final int seconds = 1}) {},
            allPlaylistTracks: ValueNotifier<List<MutableTrack>>(<MutableTrack>[]),
            favoritePlaylistTracks: ValueNotifier<List<MutableTrack>>(<MutableTrack>[]),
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
}
