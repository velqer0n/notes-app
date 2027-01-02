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

  test('the one of subtitles: line after line, with those before', () async {
    final e = FakeSmart()..silent = {'two'};
    final r = await smartLines(
      e,
      File('/p/smart_talk/talk.gguf'),
      ['one Kano', 'two', 'three', 'four', 'five'],
      from: 'en',
      to: 'ru',
      comic: true,
      names: [('Kano', 'Кано'), ('Tori', 'Тори')],
    );
    expect(r, ['живо one Kano', null, 'живо three', 'живо four', 'живо five']);
    expect(e.asked.first, '[CURRENT_SOURCE]\none Kano');
    // The one it kept silent about does not confuse the next.
    expect(
      e.asked.last,
      '[PREVIOUS_SOURCE]\nthree\nfour\n\n[PREVIOUS_TRANSLATION]\n'
      'живо three\nживо four\n\n[CURRENT_SOURCE]\nfive',
    );
    expect(e.told.first, contains('English subtitles into Russian'));
    expect(e.told.first, contains('Kano = Кано'));
    expect(e.told.first, isNot(contains('Tori')));
    expect(e.told.first, contains('STYLE: friendly'));

    // Stopped half way: the rest is left.
    var n = 0;
    expect(
      await smartLines(
        FakeSmart(),
        File('/p/smart_talk/talk.gguf'),
        ['a', 'b', 'c'],
        from: 'en',
        to: 'ru',
        stop: () => n++ == 1,
      ),
      ['живо a', null, null],
    );
    expect(talkAnswer('[CURRENT_SOURCE]\nДа.\nНет. '), 'Да. Нет.');
    expect(talkAnswer(' \n'), null);
  });

  test('each choice has its own file', () {
    expect({for (final p in SmartPart.all) p.id}.length, 4);
    expect(SmartPart.by('talk'), SmartPart.talk);
    expect(SmartPart.by('small'), SmartPart.small);
    // It is not here any more: one of the others.
    expect(SmartPart.by('smart'), SmartPart.small);
    expect(SmartPart.by('yandex'), SmartPart.yandex);
    expect(SmartPart.by('light'), SmartPart.small);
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

  test('the one of Yandex: bare text, only English into Russian', () async {
    final f = File('/p/smart_yandex/yandex.gguf');
    final e = FakeSmart();
    final r = await smartLines(
      e,
      f,
      ['one', 'two\nhalves', 'three'],
      from: 'en',
      to: 'ru',
    );
    expect(r, ['яндекс one', 'яндекс two halves', 'яндекс three']);
    expect(
      e.asked.single,
      'Переведи с английского на русский:\none\ntwo halves\nthree\n',
    );
    // Fewer lines came back: which is which is asked one by one.
    e
      ..asked.clear()
      ..silent = {'two'};
    expect(
      await smartLines(e, f, ['one', 'two', 'three'], from: 'en', to: 'ru'),
      ['яндекс one', null, 'яндекс three'],
    );
    expect(e.asked.length, 4);
    e.asked.clear();
    expect(await smartLines(e, f, ['嗯'], from: 'zh', to: 'ru'), [null]);
    expect(e.asked, isEmpty);
    expect(SmartPart.yandex.fits(6 << 30), isFalse);
    expect(SmartPart.talk.fits((5.5 * (1 << 30)).round()), isTrue);
  });

  testWidgets('smart is chosen, straight and by way of English', (t) async {
    final part = SmartPart.talk;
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
    await t.tap(find.text('Разговорный'));
    await pumpUntil(t, find.textContaining('Скорее всего, он не потянет'));
    // The former big one is offered only to those who have it.
    expect(find.text('Большой'), findsNothing);
    expect(find.text('Яндекс'), findsOneWidget);
    await t.tap(find.text('ОТМЕНА'));
    await t.pumpAndSettle();
    expect(app.settings.views['translator'], isNot('talk'));

    await io(t, () async {
      final d = Directory('${(await s.appDir()).path}/parts/smart_talk');
      await d.create(recursive: true);
      await File('${d.path}/smart.gguf').writeAsString('x');
    });
    await t.tap(find.text('Разговорный'));
    await pumpUntil(t, find.textContaining('Живой английский'));
    expect(app.settings.views['translator'], 'talk');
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
  Future<String> answer(
    File file,
    String prompt, {
    String? system,
    bool plain = false,
    int most = 900,
  }) async {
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
