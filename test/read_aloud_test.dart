import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/sayable.dart';
import 'package:notty/data/score.dart';
import 'package:notty/data/speech.dart';
import 'package:notty/data/story.dart';
import 'package:notty/services/directed.dart';
import 'package:notty/services/read_aloud.dart';
import 'package:notty/services/voice_engine.dart';
import 'package:notty/services/voice_store.dart';
import 'package:notty/services/voiced_store.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/story/cast_screen.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/score_screen.dart';
import 'package:notty/ui/widgets/now_playing.dart';

import 'fakes.dart';
import 'helpers.dart';

class FakeVoice extends VoiceEngine {
  final said = <(String text, String voice)>[];
  final langs = <String>[];
  bool closed = false;
  @override
  int get rate => 44100;
  @override
  Future<Float32List> say(
    String text,
    String voice, {
    double speed = 1,
    int steps = 8,
    String lang = 'ru',
  }) async {
    said.add((text, voice));
    langs.add(lang);
    return Float32List(4410);
  }

  @override
  Future<void> close() async => closed = true;
}

class FakeSound implements SoundPlayer {
  final played = <String>[];
  final done = StreamController<void>.broadcast();
  String state = '';
  @override
  Future<void> play(String path) async {
    played.add(path);
    state = 'playing';
  }

  @override
  Future<void> pause() async => state = 'paused';
  @override
  Future<void> resume() async => state = 'playing';
  @override
  Future<void> stop() async => state = 'stopped';
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setRate(double r) async {}
  @override
  Future<void> setLoop(bool on) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> dispose() async {}
  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<void> get completed => done.stream;
}

const _talk =
    '— Привет, — сказала Лена. — Ты где был?\n'
    '— Дома, — ответил Рен.\n'
    'Лена вздохнула.\n'
    '— Ясно.';

late FakeVoice voice;
late FakeSound sound;

/// Voices «on the phone»: tiny files in place of the real ones.
Future<void> giveVoices(FakeServices s, [List<String>? ids]) async {
  final d = Directory('${s.root.path}/voices')..createSync(recursive: true);
  for (final f in VoiceStore.base) {
    File('${d.path}/${f.name}').writeAsBytesSync(List.filled(f.size, 0));
  }
  for (final id in ids ?? ['F1', 'F2', 'F3', 'F4', 'M1', 'M2']) {
    final f = VoiceStore.own.firstWhere((x) => x.name == '$id.json');
    File('${d.path}/${f.name}').writeAsBytesSync(List.filled(f.size, 0));
  }
  await VoiceStore.instance.look(s);
}

