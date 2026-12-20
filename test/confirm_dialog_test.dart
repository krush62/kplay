import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kplay/utils/confirm_dialog.dart';

void main()
{
  // Opens the dialog from a button and returns a getter for its result (null while it is open).
  Future<bool? Function()> openDialog(final WidgetTester tester) async
  {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (final BuildContext context)
            {
              return TextButton(
                onPressed: () async {
                  result = await showConfirmDialog(context: context, question: "Delete it?", details: "It's gone then.");
                },
                child: const Text("open"),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text("open"));
    await tester.pumpAndSettle();
    expect(find.text("Delete it?"), findsOneWidget);
    expect(find.text("It's gone then."), findsOneWidget);
    return () => result;
  }

  testWidgets('the check mark confirms', (final WidgetTester tester) async
  {
    final bool? Function() result = await openDialog(tester);
    await tester.tap(find.byIcon(Icons.check));
    await tester.pumpAndSettle();
    expect(result(), isTrue);
    expect(find.text("Delete it?"), findsNothing);
  });

  testWidgets('the cancel button cancels', (final WidgetTester tester) async
  {
    final bool? Function() result = await openDialog(tester);
    await tester.tap(find.byIcon(Icons.cancel));
    await tester.pumpAndSettle();
    expect(result(), isFalse);
    expect(find.text("Delete it?"), findsNothing);
  });

  testWidgets('tapping outside the dialog cancels', (final WidgetTester tester) async
  {
    final bool? Function() result = await openDialog(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(result(), isFalse);
    expect(find.text("Delete it?"), findsNothing);
  });
}
