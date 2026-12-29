import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show ZstdEncoder;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/translate_text.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/ui/screens/translator_screen.dart';

import 'fakes.dart';

void main() {
  test('the language is told by the letters', () {
    expect(guessLang('Привет, Carrot'), 'ru');
    expect(guessLang("NOW THAT'S IT"), 'en');
    expect(guessLang('どんな薬を持ってきたの？'), 'ja');
    expect(guessLang('你们的掌声不会错'), 'zh');
    expect(guessLang('Kaguya 様の薬を見てみましょう'), 'ja');
    expect(guessLang('123 …'), null);
  });

  test('lines keep their places, capitals are calmed', () async {
    final got = <String>[];
    final r = await translateText("HOW MANY? I'M FINE\r\n\n  bye ", (l) async {
      got.addAll(l);
      return [for (final x in l) '<$x>'];
    });
    expect(got, ["How many? I'm fine", 'bye']);
    expect(r, "<How many? I'm fine>\n\n<bye>");
    expect(await translateText(' \n ', (l) async => fail('nothing to do')), '');
    // The networks like to begin with a dash that was not there.
    Future<List<String>> dash(List<String> l) async => ['- Где шляпа?'];
    expect(await translateText('Where is it?', dash), 'Где шляпа?');
    expect(await translateText('- Where is it?', dash), '- Где шляпа?');
    // Short ones and signs without capitals are left alone.
    expect(calmCapitals('USA'), 'USA');
    expect(calmCapitals('もう最高！もう最高！'), 'もう最高！もう最高！');
    expect(calmCapitals('ПОТРЯСАЮЩЕ! ДА'), 'Потрясающе! Да');
  });

  test('the ways between any two languages', () {
    for (final a in translateLangs.keys) {
      for (final b in translateLangs.keys) {
        final w = lightWays(a, b);
        expect(w.length, a == b ? 0 : (a == 'en' || b == 'en' ? 1 : 2));
        expect(w.every(lightFiles.containsKey), true);
        if (w.isNotEmpty) {
          expect(w.first.startsWith('$a-') && w.last.endsWith('-$b'), true);
        }
      }
    }
    for (final e in lightFiles.entries) {
      final kinds = {for (final f in e.value) f.name.split('.')[1]};
      expect(kinds.containsAll(['model', 'lex']), true);
      expect(
        kinds.contains('vocab') || kinds.containsAll(['srcvocab', 'trgvocab']),
        true,
      );
    }
  });

  test('files are unpacked as they are, whole', () async {
    final d = Directory.systemTemp.createTempSync('light');
    final own = <String, Uint8List>{};
    for (final (i, f) in lightFiles['en-ru']!.indexed) {
      final b = Uint8List.fromList([
        for (var k = 0; k < 800000 + i; k++) (k * 7 + i) & 255,
      ]);
      own[f.name.replaceAll('.zst', '')] = b;
      File('${d.path}/${f.name}')
          .writeAsBytesSync(ZstdEncoder().encodeBytes(b));
    }
    await unpackWay(d.path, 'en-ru');
    // Neither the packed ones nor halves are left.
    expect(d.listSync().length, own.length);
    for (final e in own.entries) {
      expect(File('${d.path}/${e.key}').readAsBytesSync(), e.value);
    }
    d.deleteSync(recursive: true);
  });

  test('an answer of the page', () {
    expect(lightAnswer('{"ok":["да"]}', 1), ['да']);
    for (final bad in [null, '{"ok":["да"]}', '{"error":"x"}', '[]']) {
      expect(() => lightAnswer(bad, 2), throwsException);
    }
  });

  test('a page that lost its memory is asked once more', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const c = MethodChannel('notty/window');
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var asked = 0, dead = 1;
    m.setMockMethodCallHandler(c, (call) async {
      asked++;
      if (asked <= dead) throw PlatformException(code: 'page');
      return '{"ok":["да"]}';
    });
    addTearDown(() => m.setMockMethodCallHandler(c, null));
    final l = PageLightTranslator();
    expect(await l.translate(Directory('x'), ['en-ru'], ['yes']), ['да']);
    expect(asked, 2);
    asked = 0;
    dead = 9;
    await expectLater(
      l.translate(Directory('x'), ['en-ru'], ['yes']),
      throwsA(isA<PlatformException>()),
    );
    expect(asked, 2);
    dead = 0;
    // One that failed does not hold the next.
    expect(await l.translate(Directory('x'), ['en-ru'], ['yes']), ['да']);
  });

  test('the languages follow what is written', () {
    // Russian into Chinese was chosen, English is written.
    expect(langsFor('Hello', 'ru', 'zh'), (from: 'en', to: 'zh'));
    expect(langsFor('こんにちは', 'ru', 'zh'), (from: 'ja', to: 'zh'));
    expect(langsFor('Привет', 'en', 'ja'), (from: 'ru', to: 'ja'));
    // Written in the one it goes into: they change places.
    expect(langsFor('你好', 'ru', 'zh'), (from: 'zh', to: 'ru'));
    expect(langsFor('Привет', 'en', 'ru'), (from: 'ru', to: 'en'));
    expect(langsFor('Привет', null, 'ru'), (from: null, to: 'en'));
    expect(langsFor('Hello', null, 'en'), (from: null, to: 'ru'));
    // Chosen by hand after it was written: stays while it is the same.
    expect(langsFor('Hello!', 'ru', 'zh', had: 'en'), (from: 'ru', to: 'zh'));
    // Japanese without kana is not taken for Chinese; nothing to go by.
    expect(langsFor('東京', 'ja', 'ru'), (from: 'ja', to: 'ru'));
    expect(langsFor('123', 'ja', 'ru'), (from: 'ja', to: 'ru'));
  });

  test('the history: no doubles, not without end', () {
    var l = <Translated>[];
    for (var i = 0; i < 130; i++) {
      l = withTranslated(l, Translated('en', 'ru', 't$i', 'r', i));
    }
    expect(l.length, translatedKept);
    l = withTranslated(l, const Translated('en', 'ru', 't100', 'new', 200));
    expect(l.where((x) => x.text == 't100').single.result, 'new');
    final back = Translated.fromJson(jsonDecode(jsonEncode(l.first)));
    expect(back!.result, 'new');
    expect(Translated.fromJson({'f': 1}), null);
  });

  testWidgets('a text is translated, kept encrypted, and put into a note', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    final light = s.light = FakeLight();
    await setupVault(t);
    // The languages are on the phone already.
    await io(t, () async {
      final d = Directory('${(await s.appDir()).path}/parts/light');
      await d.create(recursive: true);
      for (final w in lightFiles.keys) {
        for (final f in lightFiles[w]!) {
          await File('${d.path}/${lightBare(f)}').writeAsString('x');
        }
      }
    });
    final nav = t.element(find.byType(Scaffold).first);
    Navigator.of(nav).push(
      MaterialPageRoute<void>(
        builder: (_) => const TranslatorScreen(text: 'もう最高！'),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trGo')));
    await pumpUntil(t, find.byKey(const Key('trOut')));
    expect(light.asked.single.$1, ['ja-en', 'en-ru']);
    expect(find.text('en-ru: もう最高！'), findsOneWidget);
    // Not readable on the disk.
    final f = app.vault.store.translatedFile;
    await io(t, () async {
      for (var i = 0; i < 40 && !f.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    });
    expect(f.existsSync(), true);
    expect(
      utf8.decode(f.readAsBytesSync(), allowMalformed: true),
      isNot(contains('最高')),
    );
    // A Russian text can't go into Russian: English is taken, and it is
    // seen before the button.
    await t.enterText(find.byKey(const Key('trIn')), 'Привет');
    await t.pump();
    expect(find.text('Сам: русский'), findsOneWidget);
    expect(
      t.widget<DropdownButton<String?>>(find.byKey(const Key('trTo'))).value,
      'en',
    );
    await t.tap(find.byKey(const Key('trGo')));
    await pumpUntil(t, find.text('ru-en: Привет'));
    // Turned over.
    await t.tap(find.byKey(const Key('trSwap')));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byKey(const Key('trIn'))).controller!.text,
      'ru-en: Привет',
    );
    // It fails: said so, the text stays.
    light.fails = Exception('сломалось');
    await t.enterText(find.byKey(const Key('trIn')), 'Hello there');
    await t.tap(find.byKey(const Key('trGo')));
    await pumpUntil(t, find.textContaining('Не перевелось'));
    expect(find.text('Hello there'), findsOneWidget);
    light.fails = null;
    // From the history, and the history away.
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trHistory')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trPast_1')));
    await t.pumpAndSettle();
    expect(find.text('もう最高！'), findsOneWidget);
    await t.tap(find.byKey(const Key('trHistory')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trClear')));
    await pumpIo(t);
    expect(find.byKey(const Key('trHistory')), findsNothing);
    expect(f.existsSync(), false);
    await t.ensureVisible(find.byKey(const Key('trNote')));
    await t.tap(find.byKey(const Key('trNote')));
    await pumpIo(t);
    await t.pumpAndSettle();
    final n = app.vault.all.firstWhere((x) => x.title == 'Перевод');
    expect(jsonEncode(n.toJson()), contains('最高'));
  });
}
