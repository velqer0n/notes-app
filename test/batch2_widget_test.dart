import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title, {
  String? template,
  String? parent,
  NodeType type = NodeType.note,
  Map<String, dynamic> data = const {},
}) async {
  final n = (await tester.runAsync(
    () => v.createNode(type, parent, title: title, template: template),
  ))!;
  if (data.isNotEmpty) {
    n.data.addAll(data);
    await tester.runAsync(() => v.save(n));
  }
  return n;
}

void main() {
  test('game genres are offered for games only', () {
    final f = templateById('title')!.fields
        .firstWhere((f) => f.key == 'genres');
    expect(f.optionsFor('Игра'), contains('Souls-like'));
    expect(f.optionsFor('Аниме'), isNot(contains('Souls-like')));
    expect(f.optionsFor('Аниме'), contains('Сёнэн'));
    expect(f.sameOptions('Аниме', 'Манга'), isTrue);
    expect(f.sameOptions('Аниме', 'Игра'), isFalse);
    expect(f.allOptions, containsAll(['Сёнэн', 'Souls-like']));
  });

  testWidgets('selected characters go into a universe, with undo', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final uni = await _make(
      tester,
      v,
      'Госпожа Кагуя',
      type: NodeType.folder,
      data: {'universe': true},
    );
    final anime = await _make(
      tester,
      v,
      'Кагуя: аниме',
      template: 'title',
      parent: uni.id,
      data: {'kind': 'Аниме'},
    );
    final kaguya = await _make(tester, v, 'Кагуя', template: 'character');
    final chika = await _make(tester, v, 'Тика', template: 'character');
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Кагуя'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Тика'));
    await tester.pumpAndSettle();
    expect(find.text('2 из 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('toUniverse')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('toUniverse_Госпожа Кагуя')));
    // Offered once everything is written: on a slow machine not at once.
    await pumpUntil(tester, find.text('ОТМЕНИТЬ'));
    await tester.pumpAndSettle();
    for (final n in [kaguya, chika]) {
      expect(v.get(n.id)!.parentId, uni.id);
      expect(v.get(n.id)!.data['sourceId'], anime.id);
    }
    await tester.tap(find.text('ОТМЕНИТЬ'));
    for (var i = 0; i < 100 && v.get(chika.id)!.data['sourceId'] != null; i++) {
      await pumpIo(tester, rounds: 10);
    }
    await pumpIo(tester);
    await tester.pumpAndSettle();
    for (final n in [kaguya, chika]) {
      expect(v.get(n.id)!.parentId, isNull);
      expect(v.get(n.id)!.data['sourceId'], isNull);
    }

    // From the title: add characters already in the notebook.
    await tester.tap(find.text('Госпожа Кагуя'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Кагуя: аниме').last);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('hubAddCharacter')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // Clear of the bottom bar.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubAddCharacter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubExistingCharacters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('pickItem_${kaguya.id}')));
    await tester.tap(find.byKey(Key('pickItem_${chika.id}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(kaguya.id)!.data['sourceId'], anime.id);
    expect(v.get(chika.id)!.data['sourceId'], anime.id);
    expect(find.text('Персонажи (2)'), findsOneWidget);
  });
}
