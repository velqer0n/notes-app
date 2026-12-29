import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZstdEncoder;
import 'package:material_ui/material_ui.dart';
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

  test('files are unpacked into one script, whole', () async {
    final d = Directory.systemTemp.createTempSync('light');
    final own = <String, Uint8List>{};
    for (final (i, f) in lightFiles['en-ru']!.indexed) {
      // Longer than one piece, and not of whole threes.
      final b = Uint8List.fromList([
        for (var k = 0; k < 800000 + i; k++) (k * 7 + i) & 255,
      ]);
      own[f.name.split('.')[1]] = b;
      File('${d.path}/${f.name}')
          .writeAsBytesSync(ZstdEncoder().encodeBytes(b));
    }
    await packWay(d.path, 'en-ru');
    final s = File('${d.path}/en-ru.js').readAsStringSync();
    final parts = RegExp(r'put\("(\w+)","([^"]*)"\);').allMatches(s).toList();
    expect(parts.length, own.length);
    for (final m in parts) {
      expect(base64.decode(m[2]!), own[m[1]]);
    }
    expect(d.listSync().length, 1);
    d.deleteSync(recursive: true);
  });

  test('an answer of the page, as Android gives it', () {
    const a = '{"ok":["да"]}';
    expect(lightAnswer('""'), null);
    expect(lightAnswer(''), null);
    expect(lightAnswer(a)!['ok'], ['да']);
    expect(lightAnswer(jsonEncode(a))!['ok'], ['да']);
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
        await File('${d.path}/$w.js').writeAsString('x');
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
    // A Russian text can't go into Russian: English is taken.
    await t.enterText(find.byKey(const Key('trIn')), 'Привет');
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
