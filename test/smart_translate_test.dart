import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/page_words.dart';
import 'package:notty/data/photo_look.dart' show Box;
import 'package:notty/data/translate_text.dart';
import 'package:notty/services/smart_translator.dart';
import 'package:notty/services/voice_store.dart' show VoiceFile;
import 'package:notty/ui/screens/translator_screen.dart';

import 'fakes.dart';

Finder key(String k) => find.byKey(Key(k));

void main() {
  test('the answer is read by its numbers', () {
    expect(smartAnswer('Конечно!\n1. Да\n**2.** Нет \n\n4) Там', 4), [
      'Да',
      'Нет',
      null,
      'Там',
    ]);
    expect(smartAnswer('Привет', 1), ['Привет']);
    expect(smartAnswer('Не могу.\nПростите', 1), [null]);
    expect(smartAnswer('', 2), [null, null]);
    final p = smartPrompt(['Hi', 'You'], 'en', 'ru', comic: true);
    expect(p, endsWith('\n\n1. Hi\n2. You'));
  });

  test('a long text goes by pieces, none lost', () {
    final l = [for (var i = 0; i < 70; i++) 'line number $i ' * (i % 9 + 1)];
    final p = smartPieces(l);
    expect(p.expand((x) => x), l);
    expect(p.every((x) => x.length <= 25), true);
    expect(p.length, greaterThan(4));
    expect(smartPieces(['', 'a']), [
      ['', 'a'],
    ]);
    final long = [for (var i = 0; i < 40; i++) 'Это фраза номер $i.'].join(' ');
    final s = sentencesOf(long);
    expect(s.join(' '), long);
    expect(s.every((x) => x.length <= 600), true);
    expect(sentencesOf('雨だ。' * 300).join(), '雨だ。' * 300);
  });

  test('a line left out is asked for once more by itself', () async {
    final e = _Forgets();
    expect(
      await smartLines(e, File('x'), ['a', 'b', 'c'], from: 'en', to: 'ru'),
      ['A', 'B', null],
    );
    expect(e.asked, 3);
  });

  test('who translated is known by the pages', () {
    PageBubble b() => PageBubble(
      room: const Box(0, 0, 1, 1),
      size: 1,
      lines: const [Box(0, 0, 1, 1)],
      text: 'x',
      out: 'y',
    );
    final w = ChapterWords('ru');
    expect(w.by, 'light');
    w.pages['a'] = [b()];
    w.pages['empty'] = [];
    w.smart.add('a');
    expect(w.by, 'smart');
    w.pages['c'] = [b()];
    expect(w.by, 'both');
    final back = ChapterWords.fromBytes(w.toBytes());
    expect(back.by, 'both');
    expect(back.smart, {'a'});
  });

  testWidgets('smart is chosen, straight and by way of English', (t) async {
    final part = SmartPart.instance;
    // ignore: invalid_use_of_protected_member
    final files = part.files;
    // ignore: invalid_use_of_protected_member
    part.files = const [VoiceFile('smart.gguf', 'x', 1, '')];
    final memory = readMemory;
    addTearDown(() {
      // ignore: invalid_use_of_protected_member
      part.files = files;
      readMemory = memory;
    });
    readMemory = () => (all: 4 << 30, free: 1 << 30);
    final (app, s) = await startApp(t);
    s.light = FakeLight();
    final smart = s.smart = FakeSmart();
    await setupVault(t);
    Navigator.of(t.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => const TranslatorScreen(text: '帽子はどこ'),
      ),
    );
    await t.pumpAndSettle();
    // Not enough memory: said so, and not chosen by itself.
    await t.tap(find.text('Умный'));
    await pumpUntil(t, find.textContaining('Скорее всего, он не потянет'));
    await t.tap(find.text('ОТМЕНА'));
    await t.pumpAndSettle();
    expect(app.settings.views['translator'], isNot('smart'));

    await io(t, () async {
      final d = Directory('${(await s.appDir()).path}/parts/smart');
      await d.create(recursive: true);
      await File('${d.path}/smart.gguf').writeAsString('x');
    });
    await t.tap(find.text('Умный'));
    await pumpUntil(t, find.text('Точнее и живее, но намного дольше'));
    expect(app.settings.views['translator'], 'smart');
    await t.tap(key('trGo'));
    await pumpUntil(t, find.text('Мало свободной памяти'));
    await t.tap(find.text('ВСЁ РАВНО'));
    await pumpUntil(t, key('trOut'));
    expect(find.text('умно 帽子はどこ'), findsOneWidget);
    expect(smart.asked.single, contains('from Japanese into Russian'));
    expect(s.light!.asked, isEmpty);

    readMemory = () => (all: 6 << 30, free: 3 << 30);
    smart.asked.clear();
    await t.ensureVisible(key('trOther'));
    await t.pumpAndSettle();
    await t.tap(key('trOther'));
    await pumpUntil(t, find.text('умно умно 帽子はどこ'));
    expect(smart.asked.length, 2);
    expect(smart.asked.first, contains('into English'));
    expect(smart.asked.last, contains('from English into Russian'));

    // It would not say it: the text stays, and it is said so.
    smart.silent = {'帽子'};
    await t.ensureVisible(key('trGo'));
    await t.pumpAndSettle();
    await t.tap(key('trGo'));
    await pumpUntil(t, find.textContaining('Часть строк умный не перевёл'));
    await t.pump(const Duration(seconds: 12));
  });
}

class _Forgets implements SmartTranslator {
  int asked = 0;
  @override
  Future<String> answer(File file, String prompt, {int most = 900}) async {
    asked++;
    final l = prompt.split('\n\n').last.split('\n');
    return switch (l) {
      ['1. b'] => '1. B',
      [_] => '',
      _ => '1. A',
    };
  }

  @override
  Future<void> close() async {}
}
