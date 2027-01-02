import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/makers.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/note_filter.dart';
import 'package:notty/data/search_query.dart';
import 'package:notty/data/smart.dart';
import 'package:notty/data/stats.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/widgets/star_rating.dart';

import 'helpers.dart';

void main() {
  test('11 is found and stands first, and counts as 10', () async {
    final (_, v) = await newVault();
    Future<Node> add(String name, int r) async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: name,
        template: 'title',
      );
      n.data.addAll({'kind': 'Манга', 'rating': r, 'author': 'Кано'});
      await v.save(n);
      return n;
    }

    final nine = await add('Кит', 9);
    final ten = await add('Аист', 10);
    final top = await add('Море', 11);
    expect((top.rating, top.shownRating), (10, 11));
    expect(Node.fromJson(top.toJson()).shownRating, 11);

    final all = [nine, ten, top];
    Vault.sortNodes(all, const SortSpec(SortMode.rating), v.settings);
    expect([for (final n in all) n.title], ['Море', 'Аист', 'Кит']);

    List<String> said(String q) => [
      for (final n in [nine, ten, top])
        if (parseSearch(q).matches(n)) n.title,
    ];
    expect(said('оценка 11'), ['Море']);
    expect(said('★10'), ['Аист']);
    expect(said('10+'), ['Аист', 'Море']);
    expect(said('9+'), ['Кит', 'Аист', 'Море']);

    List<String> by(int a, int b) {
      final f = NoteFilter()..setRange(Range.score, a, b);
      return [
        for (final n in FilterPool(v, [nine, ten, top]).found(f)) n.title,
      ]..sort();
    }

    expect(by(11, 11), ['Море']);
    expect(by(10, 10), ['Аист']);
    // Kept from before there was an 11.
    expect(by(9, 10), ['Аист', 'Кит', 'Море']);

    final s = computeStats(v);
    expect(s.ratingSpread[11], 1);
    expect(s.avgRating.values.first, closeTo(29 / 3, 0.001));
    expect(SmartRule(minRating: 11).matches(top, v.settings), isTrue);
    expect(SmartRule(minRating: 11).matches(ten, v.settings), isFalse);
    expect(makersIn(v).first.works.first.title, 'Море');
  });

  testWidgets('a tap gives 11, a slide ends at 10', (t) async {
    int? got;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async =>
                got = await pickRating(c, title: 'Кит', value: 9, top: true),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const Key('sheetRate_3')), const Offset(3000, 0));
    await t.pumpAndSettle();
    expect(find.text('Шедевр'), findsOneWidget);
    await t.tap(find.byKey(const Key('sheetRate_11')));
    await t.pumpAndSettle();
    expect(find.text('Выше шедевра'), findsOneWidget);
    await t.tap(find.byKey(const Key('sheetRateOk')));
    await t.pumpAndSettle();
    expect(got, 11);
  });
}
