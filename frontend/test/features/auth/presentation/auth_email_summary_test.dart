import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/auth/presentation/auth_email_summary.dart';

void main() {
  testWidgets('short address stays on one line without an edit button', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AuthEmailSummary(
            email: 'alex@example.com',
            addressKey: Key('address'),
          ),
        ),
      ),
    );
    expect(find.text('alex@example.com'), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
  });
  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets('long address keeps the tag and domain at $scale scale', (
      tester,
    ) async {
      const local = 'alexandra.novakova+redmi';
      const domain = '@example.com';
      var edits = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 284,
                  child: AuthEmailSummary(
                    email: local + domain,
                    addressKey: const Key('address'),
                    editButton: IconButton(
                      onPressed: () => edits++,
                      icon: const Icon(Icons.edit),
                      tooltip: 'Edit',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel(local + domain), findsOneWidget);
      final user = tester.getRect(find.text(local));
      final host = tester.getRect(find.text(domain));
      expect(host.left, user.left);
      expect(host.top, greaterThanOrEqualTo(user.bottom));
      expect(
        tester.getSize(find.byType(IconButton)).width,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.byType(IconButton));
      expect(edits, 1);
    });
  }
}
