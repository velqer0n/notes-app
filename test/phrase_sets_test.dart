import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/phrases.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/ui/words/phrase_sets_screen.dart';
import 'package:notty/ui/words/word_sheet.dart';

import 'fakes.dart';

const _home = 'https://raw.githubusercontent.com/velqer0n/notes-app/HEAD/sets';

void main() {
  Future<FakeServices> begin(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (_, s) = await startApp(t);
    await setupVault(t);
    unawaited(
      Navigator.push<void>(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute(builder: (_) => const PhraseSetsScreen()),
      ),
    );
    await t.pumpAndSettle();
    return s;
  }

  testWidgets('one\'s own set: words are written, learnt and asked again', (
    t,
  ) async {
    await begin(t);
    final v = t.element(find.byType(PhraseSetsScreen)).vault;
    await t.tap(find.byKey(const Key('setNew')));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'В поездку');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntil(t, find.byKey(const Key('phraseAdd')));
    for (final (a, b) in const [
      ('ticket', 'билет'),
      ('Where is the station?', 'Где вокзал?'),
    ]) {
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('phraseAdd')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('pfSaid')), a);
      await t.enterText(find.byKey(const Key('pfMeans')), b);
      await t.pump();
      await t.tap(find.byKey(const Key('pfSave')));
      await pumpUntil(t, find.text(b));
    }
    final n = phraseSetsOf(v).single;
    expect(n.displayTitle, 'В поездку');
    expect(v.get(n.parentId!)!.title, 'Наборы слов');

    // One is remembered at once, the other after a miss.
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('phrasesLearn')));
    await t.pumpAndSettle();
    expect(find.text('1 из 2'), findsOneWidget);
    Future<void> say(String key) async {
      await t.tap(find.byKey(const Key('learnShow')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('learnBack')), findsOneWidget);
      await t.tap(find.byKey(Key(key)));
      await pumpIo(t, rounds: 10);
      await t.pumpAndSettle();
    }

    await say('learnNo');
    await say('learnYes');
    await say('learnYes');
    expect(find.text('С первого раза: 1 из 2'), findsOneWidget);
    await t.tap(find.byKey(const Key('learnClose')));
    await t.pumpAndSettle();
    final today = dayOf(DateTime.now());
    final s = PhraseSet.of(v.get(n.id)!);
    expect([for (final x in s.items) x.step]..sort(), [1, 1]);
    expect(s.items.where((x) => x.day > today), isNotEmpty);
  });

  testWidgets('a ready set is downloaded once', (t) async {
    final s = await begin(t);
    final v = t.element(find.byType(PhraseSetsScreen)).vault;
    s.files['$_home/index.json'] = File('sets/index.json').readAsBytesSync();
    s.files['$_home/en_food.txt'] = File('sets/en_food.txt').readAsBytesSync();
    await t.tap(find.byKey(const Key('setsReady')));
    await pumpUntil(t, find.byKey(const Key('ready_en_food')));
    await t.ensureVisible(find.byKey(const Key('ready_en_food')));
    await t.tap(find.byKey(const Key('ready_en_food')));
    for (var i = 0; i < 40 && phraseSetsOf(v).isEmpty; i++) {
      await pumpIo(t, rounds: 2);
    }
    await pumpIo(t, rounds: 20);
    final n = phraseSetsOf(v).single;
    final want =
        (jsonDecode(File('sets/index.json').readAsStringSync()) as List)
            .cast<Map<String, dynamic>>()
            .firstWhere((x) => x['id'] == 'en_food')['count'];
    expect(PhraseSet.of(n).items, hasLength(want as int));
    expect(PhraseSet.of(n).items.first.means, isNotEmpty);
    final row = t.widget<ListTile>(find.byKey(const Key('ready_en_food')));
    expect(row.onTap, isNull);
  });

  testWidgets('a word is opened by a touch, and kept into a set', (t) async {
    await begin(t);
    final c = t.element(find.byType(PhraseSetsScreen));
    final v = c.vault;
    unawaited(showWord(c, 'houses', lang: 'en'));
    await pumpUntil(t, find.textContaining('здесь: houses'));
    expect(t.widget<Text>(find.byKey(const Key('wordTitle'))).data, 'house');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('wordKeep')));
    await t.pumpAndSettle();
    // Into the first set one has: how to call it is asked.
    expect(find.text('Мои слова'), findsOneWidget);
    await t.tap(find.text('СОХРАНИТЬ'));
    for (var i = 0; i < 40 && phraseSetsOf(v).isEmpty; i++) {
      await pumpIo(t, rounds: 2);
    }
    await pumpIo(t, rounds: 20);
    final x = PhraseSet.of(phraseSetsOf(v).single).items.single;
    expect(x.said, 'house');
    expect(x.means, contains('дом'));
    await t.pump(const Duration(seconds: 10));
  });
}
