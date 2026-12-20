import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/system_page.dart';
import 'package:kplay/utils/app_version.dart';
import 'package:kplay/utils/database.dart';

void main()
{
  bool savedBeforeExit = false;

  Future<void> pumpPage(final WidgetTester tester) async
  {
    savedBeforeExit = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SystemPage(
            allPlaylistTracks: ValueNotifier<List<MutableTrack>>(<MutableTrack>[]),
            beforeExit: () async {savedBeforeExit = true;},
          ),
        ),
      ),
    );
  }

  // Only the cancel path is tested: confirming would end the test run. Shutdown and Reboot aren't tapped at all,
  // so a broken confirmation can never shut down or restart the machine running the tests.
  testWidgets('Exit asks first and does nothing when cancelled', (final WidgetTester tester) async
  {
    await pumpPage(tester);
    await tester.tap(find.byIcon(Icons.logout));
    await tester.pumpAndSettle();
    expect(find.text("Do you want to exit kplay?"), findsOneWidget);

    await tester.tap(find.byIcon(Icons.cancel));
    await tester.pumpAndSettle();
    expect(find.text("Do you want to exit kplay?"), findsNothing);
    expect(find.byIcon(Icons.logout), findsOneWidget);
    expect(savedBeforeExit, isFalse);
  });

  testWidgets('shows the app version and a Reboot button', (final WidgetTester tester) async
  {
    final String version = parseAppVersion(File('pubspec.yaml').readAsStringSync())!;
    await pumpPage(tester);
    for (int i = 0; i < 10 && find.text("Version: $version").evaluate().isEmpty; i++)
    {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(find.text("Version: $version"), findsOneWidget);
    expect(find.byIcon(Icons.restart_alt), findsOneWidget);
    // Lets the IP address lookup's process start finish within the test.
    await tester.pumpAndSettle();
  });
}
