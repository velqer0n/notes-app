import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/makers.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/screens/makers_screen.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<Node> _title(
  Vault v,
  String name, {
  String kind = 'Аниме',
  Object? author,
  int rating = 0,
  String? folder,
}) async {
  final n = await v.createNode(
    NodeType.note,
    folder,
    title: name,
    template: 'title',
  );
  n.data['kind'] = kind;
  if (author != null) n.data['author'] = author;
  if (rating > 0) n.data['rating'] = rating;
  await v.save(n);
  return n;
}

void main() {
  test('5, 7 and 9 make 7; those without a score spoil nothing', () async {
    final (_, v) = await newVault();
    for (final (i, r) in [5, 7, 9, 0].indexed) {
      await _title(
        v,
        'Т$i',
        author: i.isEven ? 'Studio Kit' : 'studio kit',
        rating: r,
      );
    }
    // Of two: both have it.
    await _title(v, 'Общий', author: 'Studio Kit, Море', rating: 3);
    // An author of the same name is not the studio.
    await _title(v, 'Книга', kind: 'Манга', author: 'Studio Kit', rating: 10);
    await _title(v, 'Разные', kind: 'Манга', author: 'Сборник', rating: 10);
    final all = makersIn(v);
    final kit = all.firstWhere(
      (m) => m.role == MakerRole.studio && m.name == 'Studio Kit',
    );
    expect((kit.score, kit.rated, kit.works.length), (6.0, 4, 5));
    expect(scoreWords(7), '7');
    expect(scoreWords(7.25), '7,3');
    expect(all.where((m) => m.name == 'Сборник'), isEmpty);
    expect(all.where((m) => m.role == MakerRole.author).single.score, 10);
  });

  test('one 10 does not go before many nines', () async {
    final (_, v) = await newVault();
    for (var i = 0; i < 8; i++) {
      await _title(v, 'М$i', author: 'Много', rating: 9);
    }
    await _title(v, 'О', author: 'Один', rating: 10);
    await _title(v, 'Н', author: 'Никак');
    for (var i = 0; i < 3; i++) {
      await _title(v, 'П$i', author: 'Плохо', rating: 2);
    }
    expect(sortMakers(makersIn(v), MakerOrder.score).map((m) => m.name), [
      'Много',
      'Один',
      'Плохо',
      'Никак',
    ]);
  });

  test('a folder behind a password is neither counted nor named', () async {
    final (_, v) = await newVault();
    final f = await v.createNode(NodeType.folder, null, title: 'Тайное');
    await _title(v, 'Внутри', author: 'Тихий', rating: 9, folder: f.id);
    expect(makersIn(v), hasLength(1));
    await v.setFolderPassword(f.id, '1234');
    expect(makersIn(v), isEmpty);
  });

  testWidgets('from a title to its studio and back', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(t, () async {
      await _title(v, 'Кит', author: 'Студия Море', rating: 5);
      await _title(v, 'Тори', author: 'Студия Море', rating: 9);
      await _title(v, 'Без балла', author: 'Студия Море');
      return _title(v, 'Кано', author: 'Студия Море', rating: 7);
    });
    unawaited(openNode(t.element(find.byType(Scaffold).first), n));
    await pumpIo(t);
    await t.pumpAndSettle();
    final line = find.textContaining('★ 7', findRichText: true);
    expect(line, findsOneWidget);
    await t.tap(line);
    await t.pumpAndSettle();
    expect(find.text('★ 7'), findsWidgets);
    expect(find.textContaining('оценено 3 из 4'), findsOneWidget);
    expect(find.text('без оценки'), findsOneWidget);
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).last),
        MaterialPageRoute<void>(builder: (_) => const MakersScreen()),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('makersFind')), 'мор');
    await t.pumpAndSettle();
    expect(find.text('Студия Море'), findsWidgets);
  });
}
