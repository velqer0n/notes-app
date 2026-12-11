import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/core/card_utils.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/custom_templates.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/screens/own_templates_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'own templates are kept encrypted and come back after a restart',
    () async {
      final (store, v) = await newVault();
      const t = NoteTemplate(
        id: 'u_poke',
        name: 'Покемон',
        titleHint: 'Покемон',
        contentHint: '',
        emblem: 'bolt',
        color: 0xFFF6D23E,
        defaultSections: ['Эволюции'],
        fields: [
          TemplateField('f1', 'Тип', FieldKind.choice, options: ['Огонь']),
          TemplateField('f2', 'Сила', FieldKind.rating),
        ],
      );
      await v.saveOwnTemplates([t]);
      final n = await v.createNode(NodeType.note, null, template: 'u_poke');
      expect(n.template?.name, 'Покемон');
      expect(n.sections.single.title, 'Эволюции');
      expect(
        String.fromCharCodes(await store.templatesFile.readAsBytes()),
        isNot(contains('Покемон')),
      );

      customTemplates.clear();
      final again = await reopen(store);
      final back = again.ownTemplates.single;
      expect(back.isCustom, isTrue);
      expect(back.fields.map((f) => f.label), ['Тип', 'Сила']);
      expect(back.fields.first.options, ['Огонь']);
      expect(back.emblem, 'bolt');
      expect(templateUsage(again.all, 'u_poke'), 1);
      expect(nextFieldKey(back.fields), 'f3');
    },
  );

  test(
    'a decoy password opens an empty notebook; the real one stays',
    () async {
      final root = await tempDir();
      final services = FakeServices(root);
      final app = AppState(
        services,
        iterations: testIterations,
        autoBackupAllowed: false,
      );
      await app.init(root: root);
      await app.setup('master');
      await app.vault.createNode(NodeType.note, null, title: 'Тайна');
      await expectLater(app.setDecoy('master'), throwsA(isA<VaultException>()));
      await app.setDecoy('1234');
      expect(await app.hasDecoy(), isTrue);
      await app.lock();

      await app.unlock('1234');
      expect(app.isDecoy, isTrue);
      expect(app.vault.all.where((n) => n.title == 'Тайна'), isEmpty);
      await app.vault.createNode(NodeType.note, null, title: 'Покупки');
      await app.setDecoy('0000'); // ignored inside the decoy
      await app.lock();
      expect(app.isDecoy, isFalse);

      await expectLater(
        app.unlock('wrong'),
        throwsA(isA<WrongPasswordException>()),
      );
      await app.unlock('master');
      expect(app.isDecoy, isFalse);
      expect(app.vault.all.map((n) => n.title), contains('Тайна'));
      expect(app.vault.all.map((n) => n.title), isNot(contains('Покупки')));
      // The real password may not become the decoy's (it would hide it).
      await expectLater(
        app.changePassword('master', '1234'),
        throwsA(isA<VaultException>()),
      );
      await app.removeDecoy();
      expect(await app.hasDecoy(), isFalse);
      await app.lock();
      await expectLater(
        app.unlock('1234'),
        throwsA(isA<WrongPasswordException>()),
      );
    },
  );

  test('number fields written as numbers read as text', () {
    final n = Node(id: 'x', type: NodeType.note);
    n.data.addAll({
      'year': 2019,
      'order': 1.5,
      'genres': ['a'],
    });
    expect(n.str('year'), '2019');
    expect(n.str('order'), '1.5');
    expect(n.str('genres'), '');
    expect(n.str('none'), '');
  });

  test('card colours: chosen, guessed from the bank, or none', () {
    expect(cardStyleColors('', 'Kaspi Gold'), isNotNull);
    expect(cardStyleColors('', 'Kaspi Gold'), cardStyleColors('red', ''));
    expect(cardStyleColors('', 'Сбербанк'), cardStyleColors('green', ''));
    expect(cardStyleColors('violet', 'Kaspi'), cardStyleColors('violet', ''));
    expect(cardStyleColors('', 'Какой-то банк'), isNull);
  });

  testWidgets('an own template is made in settings and used from "+"', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final ctx = tester.element(find.byType(Scaffold).first);
    Navigator.of(ctx)
        .push(MaterialPageRoute<void>(builder: (_) => const _Settings()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ownTplAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ownTplName')), 'Вино');
    await tester.tap(find.byKey(const Key('ownTplIcon_heart')));
    await tester.tap(find.byKey(const Key('ownTplAddField')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ownFieldLabel_0')), 'Страна');
    await tester.tap(find.byKey(const Key('ownTplAddField')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ownFieldLabel_1')), 'Сорт');
    await tester.tap(find.byKey(const Key('ownFieldKind_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ownFieldKind_1_choice')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('ownFieldOptions_1')),
      'Красное, Белое',
    );
    await tester.tap(find.byKey(const Key('ownTplSave')));
    await pumpIo(tester);
    expect(find.byKey(const Key('ownTpl_Вино')), findsOneWidget);
    final t = app.vault.ownTemplates.single;
    expect(t.fields.map((f) => f.kind), [FieldKind.text, FieldKind.choice]);
    expect(t.fields.last.options, ['Красное', 'Белое']);
    expect(t.emblem, 'heart');
  });
}

class _Settings extends StatelessWidget {
  const _Settings();
  @override
  Widget build(BuildContext context) => const OwnTemplatesScreen();
}
