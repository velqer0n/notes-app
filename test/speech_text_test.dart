import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/lyrics.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/speech_text.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/speech_store.dart';
import 'package:notty/services/voice_store.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/speech.dart';

import 'fakes.dart';
import 'helpers.dart';

final _letters = speechLetters(
  File('assets/say/speech.txt').readAsStringSync(),
);

/// Rows that say [what], a letter of the file each; '' is silence.
Float32List _rows(List<String> what) {
  final v = _letters.length;
  final p = Float32List(what.length * v)..fillRange(0, what.length * v, -9);
  for (final (i, l) in what.indexed) {
    p[i * v + (l.isEmpty ? v - 1 : _letters.indexOf(l))] = 0;
  }
  return p;
}

class _Net implements SpeechNet {
  final asked = <int>[];
  var closed = 0;
  @override
  Future<Float32List> hear(Float32List data, int columns) async {
    asked.add(columns);
    return _rows(['▁', 'е', 'е', '', 'е', 'а', '.']);
  }

  @override
  Future<void> close() async => closed++;
}

/// [seconds] of a tone at [hz], 48 kHz, two channels.
Uint8List _tone(double seconds, {double hz = 440}) {
  final n = (seconds * 48000).round();
  final d = Int16List(n * 2);
  for (var i = 0; i < n; i++) {
    d[i * 2] = d[i * 2 + 1] = (8000 * math.sin(2 * math.pi * hz * i / 48000))
        .round();
  }
  return d.buffer.asUint8List();
}

