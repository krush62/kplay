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
}
