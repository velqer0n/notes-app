import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/editor/sound_dsp.dart';
import 'package:notty/editor/sound_edit.dart';
import 'package:notty/editor/sound_engine.dart';

import 'helpers.dart';

typedef Fn = double Function(double t);
double Function(double) tone(double hz, [double a = 0.3]) =>
    (t) => a * math.sin(2 * math.pi * hz * t);

void main() {
  late Directory tmp;
  setUp(() async => tmp = await tempDir());
  var n = 0;

  Sound make(double secs, Fn f, {int rate = soundRate, int channels = 2}) {
    final frames = (secs * rate).round();
    final s = Int16List(frames * channels);
    for (var i = 0; i < frames; i++) {
      final v = (f(i / rate) * 32767).round().clamp(-32768, 32767);
      for (var c = 0; c < channels; c++) {
        s[i * channels + c] = v;
      }
    }
    final raw = '${tmp.path}/r${n++}', to = '${tmp.path}/s$n';
    File(raw).writeAsBytesSync(Uint8List.sublistView(s));
    final r = takeIn(raw, to, rate: rate, channels: channels);
    return Sound(to, r.frames, r.peaks, noiseOf(to, r.frames));
  }

  /// The left channel of [e].
  Float32List play(SoundEdit e, Map<String, Sound> of, {int at = 0}) {
    final m = Mixer(e, {
      for (final x in of.entries) x.key: x.value.source,
    }, at: at);
    final out = <double>[];
    final b = Float32List(5000 * 2);
    for (;;) {
      final k = m.read(b, 5000);
      if (k == 0) break;
      for (var i = 0; i < k; i++) {
        out.add(b[i * 2]);
      }
    }
    m.close();
    return Float32List.fromList(out);
  }

  /// How much of [hz] there is around [at] seconds: its amplitude.
  double hear(Float32List s, double hz, double at, [double long = 0.2]) {
    final from = seconds(at), k = seconds(long);
    var a = 0.0, b = 0.0;
    for (var i = 0; i < k; i++) {
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / k);
      a += s[from + i] * w * math.cos(2 * math.pi * hz * i / soundRate);
      b += s[from + i] * w * math.sin(2 * math.pi * hz * i / soundRate);
    }
    return math.sqrt(a * a + b * b) * 4 / k;
  }

  double loud(Float32List s, double from, double to) {
    var e = 0.0;
    for (var i = seconds(from); i < seconds(to); i++) {
      e += s[i] * s[i];
    }
    return math.sqrt(e / seconds(to - from));
  }

  /// The biggest jump between neighbours: a click is a big one.
  double jump(Float32List s) {
    var m = 0.0;
    for (var i = 1; i < s.length; i++) {
      m = math.max(m, (s[i] - s[i - 1]).abs());
    }
    return m;
  }

  test('untouched, it is the file, sample for sample', () {
    final a = make(1, tone(440));
    final s = play(SoundEdit.whole(a.frames), {'': a});
    expect(s.length, soundRate);
    for (var i = 200; i < s.length - 200; i++) {
      expect(s[i], closeTo(tone(440)(i / soundRate), 1e-4));
    }
  });

  test('another rate and one channel come in right', () {
    final a = make(2, tone(1000), rate: 22050, channels: 1);
    expect(a.frames, 2 * soundRate);
    final s = play(SoundEdit.whole(a.frames), {'': a});
    expect(hear(s, 1000, 1), closeTo(0.3, 0.01));
    expect(a.peaks[100], closeTo(0.3 * 255, 2));
  });

  test('cut out, kept, put in: lengths, places, no clicks', () {
    // A second of each tone.
    final a = make(4, (t) => tone(300.0 + 200 * t.floor())(t));
    final e = SoundEdit.whole(a.frames);
    final c = e.cut(seconds(1), seconds(2));
    expect(c.length, seconds(3));
    final s = play(c, {'': a});
    expect(hear(s, 300, 0.4), closeTo(0.3, 0.02));
    expect(hear(s, 700, 1.4), closeTo(0.3, 0.02));
    expect(hear(s, 900, 2.4), closeTo(0.3, 0.02));
    expect(jump(s), lessThan(0.05));

    final k = e.keep(seconds(1.2), seconds(2.8));
    expect(k.length, seconds(1.6));
    expect(hear(play(k, {'': a}), 500, 0.3), closeTo(0.3, 0.02));

    // The piece put back where it was: the same as nothing done.
    final back = c.insert(seconds(1), e.slice(seconds(1), seconds(2)));
    expect(back.joined, hasLength(1));
    expect(back.copyWith(line: back.joined).isPlain(a.frames), isTrue);
    // A cut alone changes nothing that is heard.
    final split = play(e.splitAt(seconds(1.7)), {'': a});
    final whole = play(e, {'': a});
    for (var i = 0; i < whole.length; i += 7) {
      expect(split[i], closeTo(whole[i], 1e-6));
    }
  });

  test('speed keeps the pitch, pitch keeps the length', () {
    final a = make(4, tone(440));
    for (final x in [0.5, 1.5, 2.0]) {
      final (e, end) = SoundEdit.whole(a.frames)
          .change(0, a.frames, (p) => p.copyWith(speed: x));
      expect(end, (a.frames / x).round());
      final s = play(e, {'': a});
      expect(s.length, end);
      expect(hear(s, 440, 1), greaterThan(0.27), reason: '$x');
      expect(jump(s), lessThan(0.06));
    }
    final (e, _) = SoundEdit.whole(a.frames)
        .change(0, a.frames, (p) => p.copyWith(pitch: 12));
    final s = play(e, {'': a});
    expect(s.length, a.frames);
    expect(hear(s, 880, 2), greaterThan(0.27));
    expect(hear(s, 440, 2), lessThan(0.02));
  });

  test('backwards, split or not, is backwards whole', () {
    final a = make(2, (t) => tone(t < 1 ? 400 : 800)(t));
    final e = SoundEdit.whole(a.frames).splitAt(seconds(0.7));
    final s = play(e.reversed(0, a.frames), {'': a});
    expect(hear(s, 800, 0.4), closeTo(0.3, 0.02));
    expect(hear(s, 400, 1.4), closeTo(0.3, 0.02));
    // Cut in two inside: goes on in the right direction.
    final r = e.reversed(0, a.frames).splitAt(seconds(1.5));
    expect(r.joined, hasLength(1));
  });

  test('volume, fades, something over it', () {
    final a = make(3, tone(440)), b = make(1, tone(1000));
    var (e, _) = SoundEdit.whole(a.frames)
        .change(seconds(1), seconds(2), (p) => p.copyWith(volume: 0.5));
    e = e.fade(seconds(2), seconds(3), down: seconds(1));
    e = e.copyWith(over: [Over(Piece('b', 0, b.frames), seconds(1), 'Б')]);
    final s = play(e, {'': a, 'b': b});
    expect(hear(s, 440, 0.4), closeTo(0.3, 0.02));
    expect(hear(s, 440, 1.4), closeTo(0.15, 0.02));
    expect(hear(s, 1000, 1.4), closeTo(0.3, 0.02));
    expect(hear(s, 1000, 2.4), lessThan(0.01));
    expect(loud(s, 2.95, 3), lessThan(0.01));
    expect(e.files, {'b'});

    // What is over moves with a cut, and loses its start when kept from
    // its middle.
    expect(e.cut(0, seconds(0.5)).over.single.at, seconds(0.5));
    final k = e.keep(seconds(1.5), seconds(3)).over.single;
    expect((k.at, k.piece.from), (0, seconds(0.5)));

    // Played from the middle, it is the same place.
    final m = play(e, {'': a, 'b': b}, at: seconds(1.2));
    expect(m.length, seconds(1.8));
    for (var i = 500; i < m.length; i += 11) {
      expect(m[i], closeTo(s[seconds(1.2) + i], 1e-3));
    }
  });

  test('noise goes, the voice stays', () {
    final rnd = math.Random(1);
    // Bursts of a tone over an even hiss.
    double f(double t) =>
        (rnd.nextDouble() - 0.5) * 0.08 + (t % 1 > 0.5 ? tone(700)(t) : 0);
    final a = make(6, f);
    final before = play(SoundEdit.whole(a.frames), {'': a});
    final after = play(SoundEdit.whole(a.frames).copyWith(noise: 0.7), {'': a});
    expect(after.length, before.length);
    expect(loud(after, 3.1, 3.4), lessThan(loud(before, 3.1, 3.4) * 0.15));
    expect(hear(after, 700, 3.65), greaterThan(0.27));
  });

  test('equalizer, evening out, no clipping, echo', () {
    final a = make(4, (t) => tone(60, 0.1)(t) + tone(9000, 0.1)(t));
    final e = SoundEdit.whole(a.frames);
    final s = play(e.copyWith(eq: eqReady['Телефон']), {'': a});
    expect(hear(s, 60, 1), lessThan(0.03));
    final bass = play(e.copyWith(eq: eqReady['Больше баса']), {'': a});
    expect(hear(bass, 60, 1), greaterThan(0.17));
    expect(hear(bass, 9000, 1), closeTo(0.1, 0.015));

    final q = make(12, (t) => tone(440, t < 6 ? 0.02 : 0.5)(t));
    final ev = play(SoundEdit.whole(q.frames).copyWith(even: 1), {'': q});
    expect(loud(ev, 10, 11) / loud(ev, 4, 5), lessThan(3));

    final (big, _) = e.change(0, a.frames, (p) => p.copyWith(volume: 4));
    final loudOne = make(1, tone(300, 0.9));
    final c = play(big, {'': loudOne});
    expect(c.fold(0.0, (m, v) => math.max(m, v.abs())), lessThan(0.98));

    final click = make(2, (t) => t < 0.05 ? tone(500)(t) : 0);
    final ec = play(SoundEdit.whole(click.frames).copyWith(echo: 0.8), {
      '': click,
    });
    expect(loud(ec, 0.3, 0.35), greaterThan(0.05));
    final hall = play(SoundEdit.whole(click.frames).copyWith(hall: 0.8), {
      '': click,
    });
    expect(loud(hall, 0.1, 0.3), greaterThan(0.005));
    expect(loud(hall, 1.7, 1.9), lessThan(loud(hall, 0.1, 0.3)));
  });

  test('silence is found and goes, words keep their edges', () {
    final a = make(
      6,
      (t) => (t > 1 && t < 2) || (t > 4 && t < 5) ? tone(440)(t) : 0,
    );
    final e = SoundEdit.whole(a.frames);
    final q = quietPlaces(e, {'': a.peaks});
    expect(q, hasLength(3));
    expect(q.first.$1, 0);
    expect(q.last.$2, a.frames);
    var c = e;
    for (final (x, y) in q.reversed) {
      c = c.cut(x, y);
    }
    expect(c.length / soundRate, closeTo(2.5, 0.06));
    // All silent: still found.
    final none = make(2, (_) => 0);
    expect(quietPlaces(SoundEdit.whole(none.frames), {'': none.peaks}), [
      (0, none.frames),
    ]);
  });

  test('written down and read back', () {
    final e = SoundEdit(
      line: const [
        Piece('', 0, 9000, volume: 1.5, speed: 0.8, pitch: -3, back: true),
        Piece(Piece.gap, 0, 48000),
        Piece('x', 5, 90000, fadeIn: 100, fadeOut: 200),
      ],
      over: const [Over(Piece('y', 0, 5000), 77, 'Песня')],
      noise: 0.3,
      eq: eqReady.values.first,
      even: 0.2,
      echo: 0.1,
      hall: 0.4,
    );
    final b = SoundEdit.fromJson(jsonDecode(jsonEncode(e.toJson())) as Map);
    expect(jsonEncode(b.toJson()), jsonEncode(e.toJson()));
    expect(b.files, {'x', 'y'});
  });

  test('the engine: a file made aside, given up, and bit by bit', () async {
    final a = make(20, tone(440));
    final e = SoundEdit.whole(a.frames).copyWith(noise: 0.5, even: 0.5);
    final src = {'': a.source};
    final out = '${tmp.path}/out.wav';
    var last = 0.0;
    expect(
      await renderSound(e, src, out, wav: true, onProgress: (p) => last = p),
      isTrue,
    );
    expect(last, 1);
    expect(File(out).lengthSync(), 44 + a.frames * 4);
    expect(await renderSound(e, src, '$out.no', stop: Future.value()), isFalse);

    final m = await SoundMixer.start();
    m.cue(e, src, seconds(19.5));
    expect((await m.next(20000))!.length, 80000);
    expect((await m.next(20000))!.length, 16000);
    expect(await m.next(20000), isNull);
    m.close();
  });

  test('fast enough to play as it goes', () {
    final a = make(20, tone(440));
    final (e, _) = SoundEdit.whole(a.frames)
        .copyWith(noise: 0.5, even: 0.5, eq: eqReady.values.first, hall: 0.3)
        .change(0, a.frames, (p) => p.copyWith(pitch: 2, speed: 1.2));
    final w = Stopwatch()..start();
    play(e, {'': a});
    // ignore: avoid_print
    print('${(e.length / soundRate / w.elapsedMilliseconds * 1000).round()}×');
    expect(w.elapsedMilliseconds, lessThan(e.length / soundRate * 1000 / 3));
  });
}
