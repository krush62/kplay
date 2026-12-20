import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/directory_picker.dart';
import 'package:path/path.dart' as p;

void main()
{
  late Directory root;

  setUp(() async
  {
    root = await Directory.systemTemp.createTemp('kplay_picker_test');
    await Directory(p.join(root.path, 'alpha')).create();
    await Directory(p.join(root.path, 'beta')).create();
    await File(p.join(root.path, 'song.mp3')).create();
    DirectoryPicker.lastDir = root.path;
  });

  tearDown(() async
  {
    DirectoryPicker.lastDir = null;
    await root.delete(recursive: true);
  });

  // Folder listing is real I/O, which the test's fake clock doesn't wait for.
  Future<void> waitForListing(final WidgetTester tester) async
  {
    for (int i = 0; i < 20; i++)
    {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  Future<void> pumpPicker(final WidgetTester tester, {required final void Function(String dir) onSelected}) async
  {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DirectoryPicker(onDirectorySelected: onSelected, discard: () {}))));
    await waitForListing(tester);
  }

  IconButton useButton(final WidgetTester tester)
  {
    return tester.widget<IconButton>(find.ancestor(of: find.text('USE THIS FOLDER'), matching: find.byType(IconButton)));
  }

  testWidgets('lists only subfolders and selects the current folder', (final WidgetTester tester) async
  {
    String? selected;
    await pumpPicker(tester, onSelected: (final String dir) {selected = dir;});
    expect(find.text('..'), findsOneWidget);
    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('beta'), findsOneWidget);
    expect(find.text('song.mp3'), findsNothing);

    await tester.tap(find.text('alpha'));
    await waitForListing(tester);
    expect(find.text(p.join(root.path, 'alpha')), findsOneWidget);
    await tester.tap(find.text('USE THIS FOLDER'));
    expect(selected, p.join(root.path, 'alpha'));
  });

  testWidgets('shows an error for a folder that cannot be read and keeps ".."', (final WidgetTester tester) async
  {
    await pumpPicker(tester, onSelected: (final String dir) {});
    // Like an unplugged USB stick: the folder disappears after it was listed.
    await tester.runAsync(() => Directory(p.join(root.path, 'beta')).delete());
    await tester.tap(find.text('beta'));
    await waitForListing(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Cannot read this folder'), findsOneWidget);
    expect(useButton(tester).onPressed, isNull);

    await tester.tap(find.text('..'));
    await waitForListing(tester);
    expect(find.text('alpha'), findsOneWidget);
    expect(useButton(tester).onPressed, isNotNull);
  });

  test('offers the home folder first, then USB drives or the Windows drives', () async
  {
    final List<FolderShortcut> linux = await folderShortcuts(environment: <String, String>{'HOME': root.path, 'USER': 'nobody_kplay_test'}, windows: false);
    expect(linux.first.label, 'Home');
    expect(linux.first.dir.path, root.path);
    // Only places that exist: the test user has no /media folder of their own.
    expect(linux.where((final FolderShortcut s) => s.dir.path == '/media/nobody_kplay_test'), isEmpty);
    for (final FolderShortcut shortcut in linux)
    {
      expect(await shortcut.dir.exists(), isTrue);
    }

    final List<FolderShortcut> windows = await folderShortcuts(environment: <String, String>{'USERPROFILE': root.path}, windows: true);
    expect(windows.first.dir.path, root.path);
    if (Platform.isWindows)
    {
      expect(windows.map((final FolderShortcut s) => s.label), contains('C:'));
    }
  });

  test('has no home shortcut if the home folder is unknown', () async
  {
    final List<FolderShortcut> shortcuts = await folderShortcuts(environment: <String, String>{}, windows: false);
    expect(shortcuts.where((final FolderShortcut s) => s.label == 'Home'), isEmpty);
  });

  testWidgets('a shortcut opens its folder', (final WidgetTester tester) async
  {
    await pumpPicker(tester, onSelected: (final String dir) {});
    final List<FolderShortcut> shortcuts = (await tester.runAsync(() => folderShortcuts()))!;
    final FolderShortcut home = shortcuts.firstWhere((final FolderShortcut s) => s.label == 'Home');
    await tester.tap(find.widgetWithText(ActionChip, 'Home'));
    await waitForListing(tester);
    expect(find.text(home.dir.path), findsOneWidget);
  });
}