void main() {
  final realBase = VoiceStore.base, realOwn = VoiceStore.own;
  setUp(() async {
    voice = FakeVoice();
    sound = FakeSound();
    ReadAloud.makeEngine = (_) => voice;
    NowPlaying.makePlayer = () => sound;
    // 10 zeros and their fingerprint.
    const zeros =
        '01d448afd928065458cf670b60f5a594d735af0172c8d67f22a81680132681ca';
    VoiceStore.base = [
      for (final f in realBase) VoiceFile(f.name, f.url, 10, zeros),
    ];
    VoiceStore.own = [
      for (final f in realOwn) VoiceFile(f.name, f.url, 10, zeros),
    ];
  });
  tearDown(() async {
    await ReadAloud.instance.reset();
    VoiceStore.instance.reset();
    VoiceStore.base = realBase;
    VoiceStore.own = realOwn;
  });

  group('text as it is said', () {
    void same(String a, String b) => test(a, () => expect(sayable(a), b));
    same('В 1995 году', 'В тысяча девятьсот девяносто пятом году');
    same('к 2003 году', 'к две тысячи третьем году');
    same('в 2000 году', 'в двухтысячном году');
    same('Глава 12', 'Глава двенадцать');
    same('в 21:30', 'в двадцать один тридцать');
    same('в 9:05', 'в девять ноль пять');
    same('ровно в 7:00', 'ровно в семь ровно');
    same('2 минуты и 2 дня', 'две минуты и два дня');
    same(
      '21 девушка, 12 000 рублей',
      'двадцать одна девушка, двенадцать тысяч рублей',
    );
    same('на 3-м этаже, 5-я палата', 'на третьем этаже, пятая палата');
    same('100% и №7', 'сто процентов и номер семь');
    same('яблоки, груши и т. д.', 'яблоки, груши и так далее.');
    same('СТОЙ!!!!! Ааааааа…', 'Стой! Аааа...');
    same('Привет 😊♥ «друг»', 'Привет друг');
    same('***', '');
    same('ФБР и США', 'ФБР и США');
    same('М-м-м… А-ах!', 'Ммм... Аах!');
    same('кто-то, во-вторых, П-подожди', 'кто-то, во-вторых, П-подожди');
    same('ЕГЭ, ВУЗ, VIP и HP', 'Егэ, Вуз, вип и эйч пи');
    same('Г-н Танака и д-р Сато', 'господин Танака и доктор Сато');
    same('НЕТ! ТЫ КТО', 'Нет! Ты Кто');
    same(
      '87770001122',
      'восемь семь семь семь ноль ноль ноль один один два два',
    );
    test('own words, with endings too', () {
      const w = {'кьёраку': 'кёраку', 'айзен*': 'Айзэн'};
      expect(
        sayable('Кьёраку видел Айзена и айзен-куна', w),
        'кёраку видел Айзэна и Айзэн-куна',
      );
    });
    test('pieces are whole sentences and cover everything', () {
      final rnd = math.Random(4);
      for (var k = 0; k < 200; k++) {
        final t = [
          for (var i = 0; i < 40; i++)
            ['Да.', 'слово', 'Нет!', 'дом,', '— Ага', 'А. С. Пушкин', '…'][rnd
                .nextInt(7)],
        ].join(' ');
        var at = 0;
        for (final (a, b) in sayPieces(t)) {
          expect(t.substring(at, a).trim(), '');
          expect(b, greaterThan(a));
          expect(b - a, lessThanOrEqualTo(180));
          at = b;
        }
        expect(t.substring(at).trim(), '');
      }
      expect(sayPieces('Я'), [(0, 1)]);
      expect(sayPieces('А' * 500).length, greaterThan(2));
    });
  });

  test('letters are given to the network as it was taught', () {
    final index = List.generate(0x10000, (i) => i);
    expect(
      String.fromCharCodes(speechIds('Ещё раз — стой, Аки', index)),
      '<ru>Еще\u0308 раз - стои\u0306, Аки.</ru>',
    );
    // A letter it does not know is left out, not said wrong.
    index['☃'.codeUnitAt(0) < index.length ? 0 : 1] = 1;
    expect(speechIds('☃', index).length, '<ru>.</ru>'.length);
  });

  test('a sound file: size, loudness, height, silence', () {
    final x = Float32List.fromList([
      for (var i = 0; i < 44100; i++) math.sin(i / 20) * 0.9,
    ]);
    final plain = wavOf(x, 44100, silence: 0.5);
    expect(plain.length, 44 + 2 * (44100 + 22050));
    final high = wavOf(x, 44100, pitch: 1.25);
    expect((high.length - 44) / 2, closeTo(44100 / 1.25, 2));
    final loud = ByteData.sublistView(wavOf(x, 44100, gain: 3), 44);
    for (var i = 0; i < 44100; i++) {
      expect(
        loud.getInt16(i * 2, Endian.little).abs(),
        lessThanOrEqualTo(32767),
      );
    }
  });

  testWidgets('«ё» comes back where it is meant', (tester) async {
    final b = await io(tester, () => rootBundle.load('assets/say/yo.txt.gz'));
    final yo = openYo(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
    expect(yo.length, greaterThan(50000));
    expect(
      withYo('Еще идет теплый дождь, Алена.', yo),
      'Ещё идёт тёплый дождь, Алёна.',
    );
    // «Все» may be «всё»: not touched.
    expect(withYo('Все небо', yo), 'Все небо');
  });

  Future<Node> story(
    WidgetTester tester,
    dynamic app,
    String title,
    List<String> parts,
  ) => io(tester, () async {
    final n = await app.vault.createNode(
      NodeType.note,
      null,
      title: title,
      template: 'story',
    ) as Node;
    n.sections = [
      for (final (i, t) in parts.indexed)
        Section(title: 'Глава ${i + 1}')
          ..write([Block(text: t)], DateTime.now()),
    ];
    await app.vault.save(n);
    return n;
  });

  /// The phrase that sounds ends.
  Future<void> ends(WidgetTester tester) async {
    sound.done.add(null);
    await pumpIo(tester);
    await tester.pump();
  }

  testWidgets('a story by roles: voices, order, the place, the end', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Клинок', [_talk, 'Конец.']);
    final r = ReadAloud.instance;
    await io(tester, () => r.start(s, app.vault, n));
    await pumpUntil(tester, find.byKey(const Key('readingBar')));
    expect(r.error, isNull);
    final by = {for (final p in r.cast.people) p.name: p.lines};
    expect(by, {'Лена': 2, 'Рен': 1});
    expect(
      [for (final p in r.phrases) '${p.who}: ${p.say}'],
      [
        '*author: Глава один',
        'лена: Привет,',
        '*author: сказала Лена.',
        'лена: Ты где был?',
        'рен: Дома,',
        '*author: ответил Рен.',
        '*author: Лена вздохнула.',
        'лена: Ясно.',
        '*author: Глава два',
        '*author: Конец.',
      ],
    );
    for (var i = 0; i < 20 && r.playing; i++) {
      await pumpIo(tester);
      await ends(tester);
    }
    expect(r.playing, isFalse);
    expect(sound.played.length, 10);
    expect(sound.played.toSet().length, 10);
    // The author and those who speak differ.
    final author = r.cast.author.voice;
    expect(voice.said.first.$2, author);
    expect(voice.said[1].$2, isNot(author));
    expect(VoiceStore.info(voice.said[4].$2)!.her, isFalse);
    expect(readParts(n).length, 2);
    // Kept in the story itself, no notes made.
    expect(Cast.of(n).people.length, 2);
    expect(app.vault.all.length, 1);
    await io(tester, r.stop);
    expect(voice.closed, isTrue);
    expect(
      Directory('${(await io(tester, s.tempDir)).path}_say').existsSync(),
      isFalse,
    );
  });

  group('a long book', () {
    setUp(() => ReadAloud.longBook = 10);
    tearDown(() => ReadAloud.longBook = 40000);

    /// What was said, in order; [r] reads to the end.
    Future<List<String>> toTheEnd(WidgetTester tester, ReadAloud r) async {
      final heard = <String>[];
      for (var i = 0; i < 60 && r.playing; i++) {
        await pumpIo(tester);
        if (r.now case final p? when !r.waiting) heard.add(p.say);
        await ends(tester);
      }
      return heard;
    }

    testWidgets('begins with the part at hand, then goes on through all', (
      tester,
    ) async {
      final (app, s) = await startApp(tester);
      await setupVault(tester);
      await io(tester, () => giveVoices(s));
      final n = await story(tester, app, 'Книга', [
        _talk,
        'Вторая. Ещё слово.',
        'Третья.',
      ]);
      final r = ReadAloud.instance;
      final sizes = <int>{};
      void look() => sizes.add(r.phrases.length);
      r.addListener(look);
      addTearDown(() => r.removeListener(look));
      await io(
        tester,
        () => r.start(s, app.vault, n, from: Place(n.sections[1].id, -1)),
      );
      // Only the second part at first, all three after.
      expect(sizes.length, greaterThan(1));
      final all = [for (final p in r.phrases) p.say];
      expect({for (final p in r.phrases) p.part}, {0, 1, 2});
      final from = r.phrases.indexWhere((p) => p.part == 1);
      expect(r.index, greaterThanOrEqualTo(from));
      expect(await toTheEnd(tester, r), all.sublist(from));
      expect(r.playing, isFalse);
      expect(r.error, isNull);
      expect(sound.played.toSet().length, sound.played.length);
      expect(readParts(n), containsAll([n.sections[1].id, n.sections[2].id]));
    });

    testWidgets('another part asked for, or a stop, before the rest came', (
      tester,
    ) async {
      final (app, s) = await startApp(tester);
      await setupVault(tester);
      await io(tester, () => giveVoices(s));
      final n = await story(tester, app, 'Книга', [_talk, 'Вторая.', 'Три.']);
      final r = ReadAloud.instance;
      var asked = false;
      void look() {
        if (asked || r.opening || r.phrases.isEmpty) return;
        asked = true;
        unawaited(r.goTo(Place(n.sections[2].id, -1)));
      }

      r.addListener(look);
      await io(tester, () => r.start(s, app.vault, n));
      r.removeListener(look);
      await pumpIo(tester);
      expect(r.now!.part, 2);
      expect((await toTheEnd(tester, r)).last, 'Три.');

      var stopped = false;
      void halt() {
        if (stopped || r.opening || r.phrases.isEmpty) return;
        stopped = true;
        unawaited(r.stop());
      }

      r.addListener(halt);
      await io(tester, () => r.start(s, app.vault, n));
      r.removeListener(halt);
      await pumpIo(tester);
      expect(r.active, isFalse);
      expect(r.playing, isFalse);
    });
  });

  testWidgets('«Разметка»: thoughts change their voice phrase by phrase', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Дорога', [
      'Лена молчала.',
      '— Иди сюда, — сказала Лена. — Живо! Я жду. Ну!\n'
          '*Зачем я это делал? Не знаю.*\n'
          '— Прости, — ответил Рен. — Я иду.\n'
          '*Ведь всё сама делала.*\n'
          '*Сам делал.*\n'
          '— Рен, говори, — сказала Лена.',
    ]);
    n.data['score'] = '''
#разметка 1
#часть: Глава 2
«Живо» | манера=приказ | пауза=2
«Я жду» | манера=угроза
«Зачем я это делал» | голос=Роман
«Прости» | состояние=кляп начать
«Ведь все сама» | голос=женский
«Сам делал» | голос=Рен
«Рен, говори» | состояние=кляп Рен стоп | звук=замок до
«Нет такого» | пауза=1
«Рен, говори» | кто=Маша
''';
    await io(tester, () => app.vault.save(n));
    final cast = await io(tester, () => gatherCast(app.vault, n));
    final (ps, _) = await io(tester, () => phrasesOfNode(app.vault, n));
    Phrase of(String say) => ps.firstWhere((p) => p.say.startsWith(say));
    String? voiceOfPhrase(String say) => voiceOf(of(say), cast).$2;

    // Said in one breath, but the score tells them apart.
    expect((of('Живо').mood, of('Живо').gap), (Mood.order, 2.0));
    expect((of('Я жду').say, of('Я жду').mood), ('Я жду. Ну!', Mood.threat));
    expect(of('Иди').mood, Mood.plain);
    // One thought is one voice, the next has its own.
    expect(voiceOfPhrase('Зачем'), 'M1');
    expect(VoiceStore.info(voiceOfPhrase('Ведь')!)!.her, isTrue);
    expect(voiceOfPhrase('Сам'), cast.men.voice);
    expect(of('Сам').mood, Mood.thought);
    // Gagged is the one who spoke there, all he says till the stop.
    expect(
      [
        for (final p in ps)
          if (p.gag) p.say,
      ],
      ['Прости,', 'Я иду.'],
    );
    // Voiced before the score came: what it does not touch is still good.
    n.data.remove('score');
    final (before, _) = await io(tester, () => phrasesOfNode(app.vault, n));
    final keys = {for (final p in before) voicedKey(p, cast)};
    expect(keys, contains(voicedKey(of('Иди'), cast)));
    expect(keys, isNot(contains(voicedKey(of('Прости'), cast))));
  });

  testWidgets('«Разметка» on its screen: tried, told, kept with its voices', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Клинок', [_talk, 'Конец.']);
    await io(tester, () => gatherCast(app.vault, n));
    Future<void> open() async {
      unawaited(
        Navigator.push<void>(
          tester.element(find.byType(Scaffold).last),
          MaterialPageRoute(builder: (_) => ScoreScreen(nodeId: n.id)),
        ),
      );
      await tester.pumpAndSettle();
      await pumpIo(tester);
    }

    await open();
    expect(find.byKey(const Key('scoreState')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('scoreText')),
      '@Лена: голос=Юна, темп=медленно\n@Кто-то: голос=Вера\n'
      '#часть: Глава 1\n«Ты где был» | манера=угроза\n«Дома» | звук=дверь до',
    );
    await tester.pump(const Duration(seconds: 1));
    await pumpUntil(tester, find.byKey(const Key('scoreState')));
    expect(find.textContaining('Нашлось в тексте: 2 строки'), findsOneWidget);
    expect(find.text('Строка 2: Нет персонажа «Кто-то»'), findsOneWidget);
    expect(find.textContaining('пока не слышны'), findsOneWidget);
    // Only tried: nothing is changed yet.
    expect(Cast.of(n).byId('лена')!.role.voice, isNot('F4'));
    await tester.tap(find.text('Строка 2: Нет персонажа «Кто-то»'));
    await tester.pump();
    Navigator.pop(tester.element(find.byKey(const Key('scoreText'))));
    await tester.pumpAndSettle();
    await pumpIo(tester);
    final lena = Cast.of(n).byId('лена')!.role;
    expect((lena.voice, lena.speed), ('F4', 0.9));
    expect(scoreOf(n), startsWith('@Лена'));

    // A voice chosen by hand afterwards is not taken back.
    await io(tester, () async {
      final c = castOf(app.vault, n)..give('лена', VoiceRole('F2'));
      await saveCast(app.vault, n, c);
    });
    await open();
    await tester.enterText(
      find.byKey(const Key('scoreText')),
      '${scoreOf(n)} | пауза=1',
    );
    Navigator.pop(tester.element(find.byKey(const Key('scoreText'))));
    await tester.pumpAndSettle();
    await pumpIo(tester);
    expect(scoreOf(n), endsWith('пауза=1'));
    expect(Cast.of(n).byId('лена')!.role.voice, 'F2');
    final ask = scoreAsk(n, partNamesOf(n), castOf(app.vault, n));
    expect(ask, contains('Персонажи: Лена (жен.), Рен (муж.).'));
    expect(ask, contains('#часть: Глава 2\n\nКонец.'));
  });

  testWidgets('a long book: one phrase asks for its own chapter only', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    const talk =
        '— Прости, — сказала Лена. — Я пойду.\n'
        '— Иди, — ответил Рен.\n*Сам делал.*';
    final n = await story(tester, app, 'Дорога', [talk, talk, talk]);
    await io(tester, () => knownCast(app.vault, n));
    final names = partNamesOf(n);
    n.data['score'] =
        '#разметка 1\n#часть: Глава 1\n«Иди» | манера=приказ\n'
        '#часть: Глава 3\n«Прости» | пауза=2';
    final id = storyParts(n)[1].id;
    final (all, _) = await io(tester, () => phrasesOfNode(app.vault, n));
    final (own, _) = await io(
      tester,
      () => phrasesOfNode(app.vault, n, only: id),
    );
    expect(own.map((p) => p.part).toSet(), {1});
    expect(
      [for (final p in own) (p.item, p.say, p.who, p.gap)],
      [
        for (final p in all)
          if (p.part == 1) (p.item, p.say, p.who, p.gap),
      ],
    );
    // What is told goes to the same place of the score either way.
    String tell(List<Phrase> of) => tellPhrase(
      scoreOf(n),
      toldAt(of, scoreOf(n), names, 1, 1, 0)!,
      names,
      manner: 'шёпотом',
    );
    expect(tell(own), tell(all));
    expect(tell(own), contains('#часть: Глава 2\n«Иди» | манера=шёпотом'));

    // Known people are not looked for again, till there are other parts.
    expect(n.data['castSeen'], 3);
    n.sections = [
      ...n.sections,
      Section(title: 'Глава 4')..write([
        Block(
          text:
              '— Стой, — сказала Мира.\n— Нет, — сказала Мира.\n'
              '— Стой, — крикнула Мира.',
        ),
      ], DateTime.now()),
    ];
    final cast = await io(tester, () => knownCast(app.vault, n));
    expect(cast.people.map((p) => p.name), contains('Мира'));
    expect(n.data['castSeen'], 4);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('«Как сказать»: one phrase told from the text itself', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Дорога', [
      '— Прости, — сказала Лена. — Я пойду.\n*Сам делал.*',
    ]);
    unawaited(openReader(tester.element(find.byType(Scaffold).last), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    Future<void> hold(String text) async {
      await tester.longPress(find.textContaining(text, findRichText: true));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('holdHow')));
      await pumpUntil(tester, find.byKey(const Key('howKeep')));
      await tester.pumpAndSettle();
    }

    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    Future<void> keep() async {
      await tester.tap(find.byKey(const Key('howKeep')));
      await tester.pumpAndSettle();
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    await hold('Сам делал');
    expect(find.text('«Сам делал.»'), findsOneWidget);
    await tap('howVoice_Глеб');
    await tap('howMood_Mood.shame');
    await tap('howPause_2.0');
    await tester.tap(find.byKey(const Key('howHear')));
    await pumpIo(tester);
    expect(voice.said.last, ('Сам де\u0301лал.', 'M2'));
    await keep();
    expect(
      scoreOf(n),
      '#разметка 1\n#часть: Глава 1\n'
      '«Сам делал» | голос=Глеб | манера=стыд | пауза=2',
    );
    final (ps, _) = await io(tester, () => phrasesOfNode(app.vault, n));
    expect(
      (ps.last.role!.voice, ps.last.mood, ps.last.gap),
      ('M2', Mood.shame, 2.0),
    );
    // Opened again it shows what was told; put back, nothing is left of it.
    await hold('Сам делал');
    bool on(String key) =>
        tester.widget<ChoiceChip>(find.byKey(Key(key))).selected;
    expect(on('howVoice_Глеб'), isTrue);
    expect(on('howMood_Mood.shame'), isTrue);
    expect(on('howPause_2.0'), isTrue);
    await tap('howVoice_null');
    await tap('howMood_null');
    await tap('howPause_null');
    await keep();
    expect(readScore(scoreOf(n)).lines, isEmpty);
    // Two pieces of one paragraph at once.
    await hold('Прости');
    Finder piece(String s) =>
        find.descendant(of: find.byType(ListTile), matching: find.text(s));
    await tester.tap(piece('Прости,'));
    await tester.pump();
    await tap('howMood_Mood.plead');
    await tester.ensureVisible(piece('Я пойду.'));
    await tester.tap(piece('Я пойду.'));
    await tester.pump();
    expect(on('howMood_null'), isTrue);
    await tap('howMood_Mood.whisper');
    await keep();
    expect(
      [for (final l in readScore(scoreOf(n)).lines) (l.quote, l.manner)],
      [('Прости', 'мольба'), ('Я пойду', 'шёпотом')],
    );
    await io(tester, ReadAloud.instance.reset);
    await tester.pumpWidget(const SizedBox());
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 5));
  });

  test('a gag lets through only what is low', () {
    double loud(double hz, bool gag) {
      final x = Float32List.fromList([
        for (var i = 0; i < 44100; i++)
          math.sin(2 * math.pi * hz * i / 44100) * 0.4,
      ]);
      final b = ByteData.sublistView(wavOf(x, 44100, gag: gag), 44);
      var sum = 0.0;
      for (var i = 0; i < 44100; i++) {
        sum += math.pow(b.getInt16(i * 2, Endian.little) / 32768, 2);
      }
      return math.sqrt(sum / 44100);
    }

    expect(loud(200, true), greaterThan(loud(200, false) * 0.8));
    expect(loud(3000, true), lessThan(loud(3000, false) * 0.05));
  });

  testWidgets('pause, jump, one put right, a voice taken away', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Клинок', [_talk]);
    final r = ReadAloud.instance;
    await io(tester, () => r.start(s, app.vault, n));
    await pumpIo(tester);
    await io(tester, r.pause);
    expect(sound.state, 'paused');
    final made = voice.said.length;
    await pumpIo(tester);
    expect(voice.said.length, made, reason: 'nothing is made at a pause');
    await io(tester, r.toggle);
    expect(sound.state, 'playing');
    await io(tester, () => r.jump(7));
    await pumpIo(tester);
    expect(r.now!.say, 'Ясно.');
    expect(placeOf(n), isNotNull);
    // «Ясно» was said by Ren.
    final c = Cast.of(n)
      ..fixes[lineKey(storyParts(n).single.id, '— Ясно.')] = 'рен'
      ..keep(n);
    expect(c.fixes.length, 1);
    await io(tester, r.refresh);
    await pumpIo(tester);
    expect(r.now!.say, 'Ясно.');
    expect(r.speaker, 'Рен');
    expect(VoiceStore.info(voice.said.last.$2)!.her, isFalse);
    // Every man's voice is taken away: a woman reads him.
    await io(tester, () async {
      await VoiceStore.instance.remove(s, 'M1');
      await VoiceStore.instance.remove(s, 'M2');
      await r.refresh();
    });
    await pumpIo(tester);
    expect(VoiceStore.info(voice.said.last.$2)!.her, isTrue);
    await io(tester, r.stop);
  });

  testWidgets('a folder in a row, and on after the app locks itself', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final a = await story(tester, app, 'Первый', ['Раз.']);
    final b = await story(tester, app, 'Второй', ['Два.']);
    final r = ReadAloud.instance;
    await io(tester, () => r.start(s, app.vault, a, queue: [b.id]));
    await pumpIo(tester);
    // The screen is off, then the app locks itself.
    for (final st in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(st);
    }
    await io(tester, app.lock);
    await pumpIo(tester);
    expect(r.playing, isTrue);
    expect(r.private, isTrue);
    for (var i = 0; i < 6 && r.playing; i++) {
      await ends(tester);
      await pumpIo(tester);
    }
    expect(voice.said.map((x) => x.$1), containsAllInOrder(['Раз.', 'Два.']));
    expect(r.playing, isFalse);
    // Back in: what was heard is marked.
    for (final st in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(st);
    }
    await pumpIo(tester);
    await tester.enterText(find.byType(TextField).first, 'master');
    await io(tester, () => app.unlock('master'));
    await pumpIo(tester);
    expect(readParts(app.vault.get(a.id)!).length, 1);
    expect(readParts(app.vault.get(b.id)!).length, 1);
    await io(tester, r.stop);
  });

  testWidgets('one set of voices for a folder, other ones for a part', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final vault = app.vault;
    final folder = await io(
      tester,
      () => vault.createNode(NodeType.folder, null, title: 'Ранобэ'),
    );
    final vols = <Node>[];
    for (final t in ['Том 1', 'Том 2', 'Том 3']) {
      final n = await story(tester, app, t, [_talk, _talk, _talk]);
      n.parentId = folder.id;
      await io(tester, () => vault.save(n));
      vols.add(n);
    }
    // Voices were already chosen in one of them: they are taken along.
    await io(tester, () async {
      final c = await gatherCast(vault, vols[1]);
      c.give('лена', VoiceRole('F4'));
      await saveCast(vault, vols[1], c);
    });
    unawaited(openNode(tester.element(find.byType(Scaffold).last), folder));
    await pumpUntil(tester, find.byKey(const Key('folderVoices')));
    await tester.pumpAndSettle();
    expect(find.text('Слушать подряд · 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('folderVoices')));
    await pumpUntil(tester, find.byKey(const Key('cast_лена')));
    await tester.pumpAndSettle();
    expect(find.textContaining('18 реплик'), findsOneWidget);
    expect(find.textContaining('Для всей папки: 3 рассказа'), findsOneWidget);
    for (final n in vols) {
      expect(castOf(vault, n).roleOf('лена').voice, 'F4');
    }
    // A volume added later has them too, and its newcomers join.
    final v4 = await story(tester, app, 'Том 4', [
      List.filled(4, '— Стой, — сказала Аки.').join('\n'),
    ]);
    v4.parentId = folder.id;
    await io(tester, () async {
      await vault.save(v4);
      await gatherCast(vault, v4);
    });
    expect(castOf(vault, vols[0]).byId('аки')!.role.voice, isNotEmpty);
    expect(castOf(vault, v4).roleOf('лена').voice, 'F4');
    // What is put right in lines is not the folder's.
    await io(tester, () async {
      final c = castOf(vault, v4);
      await fixSpeaker(vault, v4, c, 'x', 'лена');
    });
    expect(castOf(vault, v4).fixes, {'x': 'лена'});
    expect(castOf(vault, vols[0]).fixes, isEmpty);

    // From the second part of the first volume on she sounds otherwise.
    final parts = storyParts(vols[0]);
    Navigator.pop(tester.element(find.byType(CastScreen)));
    await tester.pumpAndSettle();
    unawaited(
      Navigator.push<void>(
        tester.element(find.byType(Scaffold).last),
        MaterialPageRoute(
          builder: (_) => CastScreen(nodeId: vols[0].id, part: parts[1].id),
        ),
      ),
    );
    await pumpUntil(tester, find.byKey(const Key('cast_лена')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Голоса папки «Ранобэ»'), findsOneWidget);
    expect(find.byKey(const Key('cast_аки')), findsNothing);
    await tester.tap(find.byKey(const Key('cast_лена')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('personVoice')));
    await tester.pumpAndSettle();
    // Only the voices on the phone; the others are got from here.
    expect(find.byKey(const Key('role_F5')), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('roleMore')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Соня, Марк, Тимур, Лев'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('role_F2')),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('role_F2')));
    await tester.tap(find.byKey(const Key('place_from')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('roleKeep')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final c = castOf(vault, vols[0]);
    expect(
      [for (final p in parts) c.roleOf('лена', part: p.id).voice],
      ['F4', 'F2', 'F2'],
    );
    expect(castOf(vault, vols[1]).roleOf('лена').voice, 'F4');
    expect(find.textContaining('«Глава 2» и дальше'), findsOneWidget);
    // Just the third one, by the nearest place.
    c.give('лена', VoiceRole('F1'), parts[2].id);
    expect(c.roleOf('лена', part: parts[2].id).voice, 'F1');
    expect(c.roleOf('лена', part: parts[1].id).voice, 'F2');

    // This volume leaves the common voices; then comes back.
    await tester.tap(find.byKey(const Key('castOwn')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(castHome(vault, vols[0]), vols[0]);
    await tester.tap(find.byKey(const Key('castShare')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(castHome(vault, vols[0]), folder);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('voiced beforehand: kept packed, played without computing', (
    tester,
  ) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final vault = app.vault;
    final n = await story(tester, app, 'Клинок', [_talk, 'Конец.']);
    final job = Voicing.instance;
    expect(
      await io(tester, () => job.make(s, vault, [n], title: 'Клинок')),
      isTrue,
    );
    final made = voice.said.length;
    expect(made, 10);
    final st = await io(tester, () => voicedState(vault, n));
    expect((st.ready, st.all), (10, 10));
    // It is not readable on the disk.
    final pack = File('${VoicedPack.folder(vault).path}/${n.id}.pack');
    expect(pack.existsSync(), isTrue);

    // Listening makes nothing.
    final r = ReadAloud.instance;
    await io(tester, () => r.start(s, vault, n));
    for (var i = 0; i < 20 && r.playing; i++) {
      await pumpIo(tester);
      await ends(tester);
    }
    expect(sound.played.length, 10);
    expect(voice.said.length, made);
    await io(tester, r.stop);

    // Another voice for one: only his words are made again.
    await io(tester, () async {
      final c = castOf(vault, n)..give('рен', VoiceRole('M2', 1.2));
      await saveCast(vault, n, c);
    });
    expect((await io(tester, () => voicedState(vault, n))).ready, 9);
    await io(tester, () => job.make(s, vault, [n], title: 'Клинок'));
    expect(voice.said.length, made + 1);

    // Each part as a file.
    final d = await io(tester, tempDir);
    final files = await io(tester, () => job.export(s, vault, n, d));
    expect(
      [for (final f in files!) f.uri.pathSegments.last],
      ['Клинок - 1 Глава 1.m4a', 'Клинок - 2 Глава 2.m4a'],
    );
    expect(files.first.lengthSync(), greaterThan(8 * 8820));

    // A spoiled index: made anew, not broken.
    File('${VoicedPack.folder(vault).path}/${n.id}.idx')
        .writeAsBytesSync([1, 2, 3]);
    expect((await io(tester, () => voicedState(vault, n))).ready, 0);
    // Of a note gone for good nothing is left.
    await io(tester, () => vault.purge(n.id));
    expect(await io(tester, () => VoicedPack.all(vault)), isEmpty);
    expect(pack.existsSync(), isFalse);
    await io(tester, r.reset);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('locked by hand it falls silent', (tester) async {
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Клинок', [_talk]);
    final r = ReadAloud.instance;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await io(tester, () => r.start(s, app.vault, n));
    await pumpIo(tester);
    await io(tester, app.lock);
    await pumpIo(tester);
    expect(r.active, isFalse);
  });

  testWidgets('the reader: listen, the bar, «Это говорит…»', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final (app, s) = await startApp(tester);
    await setupVault(tester);
    await io(tester, () => giveVoices(s));
    final n = await story(tester, app, 'Клинок', [
      [for (var i = 0; i < 40; i++) 'Абзац $i. ${'Слова идут. ' * 8}']
          .join('\n'),
    ]);
    unawaited(openReader(tester.element(find.byType(Scaffold).last), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('readerListen')));
    await pumpUntil(tester, find.byKey(const Key('sayToggle')));
    final r = ReadAloud.instance;
    for (var i = 0; i < 100 && !r.playing; i++) {
      await pumpIo(tester, rounds: 5);
    }
    expect(r.playing, isTrue);
    // Its own bar is here, so the common one is not.
    await tester.pump();
    expect(find.byKey(const Key('readingBar')), findsNothing);
    Finder para(int i) => find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains('Абзац $i.'),
    );
    expect(para(30).hitTestable(), findsNothing);
    // It follows what sounds.
    await io(tester, () => r.jump(r.phrases.indexWhere((p) => p.item == 30)));
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(para(30).hitTestable(), findsOneWidget);
    // Held: who says it.
    await tester.longPress(para(30).hitTestable());
    await tester
        .pumpAndSettle(
          const Duration(milliseconds: 50),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 3),
        )
        .catchError((_) => 0);
    await tester.tap(find.byKey(const Key('holdWho')));
    await pumpUntil(tester, find.byKey(const Key('say_*others')));
    await tester.tap(find.byKey(const Key('say_*others')));
    await pumpIo(tester);
    expect(Cast.of(n).fixes.values, [byOthers]);
    await io(tester, r.stop);
    await tester.pumpWidget(const SizedBox());
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 5));
  });

  test('voices: got, checked, one taken away and got again', () async {
    final s = FakeServices(await tempDir());
    final store = VoiceStore.instance;
    for (final f in [...VoiceStore.base, ...VoiceStore.own]) {
      s.files[f.url] = List.filled(10, 0);
    }
    expect(await store.install(s, ['F1', 'M1']), isTrue);
    expect(store.ready, isTrue);
    expect(store.have, {'F1', 'M1'});
    expect(s.downloads.length, VoiceStore.base.length + 2);
    await store.remove(s, 'F1');
    expect(store.have, {'M1'});
    expect(store.orOther('F1'), 'M1');
    await store.install(s, ['F1']);
    expect(store.have, {'F1', 'M1'});
    expect(s.downloads.length, VoiceStore.base.length + 3);
    // A spoiled file is not taken.
    s.files[VoiceStore.own[1].url] = List.filled(10, 1);
    expect(await store.install(s, ['F2']), isFalse);
    expect(store.have, {'F1', 'M1'});
    // No room: nothing is begun.
    s.free = 1000;
    final n = s.downloads.length;
    expect(await store.install(s, ['F3']), isFalse);
    expect(s.downloads.length, n);
    await store.removeAll(s);
    expect(store.ready, isFalse);
    expect(await store.size(), 0);
  });
}
