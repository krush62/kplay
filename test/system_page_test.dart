import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/system_page.dart';
import 'package:kplay/utils/database.dart';

void main()
{
  // Only the cancel path is tested: confirming would end the test run. Shutdown isn't tapped at all,
  // so a broken confirmation can never shut down the machine running the tests.
  testWidgets('Exit asks first and does nothing when cancelled', (final WidgetTester tester) async
  {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SystemPage(allPlaylistTracks: ValueNotifier<List<MutableTrack>>(<MutableTrack>[])),
        ),
      ),
    );
    await tester.tap(find.byIcon(Icons.logout));
    await tester.pumpAndSettle();
    expect(find.text("Do you want to exit kplay?"), findsOneWidget);

    await tester.tap(find.byIcon(Icons.cancel));
    await tester.pumpAndSettle();
    expect(find.text("Do you want to exit kplay?"), findsNothing);
    expect(find.byIcon(Icons.logout), findsOneWidget);
  });
}
