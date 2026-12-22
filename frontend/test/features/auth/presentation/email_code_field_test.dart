import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:mealio/features/auth/presentation/email_code_field.dart';

void main() {
  const fieldKey = Key('code');
  final field = find.byKey(fieldKey);
  Finder cell(int index) => find.byKey(ValueKey('email-code-cell-$index'));
  late TextEditingController controller;
  late FocusNode focusNode;
  late GlobalKey<FormState> formKey;
  late List<String> submitted;

  setUp(() {
    controller = TextEditingController();
    focusNode = FocusNode();
    formKey = GlobalKey<FormState>();
    submitted = [];
  });

  tearDown(() {
    controller.dispose();
    focusNode.dispose();
  });

  Widget app({bool validate = false, bool busy = false}) {
    return MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
          disableAnimations: true,
          textScaler: TextScaler.linear(2),
        ),
        child: Scaffold(
          body: SizedBox(
            width: 272,
            child: Form(
              key: formKey,
              child: EmailCodeField(
                fieldKey: fieldKey,
                label: 'Email code',
                controller: controller,
                focusNode: focusNode,
                busy: busy,
                invalid: false,
                onChanged: (_) {},
                onSubmitted: submitted.add,
                validator: validate
                    ? (code) => code?.length == 6 ? null : 'Enter six digits'
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // The keyboard sends the whole edited value, including untouched digits.
  Future<void> insert(WidgetTester tester, String digits) async {
    final selection = controller.selection;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: controller.text.replaceRange(
          selection.start,
          selection.end,
          digits,
        ),
        selection: TextSelection.collapsed(
          offset: selection.start + digits.length,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final validate in [false, true]) {
    group(validate ? 'TextFormField' : 'TextField', () {
      testWidgets('one editor preserves zeros and waits for Done', (
        tester,
      ) async {
        await tester.pumpWidget(app(validate: validate));
        expect(find.byType(EditableText), findsOneWidget);
        final editor = tester.widget<TextField>(find.byType(TextField));
        expect(editor.showCursor, isFalse);
        expect(editor.maxLength, 6);
        expect(editor.keyboardType, TextInputType.number);
        expect(editor.autofillHints, contains(AutofillHints.oneTimeCode));
        await tester.enterText(field, '0a1 2-34567');
        expect(controller.text, '012345');
        expect(submitted, isEmpty);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        expect(submitted, ['012345']);
      });

      testWidgets('paste replaces partial and full codes', (tester) async {
        await tester.pumpWidget(app(validate: validate));
        await tester.enterText(field, '81');
        await insert(tester, '012345');
        expect(controller.text, '012345');
        controller.selection = const TextSelection(
          baseOffset: 1,
          extentOffset: 4,
        );
        await tester.pump();
        await insert(tester, '004321');
        expect(controller.text, '004321');
        expect(controller.selection, const TextSelection.collapsed(offset: 6));
        expect(submitted, isEmpty);
      });

      testWidgets('a tap survives a rebuild and replaces one digit', (
        tester,
      ) async {
        await tester.pumpWidget(app(validate: validate));
        await tester.enterText(field, '012345');
        await tester.pumpAndSettle();
        final touch = await tester.startGesture(tester.getCenter(cell(2)));
        await tester.pumpWidget(app(validate: validate));
        await touch.up();
        await tester.pumpAndSettle();
        expect(
          controller.selection,
          const TextSelection(baseOffset: 2, extentOffset: 3),
        );
        final editor = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        expect(editor.selectionOverlay?.handlesAreVisible, isNot(isTrue));
        await insert(tester, '9');
        expect(controller.text, '019345');
      });

      testWidgets('busy locks the editor without losing digits', (
        tester,
      ) async {
        await tester.pumpWidget(app(validate: validate));
        await tester.enterText(field, '012');
        await tester.pumpWidget(app(validate: validate, busy: true));
        expect(
          tester.widget<EditableText>(find.byType(EditableText)).readOnly,
          isTrue,
        );
        expect(controller.text, '012');
        expect(submitted, isEmpty);
      });
    });
  }

  testWidgets('a full code still shows keyboard navigation', (tester) async {
    await tester.pumpWidget(app());
    await tester.enterText(field, '012345');
    await tester.pumpAndSettle();
    Decoration? style(int index) =>
        tester.widget<AnimatedContainer>(cell(index)).decoration;
    final filled = style(5);
    expect(style(4), filled);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(controller.selection, const TextSelection.collapsed(offset: 5));
    expect(style(5), isNot(filled));
    expect(style(4), filled);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(style(5), filled);
    expect(controller.text, '012345');
  });

  testWidgets(
    'compact layout supports semantics, reduced motion and scaled errors',
    (tester) async {
      await tester.pumpWidget(app(validate: true));
      await tester.enterText(field, '01');
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Email code')), findsOneWidget);
      expect(find.bySemanticsLabel('0'), findsNothing);
      final active = tester.widget<AnimatedContainer>(cell(2));
      final filled = tester.widget<AnimatedContainer>(cell(1));
      expect(active.decoration, isNot(filled.decoration));
      expect(
        active.decoration,
        isNot(tester.widget<AnimatedContainer>(cell(3)).decoration),
      );
      for (var index = 0; index < 6; index++) {
        expect(
          tester.widget<AnimatedContainer>(cell(index)).duration,
          Duration.zero,
        );
      }
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pumpAndSettle();
      final error = find.text('Enter six digits');
      final scaler =
          tester.widget<Text>(error).textScaler ??
          MediaQuery.textScalerOf(tester.element(error));
      expect(scaler.scale(14), 28);
      expect(tester.takeException(), isNull);
      await tester.enterText(field, '012345');
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      expect(formKey.currentState!.validate(), isTrue);
    },
  );
}
