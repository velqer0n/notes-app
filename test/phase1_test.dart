import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/criteria.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/suggest.dart';
import 'package:notty/data/vault.dart';

import 'helpers.dart';

Future<Node> _note(
  Vault v,
  String title, {
  String? template,
  String? parent,
  NodeType type = NodeType.note,
}) => v.createNode(type, parent, title: title, template: template);

void main() {
  test('relation pickers: only fitting notes, the likely ones first', () async {
    final (_, v) = await newVault();
    final naruto = await _note(v, 'Наруто', type: NodeType.folder);
    final other = await _note(v, 'Блич', type: NodeType.folder);
    final hinata = await _note(
      v,
      'Хината Хьюга',
      template: 'character',
      parent: naruto.id,
    );
    final neji = await _note(
      v,
      'Неджи Хьюга',
      template: 'character',
      parent: naruto.id,
    );
    final sakura = await _note(
      v,
      'Сакура',
      template: 'character',
      parent: naruto.id,
    );
    final ichigo = await _note(
      v,
      'Ичиго',
      template: 'character',
      parent: other.id,
    );
    final clan = await _note(
      v,
      'Клан Хьюга',
      template: 'group',
      parent: naruto.id,
    );
    final recipe = await _note(v, 'Рамен', template: 'recipe');

    // A sister is a character; a clan is an organisation.
    expect(fitsRelation(hinata, 'sibling', neji), isTrue);
    expect(fitsRelation(hinata, 'sibling', clan), isFalse);
    expect(fitsRelation(hinata, 'sibling', recipe), isFalse);
    expect(fitsRelation(hinata, 'sibling', naruto), isFalse);
    expect(fitsRelation(hinata, 'member', clan), isTrue);
    expect(fitsRelation(hinata, 'member', neji), isFalse);
    expect(fitsRelation(hinata, 'enemy', clan), isTrue);
    expect(fitsRelation(hinata, 'custom', recipe), isTrue);

    // Same surname beats same folder beats another story.
    final s = {
      for (final n in [neji, sakura, ichigo]) n: suggestScore(v, hinata, n),
    };
    expect(s[neji]!, greaterThan(s[sakura]!));
    expect(s[sakura]!, greaterThan(s[ichigo]!));
  });

  test('criteria average counts only once half is rated', () async {
    final (_, v) = await newVault();
    const s = AppSettings();
    final mei = await _note(v, 'Мэй', template: 'character');
    mei.data['role'] = 'Второстепенный';
    final items = setItems(setIdOf(mei), s);
    expect(items.length, greaterThanOrEqualTo(4));
    mei.criteria = {items[0]: 10};
    expect(criteriaCount(mei, s), (rated: 1, total: items.length));
    // Shown on the note, but not used for sorting and tiers yet.
    expect(criteriaAvg(mei, s), 10);
    expect(criteriaScore(mei, s), 0);
    mei.data['rating'] = 6;
    expect(scoreOf(mei, ScoreKind.criteria, s), 6);
    final half = (items.length + 1) ~/ 2;
    mei.criteria = {for (final c in items.take(half)) c: 8};
    expect(criteriaScore(mei, s), 8);
    expect(scoreOf(mei, ScoreKind.criteria, s), 8);
  });
}
