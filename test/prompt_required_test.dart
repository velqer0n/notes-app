import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/ui/dialogs/dialogs.dart';

void main() {
  testWidgets('a password prompt: «ДАЛЕЕ» waits for a password', (
    tester,
  ) async {
    String? got = 'not closed';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => got = await promptText(
              c,
              'Пароль для файла',
              obscure: true,
              required: true,
              ok: 'ДАЛЕЕ',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Empty: the button does nothing (it used to close it like «Отмена»).
    await tester.tap(find.text('ДАЛЕЕ'));
    await tester.pumpAndSettle();
    expect(find.text('Пароль для файла'), findsOneWidget);
    expect(got, 'not closed');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Пароль для файла'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('ДАЛЕЕ'));
    await tester.pumpAndSettle();
    expect(got, '1');
  });
}
