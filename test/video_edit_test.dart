import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/editor/gif.dart';
import 'package:notty/editor/photo_edit.dart';
import 'package:notty/editor/photo_paint.dart';
import 'package:notty/editor/sound_edit.dart';
import 'package:notty/editor/video_edit.dart';
import 'package:notty/editor/video_paint.dart';

const s = soundRate;
const layer = Layer(LayerKind.text, text: 'Банкай');

VideoEdit three() => const VideoEdit(
  line: [
    Clip('', 0, 4 * s),
    Clip('b', s, 5 * s),
    Clip('c', 0, 2 * s, photo: true),
  ],
);

Future<ui.Image> picture(Uint8List b, int w, int h) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(b);
  final d = await ui.ImageDescriptor.raw(
    buf,
    width: w,
    height: h,
    pixelFormat: ui.PixelFormat.rgba8888,
  ).instantiateCodec();
  return (await d.getNextFrame()).image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cutting, keeping, joining and moving keep what lies over in place', () {
    final e = three().copyWith(
      captions: const [
        Caption(layer, 1 * s, 2 * s),
        Caption(layer, 5 * s, 6 * s),
      ],
      music: const [Over(Piece('m', 0, s), 7 * s, 'Тема')],
    );
    expect(e.length, 10 * s);
    expect(e.starts, [0, 4 * s, 8 * s, 10 * s]);
    final c = e.cut(3 * s, 5 * s);
    expect(c.length, 8 * s);
    expect(c.line, hasLength(3));
    expect((c.line[1].from, c.line[1].to), (2 * s, 5 * s));
    expect((c.captions[1].from, c.captions[1].to), (3 * s, 4 * s));
    expect(c.music.single.at, 5 * s);
    // The second caption lies wholly in what goes.
    expect(e.cut(4 * s, 8 * s).captions, hasLength(1));

    final k = e.keep(5 * s, 9 * s);
    expect(k.length, 4 * s);
    expect(k.captions.single.from, 0);
    expect(k.line.last.to, s);

    final i = e.insert(1, const [Clip('n', 0, 3 * s)]);
    expect(i.starts, [0, 4 * s, 7 * s, 11 * s, 13 * s]);
    expect((i.captions[0].from, i.captions[1].from), (s, 8 * s));

    final m = e.move(1, 0);
    expect(m.line.first.src, 'b');
    expect([for (final x in m.captions) x.from], [5 * s, 1 * s]);

    final f = e.change(0, e.line[0].copyWith(speed: 2));
    expect(f.length, 8 * s);
    expect((f.captions[0].from, f.captions[0].to), (s ~/ 2, s));
    expect(f.captions[1].from, 3 * s);

    final back = VideoEdit.fromJson(jsonDecode(jsonEncode(e.toJson())) as Map);
    expect(jsonEncode(back.toJson()), jsonEncode(e.toJson()));
    expect(e.isPlain(4 * s), isFalse);
    expect(const VideoEdit(line: [Clip('', 0, 4 * s)]).isPlain(4 * s), isTrue);
  });

  test('a split clip is the same as whole, at any speed and backwards', () {
    for (final c in const [
      Clip('', s, 5 * s),
      Clip('', s, 5 * s, speed: 0.5),
      Clip('', s, 5 * s, back: true),
      Clip('', s, 5 * s, speed: 0.5, speedTo: 2),
      Clip('', s, 5 * s, speed: 2, speedTo: 0.5, back: true),
    ]) {
      final t = c.length * 2 ~/ 5;
      final (a, b) = c.split(t);
      // A ramp is made of steps, so it comes out near, not equal.
      final near = c.speedTo == null ? 4 : s * 0.12;
      expect(a.length, closeTo(t, near), reason: '${c.toJson()}');
      expect(a.length + b.length, closeTo(c.length, near));
      expect(a.goesInto(b), isTrue);
      expect(a.to - a.from + b.to - b.from, 4 * s);
      // The very same frame at the seam.
      expect(b.seen(0).at, c.back ? a.from : a.to);
    }
  });

  test('ends are dragged; what is over the clip stays by its picture', () {
    final e = three().copyWith(captions: const [Caption(layer, 5 * s, 6 * s)]);
    expect(e.trim(1, from: 2 * s).captions.single.from, 4 * s);
    expect(e.trim(1, to: 3 * s).captions.single.from, 5 * s);
    expect(e.trim(0, to: 3 * s).captions.single.from, 4 * s);
  });

  test('sound goes along: silence under photos, faster, backwards, faded', () {
    final e = VideoEdit(
      line: const [
        Clip('', 0, 4 * s, speed: 2),
        Clip('q', 0, 2 * s, photo: true),
        Clip('mute', 0, 3 * s),
        Clip('', 4 * s, 6 * s, back: true, transit: Transit.black),
        Clip('', 0, 6 * s, speed: 1, speedTo: 2),
      ],
      music: const [Over(Piece('m', 0, s), 0, 'Тема')],
    );
    final a = e.sound((k) => k != 'mute');
    expect(a.length, closeTo(e.length, 10));
    expect(a.line[1].src, Piece.gap);
    expect(a.line[2].src, Piece.gap);
    expect(a.line[3].back, isTrue);
    expect(a.line[3].fadeIn, transitTime ~/ 2);
    expect(a.line, hasLength(4 + 8));
    expect(a.over.single.name, 'Тема');
    // Cut and left as it is: not a trace in the sound.
    final whole = const VideoEdit(line: [Clip('', 0, 4 * s)]).splitAt(s);
    final p = whole.sound((_) => true).line;
    expect((p[0].fadeOut, p[1].fadeIn), (0, 0));
  });

  test('what lies over the frames, and when', () {
    final e = VideoEdit(
      line: [
        const Clip('', 0, 4 * s),
        const Clip('', 4 * s, 8 * s, transit: Transit.white),
        Clip(
          '',
          0,
          2 * s,
          transit: Transit.slide,
          look: const Look().withTone(Tone.vignette, 0.5),
        ),
      ],
      captions: const [Caption(layer, s, 2 * s)],
      fadeOut: true,
    );
    final c = coversOf(e);
    expect(c, hasLength(5));
    expect(c.first.vignette, 0.5);
    final flash = c[1];
    expect(flash.seen(4 * s), 1);
    expect(flash.seen(4 * s - transitTime ~/ 2), 0);
    expect((c[2].still, c[2].slid(8 * s)), (1, 0));
    expect(c[3].seen(s), 0);
    expect(c[3].seen(s + s ~/ 2), 1);
    expect(c.last.seen(e.length - 1), closeTo(1, 0.001));
  });

  test('the frame is as big as asked, even, turned with its clip', () {
    ui.Size of(Clip c) => const ui.Size(1920, 1080);
    const one = Clip('', 0, s);
    const e = VideoEdit(line: [one]);
    expect(e.outSize(of, 720), const ui.Size(1280, 720));
    expect(
      VideoEdit(line: [one.copyWith(turns: 1)]).outSize(of, 1080),
      const ui.Size(1080, 1920),
    );
    expect(
      e.copyWith(shape: FrameShape.square).outSize(of, 480),
      const ui.Size(480, 480),
    );
  });

  test('colours of a video come out as those of a photo', () async {
    const w = 64, h = 64;
    final b = Uint8List(w * h * 4);
    final rnd = math.Random(1);
    for (var i = 0; i < w * h; i++) {
      final v = [i % w * 255 ~/ 63, i ~/ w * 255 ~/ 63, rnd.nextInt(256)];
      b.setAll(i * 4, [...v, 255]);
    }
    final img = await picture(b, w, h);
    final paint = await VideoPaint.open();
    final look = Look(
      filter: filters.keys.elementAt(1),
      strength: 1,
    ).withTone(Tone.values.first, 0.4);
    final table = await paint.tableOf(look);
    final r = await PhotoRenderer.open(img, flat: true);
    final want =
        (await r.shaded(VideoPaint.plain(look), w: w, h: h).toByteData())!
            .buffer
            .asUint8List();
    // Looked up by hand, between the steps of the table, as the phone does.
    double at(int i, int k) {
      const n = ColorTable.side;
      final f = [for (var c = 0; c < 3; c++) b[i * 4 + c] / 255 * (n - 1)];
      var sum = 0.0;
      for (var m = 0; m < 8; m++) {
        var weight = 1.0, p = 0;
        for (var c = 0; c < 3; c++) {
          final lo = f[c].floor(), up = m >> c & 1;
          weight *= up == 1 ? f[c] - lo : 1 - (f[c] - lo);
          p = p * n + math.min(lo + up, n - 1);
        }
        sum += weight * table.bytes[p * 4 + k];
      }
      return sum;
    }

    var off = 0.0, worst = 0.0;
    for (var i = 0; i < w * h; i++) {
      for (var k = 0; k < 3; k++) {
        final d = (at(i, k) - want[i * 4 + k]).abs();
        off += d;
        worst = math.max(worst, d);
      }
    }
    expect(off / (w * h * 3), lessThan(1.5));
    expect(worst, lessThan(24));
    paint.dispose();
  });

  test('a GIF opens again with its pictures and times', () async {
    const w = 90, h = 50;
    Uint8List frame(int n) {
      final b = Uint8List(w * h * 4);
      final rnd = math.Random(3);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final on = x >= n * 20 && x < n * 20 + 20;
          // Noise too: the table of codes fills up and starts anew.
          b.setAll((y * w + x) * 4, [
            on ? 250 : x * 2,
            y * 4,
            rnd.nextInt(200),
            255,
          ]);
        }
      }
      return b;
    }

    final g = GifWriter(w, h);
    for (var i = 0; i < 4; i++) {
      g.add(frame(i), i == 3 ? 20 : 8);
    }
    final bytes = g.finish();
    final keep = Platform.environment['NOTTY_SHOTS'];
    if (keep != null) File('$keep/test.gif').writeAsBytesSync(bytes);
    final c = await ui.instantiateImageCodec(bytes);
    expect(c.frameCount, 4);
    for (var i = 0; i < 4; i++) {
      final f = await c.getNextFrame();
      expect(f.duration.inMilliseconds, i == 3 ? 200 : 80);
      final got = (await f.image.toByteData())!.buffer.asUint8List();
      final want = frame(i);
      var off = 0;
      for (var p = 0; p < got.length; p++) {
        off += (got[p] - want[p]).abs();
      }
      expect(off / got.length, lessThan(12), reason: 'frame $i');
    }
  });
}
