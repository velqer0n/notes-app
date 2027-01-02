import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/speech_text.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/read_aloud.dart';
import 'package:notty/services/speech_store.dart';
import 'package:notty/services/voice_store.dart';
import 'package:notty/ui/screens/translator_screen.dart';
import 'package:notty/ui/widgets/now_playing.dart';
import 'package:notty/ui/widgets/up_button.dart';

import 'fakes.dart';
import 'read_aloud_test.dart' show FakeSound, FakeVoice, giveVoices;

Finder key(String k) => find.byKey(Key(k));

/// Four of its own marks, then what was said, as numbers of letters.
class _Other implements SpeechNet {
  final List<double> says;
  _Other(this.says);
  final asked = <(int, int)>[];
  @override
  Future<Float32List> hear(Float32List data, int columns) async {
    asked.add((data.length, columns));
    return Float32List.fromList(says);
  }

  @override
  Future<void> close() async {}
}

Uint8List _tone(double seconds) {
  final n = (seconds * 48000).round();
  final d = Int16List(n * 2);
  for (var i = 0; i < n; i++) {
    d[i * 2] = d[i * 2 + 1] = (8000 * math.sin(2 * math.pi * 440 * i / 48000))
        .round();
  }
  return d.buffer.asUint8List();
}

void main() {
  test('what the other network looks at: even numbers, every 60 ms', () {
    final norm = File('assets/say/hear.txt').readAsStringSync();
    expect(
      [for (final l in norm.trim().split('\n')) l.split(',').length],
      [560, 560],
    );
    final x = Float32List.fromList([
      for (var i = 0; i < 16000; i++)
        0.3 * math.sin(2 * math.pi * 1000 * i / 16000),
    ]);
    final f = foreignFeatures(x, norm);
    expect(f.columns, 17);
    expect(f.data.length, 17 * 560);
    expect(f.data.every((v) => v.isFinite && v.abs() < 20), isTrue);
    // A tone: its band is above the others. The norm is taken out again.
    final [add, by] = [
      for (final l in norm.trim().split('\n'))
        [for (final v in l.split(',')) double.parse(v)],
    ];
    final row = [
      for (var b = 0; b < 80; b++) f.data[8 * 560 + b] / by[b] - add[b],
    ];
    final top = row.indexOf(row.reduce(math.max));
    // 1000 Hz of 80 bands from 20 Hz to 8 kHz.
    expect(top, inInclusiveRange(26, 29));
    expect(foreignFeatures(Float32List(10), norm).columns, 0);
  });

  test('letters without spaces are cut into sentences too', () {
    final l = ['<unk>', '你', '好', '。', '▁Hi', '▁you', '!'];
    final r = readBest(
      [1, 1, 0, 2, 3, 0, 4, 5, 6],
      l,
      blank: 0,
      step: foreignStep,
    );
    expect([for (final s in r) s.text], ['你好。', 'Hi you!']);
    expect(r.last.at, foreignStep * 6);
    // A short phrase comes by words: no spaces stay between them.
    expect(
      readBest([1, 3, 2], ['', 'うち', '中学', '▁'], blank: 0).single.text,
      'うち中学',
    );
  });

  group('the translator', () {
    final base = VoiceStore.base, own = VoiceStore.own;
    final others = SpeechStore.otherFiles;
    final english = SpeechStore.englishFiles;
    late FakeVoice voice;
    late FakeSound sound;
    setUp(() {
      voice = FakeVoice();
      sound = FakeSound();
      ReadAloud.makeEngine = (_) => voice;
      NowPlaying.makePlayer = () => sound;
      const zeros =
          '01d448afd928065458cf670b60f5a594d735af0172c8d67f22a81680132681ca';
      VoiceStore.base = [
        for (final f in base) VoiceFile(f.name, '', 10, zeros),
      ];
      VoiceStore.own = [for (final f in own) VoiceFile(f.name, '', 10, zeros)];
      SpeechStore.otherFiles = const [
        VoiceFile('speech.onnx', 'x', 3, ''),
        VoiceFile('letters.txt', 'x', 26, ''),
      ];
      SpeechStore.englishFiles = const [VoiceFile('speech.onnx', 'x', 3, '')];
    });
    tearDown(() async {
      await ReadAloud.instance.reset();
      VoiceStore.instance.reset();
      VoiceStore.base = base;
      VoiceStore.own = own;
      SpeechStore.otherFiles = others;
      SpeechStore.englishFiles = english;
      SpeechStore.make = null;
      SpeechStore.others.reset();
      SpeechStore.english.reset();
    });

    Future<void> open(
      WidgetTester t,
      FakeServices s, {
      String text = '',
    }) async {
      s.light = FakeLight();
      await io(t, () async {
        final d = Directory('${(await s.appDir()).path}/parts/light')
          ..createSync(recursive: true);
        for (final w in lightFiles.keys) {
          for (final f in lightFiles[w]!) {
            File('${d.path}/${lightBare(f)}').writeAsStringSync('x');
          }
        }
        final h = Directory('${(await s.appDir()).path}/speech_other')
          ..createSync(recursive: true);
        File('${h.path}/speech.onnx').writeAsBytesSync([1, 2, 3]);
        File('${h.path}/letters.txt')
            .writeAsStringSync('<unk> 0\n你 1\n好 2\n。 3\n');
        final e = Directory('${(await s.appDir()).path}/speech_en')
          ..createSync(recursive: true);
        File('${e.path}/speech.onnx').writeAsBytesSync([1, 2, 3]);
        await giveVoices(s, ['F1']);
      });
      unawaited(
        Navigator.of(t.element(find.byType(Scaffold).first)).push(
          MaterialPageRoute<void>(builder: (_) => TranslatorScreen(text: text)),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('said in Chinese: heard, translated, said in Russian', (
      t,
    ) async {
      final (app, s) = await startApp(t);
      await setupVault(t);
      final net = _Other([9, 9, 9, 9, 1, 0, 2, 3]);
      SpeechStore.make = (_) async => net;
      s.recorded = _tone(3);
      await open(t, s);
      // The pair is one tap, and the microphones follow it.
      await t.tap(key('trPair_zh'));
      await t.pumpAndSettle();
      expect(key('trMic_zh'), findsOneWidget);
      expect(key('trMic_ru'), findsOneWidget);
      await t.tap(key('trMic_zh'));
      await pumpUntil(t, key('recordTranslate'));
      // Nothing to be kept by mistake here.
      expect(key('recordSave'), findsNothing);
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(key('recordTranslate'));
      await pumpUntil(t, key('trOut'));
      expect(net.asked, hasLength(1));
      expect(t.widget<TextField>(key('trIn')).controller!.text.trim(), '你好。');
      expect(s.light!.asked.single.$1, ['zh-en', 'en-ru']);
      for (var i = 0; i < 40 && sound.played.isEmpty; i++) {
        await pumpIo(t, rounds: 3);
      }
      expect(voice.langs.toSet(), {'ru'});
      expect(sound.played, hasLength(1));
      sound.done.add(null);
      await pumpIo(t, rounds: 10);
      expect(find.text('Стоп'), findsNothing);

      // Silent, if so wished; remembered.
      await t.ensureVisible(key('trAloud'));
      await t.tap(key('trAloud'));
      await pumpIo(t);
      expect(app.settings.views['trAloud'], false);

      // Large, for the one beside.
      await t.ensureVisible(key('trLarge'));
      await t.pumpAndSettle();
      await t.tap(key('trLarge'));
      await t.pumpAndSettle();
      expect(key('trLargeText'), findsOneWidget);
    });

    testWidgets('no microphone: said so, what was typed stays', (t) async {
      final (_, s) = await startApp(t);
      await setupVault(t);
      await open(t, s, text: 'Hello');
      await t.tap(key('trMic_en'));
      await pumpUntil(t, find.text('Нет доступа к микрофону'));
      expect(t.widget<TextField>(key('trIn')).controller!.text, 'Hello');
      await t.pump(const Duration(seconds: 10));
    });
  });

  testWidgets('a long list has a way to its beginning', (t) async {
    final c = ScrollController();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpButton(
            child: ListView.builder(
              controller: c,
              itemCount: 300,
              itemBuilder: (_, i) => SizedBox(height: 50, child: Text('$i')),
            ),
          ),
        ),
      ),
    );
    await t.drag(find.byType(ListView), const Offset(0, -500));
    await t.pumpAndSettle();
    expect(key('listUp'), findsNothing);
    c.jumpTo(8000);
    await t.pump();
    // Only once it is being scrolled back.
    await t.drag(find.byType(ListView), const Offset(0, 200));
    await t.pump();
    await t.tap(key('listUp'));
    await t.pumpAndSettle();
    expect(c.offset, 0);
    expect(key('listUp'), findsNothing);
  });

  testWidgets('a copy brings the settings back too', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    await io(t, () async {
      await app.vault.createNode(NodeType.note, null, title: 'Кит');
      await app.updateSettings(
        app.settings.copyWith(
          views: {
            ...app.settings.views,
            'translator': 'small',
            'trAloud': false,
          },
        ),
      );
      await app.vault.flush();
      final zip = File('${s.root.path}/c.zip');
      await app.vault.store.exportBackup(zip);
      final was = app.settings.toJson();
      await app.updateSettings(const AppSettings());
      expect1 = was;
      await app.restoreBackup(zip, 'master');
      // Closed after it: the settings come with the notes.
      if (!app.isUnlocked) await app.unlock('master');
      expect2 = app.settings.toJson();
    });
    expect(expect2['views'], expect1['views']);
    expect(expect2, expect1);
  });
}

late Map<String, dynamic> expect1, expect2;