void main() {
  setUp(() {
    SpeechStore.instance.reset();
    BackgroundWork.instance.reset();
  });

  test('letters: repeats are one, a full stop ends a sentence', () {
    expect(_letters.length, 257);
    final r = readLetters(
      _rows(['▁', 'е', 'е', '', 'е', '.', '', '▁', 'а', '', '']),
      _letters,
      start: const Duration(seconds: 65),
    );
    expect(r.map((s) => s.text), ['ее.', 'а']);
    expect(r[1].at, const Duration(seconds: 65, milliseconds: 280));
    expect(spokenText(r), 'ее. а');
    expect(spokenLrc(r), '[01:05.00]ее.\n[01:05.28]а');
    expect(timed(parseLyrics(spokenLrc(r))), isTrue);
    // Marks alone are not words.
    expect(readLetters(_rows(['▁', '.', '.']), _letters), isEmpty);
  });

  test('a long silence is a new line', () {
    const s = Duration(seconds: 1);
    expect(
      spokenText([
        Spoken('Раз.', s, s * 2),
        Spoken('Два.', s * 3, s * 4),
        Spoken('Три.', s * 9, s * 10),
      ]),
      'Раз. Два.\nТри.',
    );
  });

  test('a slice ends where it is quiet, and is not cut without need', () {
    final x = Float32List(30 * speechRate)
      ..fillRange(0, 30 * speechRate, 0.3)
      ..fillRange(13 * speechRate, 13 * speechRate + 8000, 0);
    expect(quietEnd(x) / speechRate, inInclusiveRange(13, 13.5));
    expect(quietEnd(Float32List(5 * speechRate)), 5 * speechRate);
  });

  test('the bands: a tone is loudest in its own, high noise is gone', () async {
    final dir = await tempDir();
    Future<Float32List> heard(double hz) async {
      final f = File('${dir.path}/$hz')..writeAsBytesSync(_tone(1, hz: hz));
      return RawSound.of(f, 48000, 2).read(0, speechRate);
    }

    int top(Float32List x) {
      final f = speechFeatures(x);
      expect(f.columns, 99);
      var best = 0;
      for (var b = 1; b < 64; b++) {
        if (f.data[b * 99 + 50] > f.data[best * 99 + 50]) best = b;
      }
      return best;
    }

    final low = top(await heard(440)), high = top(await heard(3000));
    expect(low, inInclusiveRange(10, 13));
    expect(high, inInclusiveRange(39, 43));
    // 12 kHz would come back as 4 kHz if it were not taken away.
    final gone = await heard(12000);
    expect(isSilent(Float32List.sublistView(gone, 200, 15000)), isTrue);
  });

  group('in the app', () {
    late _Net net;
    late List<VoiceFile> was;
    setUp(() {
      net = _Net();
      was = SpeechStore.files;
      SpeechStore.files = const [VoiceFile('speech.onnx', 'x', 3, '')];
      SpeechStore.make = (_) async => net;
    });
    tearDown(() {
      SpeechStore.files = was;
      SpeechStore.make = null;
    });

    Future<Node> note(WidgetTester tester, FakeServices s, app) =>
        io(tester, () async {
          final n = await app.vault.createNode(
            NodeType.note,
            null,
            title: 'Мысли',
          );
          final f = File('${s.root.path}/r.m4a')..writeAsBytesSync(_tone(25));
          await app.vault.addFileAttachment(
            n,
            f,
            kind: AttachmentKind.audio,
            name: 'Запись.m4a',
          );
          return n as Node;
        });

    testWidgets('no network yet: offered, and nothing is lost', (tester) async {
      final (app, s) = await startApp(tester);
      await setupVault(tester);
      final n = await note(tester, s, app);
      final ctx = tester.element(find.byType(Scaffold).last);
      unawaited(attachmentToText(ctx, n, n.attachments.single));
      await pumpUntil(tester, find.byKey(const Key('tongue_ru')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tongue_ru')));
      await tester.pump();
      await pumpIo(tester);
      expect(find.text('Скачать распознавание?'), findsOneWidget);
      await tester.tap(find.text('ОТМЕНА'));
      await tester.pumpAndSettle();
      expect(BackgroundWork.instance.tasks, isEmpty);
    });

    testWidgets('a sound of the note: its words by time, and into the text', (
      tester,
    ) async {
      final (app, s) = await startApp(tester);
      await setupVault(tester);
      final n = await note(tester, s, app);
      await io(tester, () async {
        File('${(await s.appDir()).path}/speech/speech.onnx')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1, 2, 3]);
      });
      final ctx = tester.element(find.byType(Scaffold).last);
      unawaited(attachmentToText(ctx, n, n.attachments.single));
      await pumpUntil(tester, find.byKey(const Key('tongue_ru')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tongue_ru')));
      await tester.pump();
      for (
        var i = 0;
        i < 60 && !BackgroundWork.instance.tasks.any((t) => !t.running);
        i++
      ) {
        await pumpIo(tester, rounds: 10);
      }
      final t = BackgroundWork.instance.tasks.single;
      expect(t.result, 'Готово');
      // 25 seconds: two slices, and the network is let go.
      expect(net.asked, hasLength(2));
      expect(net.closed, 1);
      final now = app.vault.get(n.id)!;
      final words = await io(
        tester,
        () => app.vault.readLyrics(now, now.attachments.first),
      );
      expect(words, startsWith('[00:00.00]ееа.\n['));
      await tester.tap(find.text('ПОКАЗАТЬ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('ocrInsert')));
      await pumpIo(tester);
      expect(app.vault.get(n.id)!.text, contains('ееа.'));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a new record straight into the text, kept too', (
      tester,
    ) async {
      final (app, s) = await startApp(tester);
      await setupVault(tester);
      final n = await io(
        tester,
        () => app.vault.createNode(NodeType.note, null, title: 'Мысли'),
      );
      await io(tester, () async {
        File('${(await s.appDir()).path}/speech/speech.onnx')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1, 2, 3]);
      });
      s.recorded = _tone(3);
      unawaited(openNode(tester.element(find.byType(Scaffold).last), n));
      await pumpIo(tester);
      await tester.ensureVisible(find.byKey(const Key('bar_audio')));
      await tester.tap(find.byKey(const Key('bar_audio')));
      await pumpIo(tester);
      await tester.tap(find.byKey(const Key('recordText')));
      await pumpUntil(tester, find.byKey(const Key('ocrInsert')));
      // The sheet is still sliding in.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('ocrInsert')));
      await pumpIo(tester);
      final now = app.vault.get(n.id)!;
      expect(now.text, 'ееа.');
      expect(now.attachments.single.kind, AttachmentKind.audio);
      await tester.pump(const Duration(seconds: 10));
    });
  });
}
