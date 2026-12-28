import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/editor/photo_edit.dart';
import 'package:notty/editor/photo_paint.dart';
import 'package:notty/editor/sound_edit.dart';
import 'package:notty/editor/video_edit.dart';
import 'package:notty/editor/video_paint.dart';
import 'package:notty/editor/video_store.dart';
import 'package:notty/services/platform_services.dart';

// Runs on a phone or an emulator: what the phone makes of an edit has to look
// like what the editor shows. `flutter test integration_test`.

const s = soundRate;

class _NoVault implements Vault {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Two seconds, red at the left and blue at the right, H.265 Main 10.
const _ten =
    'AAAAHGZ0eXBpc29tAAACAGlzb21pc28ybXA0MQAABcZtb292AAAAbG12aGQAAAAAAAAAAAAAAAAA'
    'AAPoAAAH0AABAAABAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAE8HRyYWsAAABcdGtoZAAAAAMAAAAAAAAA'
    'AAAAAAEAAAAAAAAH0AAAAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAA'
    'AAAAAEAAAAABQAAAALQAAAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAB9AAAAQAAAEAAAAABGht'
    'ZGlhAAAAIG1kaGQAAAAAAAAAAAAAAAAAADAAAABgAFXEAAAAAAAtaGRscgAAAAAAAAAAdmlkZQAA'
    'AAAAAAAAAAAAAFZpZGVvSGFuZGxlcgAAAAQTbWluZgAAABR2bWhkAAAAAQAAAAAAAAAAAAAAJGRp'
    'bmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAAD03N0YmwAAAELc3RzZAAAAAAAAAABAAAA'
    '+2h2YzEAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAABQAC0AEgAAABIAAAAAAAAAAEVTGF2YzYwLjMx'
    'LjEwMiBsaWJ4MjY1AAAAAAAAAAAAAAAY//8AAAB3aHZjQwECIAAAAJAAAAAAADzwAPz9+voAAA8D'
    'oAABABhAAQwB//8CIAAAAwCQAAADAAADADyVmAmhAAEAKkIBAQIgAAADAJAAAAMAAAMAPKAKCAuf'
    'bZZWaSTK8BaAgAAAAwCAAAAMBKIAAQAHRAHBcrRiQAAAAApmaWVsAQAAAAAQcGFzcAAAAAEAAAAB'
    'AAAAFGJ0cnQAAAAAAAAUPAAAFDwAAAAYc3R0cwAAAAAAAAABAAAAMAAAAgAAAAAYc3RzcwAAAAAA'
    'AAACAAAAAQAAABYAAAA8c2R0cAAAAAAgEBAYGBgQEBgYGBAQGBgYEBAYGBggEBgYEBAYGBgQEBgY'
    'GBAQGBgYEBAYGBgQEBgAAAFQY3R0cwAAAAAAAAAoAAAAAQAABAAAAAABAAAMAAAAAAEAAAYAAAAA'
    'AgAAAAAAAAABAAACAAAAAAEAAAwAAAAAAQAABgAAAAACAAAAAAAAAAEAAAIAAAAAAQAADAAAAAAB'
    'AAAGAAAAAAIAAAAAAAAAAQAAAgAAAAABAAAMAAAAAAEAAAYAAAAAAgAAAAAAAAABAAACAAAAAAEA'
    'AAoAAAAAAQAABAAAAAABAAAAAAAAAAEAAAIAAAAAAQAADAAAAAABAAAGAAAAAAIAAAAAAAAAAQAA'
    'AgAAAAABAAAMAAAAAAEAAAYAAAAAAgAAAAAAAAABAAACAAAAAAEAAAwAAAAAAQAABgAAAAACAAAA'
    'AAAAAAEAAAIAAAAAAQAADAAAAAABAAAGAAAAAAIAAAAAAAAAAQAAAgAAAAABAAAIAAAAAAEAAAQA'
    'AAAAAQAAAAAAAAAcc3RzYwAAAAAAAAABAAAAAQAAADAAAAABAAAA1HN0c3oAAAAAAAAAAAAAADAA'
    'AABKAAAAGQAAABcAAAAYAAAAGAAAABcAAAAbAAAAGQAAABkAAAAZAAAAGAAAABsAAAAZAAAAGQAA'
    'ABkAAAAYAAAAGwAAABkAAAAZAAAAGQAAABgAAABOAAAAGQAAABgAAAAYAAAAGQAAABcAAAAYAAAA'
    'GAAAABcAAAAbAAAAGQAAABkAAAAZAAAAGAAAABsAAAAZAAAAGQAAABkAAAAYAAAAGwAAABkAAAAZ'
    'AAAAGQAAABgAAAAbAAAAGQAAABgAAAAUc3RjbwAAAAAAAAABAAAF8gAAAGJ1ZHRhAAAAWm1ldGEA'
    'AAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAAAAAAAAAALWlsc3QAAAAlqXRvbwAAAB1k'
    'YXRhAAAAAQAAAABMYXZmNjAuMTYuMTAwAAAACGZyZWUAAAUXbWRhdAAAAEYoAa8JWaEm+fNAn/+w'
    '13+uvh7Lo0rRIqAST3n/8IKb2lUfuVhlYEdEBKnmUzFQ9w5TYUCTAAADABkgABO2v2kAAAMAACrg'
    'AAAAFQIB0ClL4QwgSNpw+pXm9Nktp5VYDwAAABMCAeBknXggUNlwiqWUN8k8AAMmAAAAFAAB4CT1'
    'X6JAxbLghU2WPnPMAAREAAAAFAAB4ETXX6JAwbLghU2WPnPMAAREAAAAEwAB4Ia3/UIGLZeFTZY+'
    'c8wABEQAAAAXAgHQUJLV/UQwIEjacPqV5vTZLaeVWA8AAAAVAgHhAidXX1CBQ2XAiqWUN8k8AAMm'
    'AAAAFQAB4Mb1VfSJAxbLgIVNlj5zzAAERAAAABUAAeDm1XX0iQMGy4CFTZY+c8wABEQAAAAUAAHh'
    'Ii3X9QgYtlyFTZY+c8wABEQAAAAXAgHQeLLV19RDAgSNp/qV5vTZLaeVWA8AAAAVAgHhoidS19Qg'
    'UNlwiqWUN8k8AAMmAAAAFQAB4Wb1VfSJAxbLgIVNlj5zzAAERAAAABUAAeGG1XX0iQMGy4CFTZY+'
    'c8wABEQAAAAUAAHhwi3X9QgYtlyFTZY+c8wABEQAAAAXAgHQoLLV19RDAgSNp/qV5vTZLaeVWA8A'
    'AAAVAgHiQidS19QgUtlwiqWUN8k8AAMmAAAAFQAB4gb1VfSJAwbLgIVNlj5zzAAERAAAABUAAeIm'
    '1XX0iQMWy4CFTZY+c8wABEQAAAAUAAHiYi3X9QgYtlyFTZY+c8wABEQAAABKKgGsYFkIycIWaEiA'
    '+e7ZH/+2en+7FS8bdv5/K6lCL//3wkp7XUH9phGdAqheQKhm2AaHhuKLfpMAAAMANoAAOVXpaAAA'
    'AwAAl4AAAAAVEgHiwiVS19QgUtlwiqWUN8k8AAMmAAAAFBAB4qb119IkDBsuhU2WPnPMAAREAAAA'
    'FBAB4uItV/UIGDZchU2WPnPMAAREAAAAFQIB0OlL4QwgSNpw+pXm9Nktp5VYDwAAABMCAeNknXgg'
    'UtlwiqWUN8k8AAMmAAAAFAAB4yT1X6JAxbLghU2WPnPMAAREAAAAFAAB40TXX6JAxbLghU2WPnPM'
    'AAREAAAAEwAB44a3/UIGLZeFTZY+c8wABEQAAAAXAgHREJLV/UQwIEjacPqV5vTZLaeVWA8AAAAV'
    'AgHkAidXX1CBS2XAiqWUN8k8AAMmAAAAFQAB48b1VfSJAxbLgIVNlj5zzAAERAAAABUAAePm1XX0'
    'iQMWy4CFTZY+c8wABEQAAAAUAAHkIi3X9QgYNlyFTZY+c8wABEQAAAAXAgHROLLV19RDAgSNp/qV'
    '5vTZLaeVWA8AAAAVAgHkoidS19QgUtlwiqWUN8k8AAMmAAAAFQAB5Gb1VfSJAxbLgIVNlj5zzAAE'
    'RAAAABUAAeSG1XX0iQMGy4CFTZY+c8wABEQAAAAUAAHkwi3X9QgYNlyFTZY+c8wABEQAAAAXAgHR'
    'YLLV19RDAgSNp/qV5vTZLaeVWA8AAAAVAgHlQidS19QgUtlwiqWUN8k8AAMmAAAAFQAB5Qb1VfSJ'
    'AxbLgIVNlj5zzAAERAAAABUAAeUm1XX0iQMGy4CFTZY+c8wABEQAAAAUAAHlYi3X9QgYNlyFTZY+'
    'c8wABEQAAAAXAgHReLdXX1EMCBI2nPqV5vTZLaeVWA8AAAAVAgHlwiVS/1CBQ2XAiqWUN8k8AAMm'
    'AAAAFAAB5ab1/0iQMWy4hU2WPnPMAARE';

/// A frame unlike any other: a colour, a light square at the top left, and a
/// dark one at the bottom right.
Future<File> _picture(
  File to,
  int color, {
  double w = 640,
  double h = 360,
}) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..color = ui.Color(color));
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, w / 4, h / 4),
    ui.Paint()..color = const ui.Color(0xFFE8E8E8),
  );
  c.drawRect(
    ui.Rect.fromLTWH(w * 0.7, h * 0.7, w * 0.3, h * 0.3),
    ui.Paint()..color = const ui.Color(0xFF202020),
  );
  final img = await rec.endRecording().toImage(w.round(), h.round());
  await VideoStore.writePng(img, to);
  return to;
}

/// The mean colours of 8 × 6 parts of a picture.
Future<List<double>> _parts(ui.Image img) async {
  final b = (await img.toByteData())!.buffer.asUint8List();
  final out = <double>[];
  for (var y = 0; y < 6; y++) {
    for (var x = 0; x < 8; x++) {
      final sum = [0.0, 0.0, 0.0];
      var n = 0;
      final x0 = img.width * x ~/ 8, x1 = img.width * (x + 1) ~/ 8;
      final y0 = img.height * y ~/ 6, y1 = img.height * (y + 1) ~/ 6;
      for (var j = y0; j < y1; j += 2) {
        for (var i = x0; i < x1; i += 2) {
          final p = (j * img.width + i) * 4;
          for (var k = 0; k < 3; k++) {
            sum[k] += b[p + k];
          }
          n++;
        }
      }
      out.addAll([for (final v in sum) v / n]);
    }
  }
  return out;
}

double _off(List<double> a, List<double> b) {
  var sum = 0.0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final services = RealPlatformServices();
  late VideoStore store;
  late VideoPaint paint;

  Future<ui.Image> frame(File f, double at) async {
    final jpg = await store.fresh('.jpg');
    expect(
      await services.videoFrame(
        f.path,
        Duration(milliseconds: (at * 1000).round()),
        jpg,
      ),
      isTrue,
      reason: 'frame at $at',
    );
    return PhotoRenderer.decode(await jpg.readAsBytes());
  }

  VideoMaker maker(VideoEdit e, {bool hevc = false}) => VideoMaker(
    store,
    paint,
    e,
    MakeOptions(side: 360, quality: 0.3, hevc: hevc),
    (_, _) {},
  );

  /// Makes [e] and looks at it at [times].
  Future<File> check(
    String name,
    VideoEdit e,
    List<double> times, {
    double most = 9,
    bool hevc = false,
  }) async {
    final m = maker(e, hevc: hevc);
    final out = await store.fresh('.mp4');
    expect(await m.make(out), isTrue, reason: name);
    await services.saveToDevice(out, 'notty_$name.mp4', image: false);
    final i = (await services.videoInfo(out.path))!;
    // ignore: avoid_print
    print(
      '$name: ${i.width}x${i.height} ${i.us / 1e6} s ${i.fps} fps '
      '${i.bits} bits sound ${i.sound}',
    );
    expect((i.width, i.height), (m.size.width, m.size.height), reason: name);
    expect(i.us / 1e6, closeTo(e.length / s, 0.12), reason: name);
    final bad = <String>[];
    for (final t in times) {
      final want = await _parts((await m.still((t * s).round()))!);
      final got = await _parts(await frame(out, t));
      final off = _off(want, got);
      String corner(List<double> v) => [
        for (final p in [0, 7, 27, 40, 47])
          '${v[p * 3].round()},${v[p * 3 + 1].round()},${v[p * 3 + 2].round()}',
      ].join(' | ');
      // ignore: avoid_print
      print('$name at $t: off by ${off.toStringAsFixed(1)}');
      if (off > most) {
        bad.add('$t: ${corner(want)}  GOT  ${corner(got)}');
      }
    }
    expect(bad, isEmpty, reason: name);
    return out;
  }

  /// Three seconds, a colour each, with a tone under them.
  Future<File> source(String name, List<int> colors) async {
    final d = await store.dir();
    final clips = [
      for (final (n, c) in colors.indexed)
        {
          'path': (await _picture(File('${d.path}/$name$n.png'), c)).path,
          'photo': true,
          'from': 0,
          'to': 1000000,
          'fps': 30.0,
          'speeds': [
            [1000000, 1.0],
          ],
          'turns': 0,
          'flip': false,
          'crop': [0.0, 0.0, 1.0, 1.0],
          'look': null,
          'fill': false,
        },
    ];
    const n = s * 3;
    final wav = ByteData(44 + n * 4);
    void text(int at, String t) {
      for (var i = 0; i < t.length; i++) {
        wav.setUint8(at + i, t.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    wav.setUint32(4, 36 + n * 4, Endian.little);
    text(8, 'WAVEfmt ');
    wav
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 2, Endian.little)
      ..setUint32(24, s, Endian.little)
      ..setUint32(28, s * 4, Endian.little)
      ..setUint16(32, 4, Endian.little)
      ..setUint16(34, 16, Endian.little);
    text(36, 'data');
    wav.setUint32(40, n * 4, Endian.little);
    for (var i = 0; i < n; i++) {
      final v = (9000 * math.sin(2 * math.pi * 440 * i / s)).round();
      wav.setInt16(44 + i * 4, v, Endian.little);
      wav.setInt16(46 + i * 4, v, Endian.little);
    }
    final w = File('${d.path}/$name.wav');
    await w.writeAsBytes(wav.buffer.asUint8List());
    final src = await store.fresh('.mp4');
    expect(
      await services.videoMake({
        'w': 640,
        'h': 360,
        'fps': 30,
        'bits': 3000000,
        'hevc': false,
        'sound': w.path,
        'clips': clips,
        'covers': <Object>[],
      }, src),
      'ok',
    );
    await services.saveToDevice(src, 'notty_$name.mp4', image: false);
    return src;
  }

  setUpAll(() async {
    store = VideoStore(_NoVault(), services);
    paint = await VideoPaint.open();
    final d = await store.dir();
    // The emulator's own decoder (c2.goldfish) is told BT.709 and answers
    // BT.601, so each reading shifts strong colours, by up to 12 here: order,
    // place and speed are looked at in grey, which it leaves alone.
    final grey = await source('grey', [0xFF383838, 0xFF787878, 0xFFB4B4B4]);
    expect(await store.loadFile('', grey), isTrue);
    final color = await source('color', [0xFFC03030, 0xFF30A040, 0xFF3040C0]);
    expect(await store.loadFile('color', color), isTrue);
    expect(
      await store.loadFile(
        'photo',
        await _picture(File('${d.path}/q.png'), 0xFFD0A020, w: 300, h: 300),
        photo: true,
      ),
      isTrue,
    );
  });

  tearDownAll(() => store.close());

  test('a video of photos: size, length, sound, colours', () async {
    final i = store.infos['']!;
    expect((i.width, i.height, i.sound), (640, 360, true));
    expect(i.us / 1e6, closeTo(3, 0.1));
    expect(store.heard(''), isTrue);
    final f = store.files['color']!;
    for (final (t, k) in [(0.5, 0), (1.5, 1), (2.5, 2)]) {
      final c = (await _parts(await frame(f, t))).sublist(27 * 3, 27 * 3 + 3);
      expect(c.indexOf(c.reduce(math.max)), k, reason: '$t: $c');
    }
    final d = await Directory('${(await store.dir()).path}/strip').create();
    await services.videoStrip(f.path, [300, 1300], height: 96, dir: d);
    expect(d.listSync().map((x) => x.path.split('/').last).toSet(), {
      '300.jpg',
      '1300.jpg',
    });
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('cut, fast, slow', () async {
    await check(
      'fast',
      const VideoEdit(line: [Clip('', 0, 3 * s, speed: 2)]),
      const [0.25, 0.75, 1.25],
    );
    await check(
      'speed',
      const VideoEdit(
        line: [
          Clip('', s ~/ 2, 3 * s, speed: 2),
          Clip('', 0, 2 * s, speed: 0.5),
          Clip('', 0, 3 * s, speed: 0.5, speedTo: 2),
        ],
      ),
      const [0.1, 0.5, 1.1, 2, 4.5, 6, 7],
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('backwards', () async {
    await check(
      'back',
      const VideoEdit(line: [Clip('', 0, 3 * s, back: true)]),
      const [0.5, 1.5, 2.5],
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('turned, mirrored, cropped, filled, coloured', () async {
    const c = Clip('', 0, s);
    const part = ui.Rect.fromLTRB(0.1, 0, 0.7, 0.8);
    final look = const Look()
        .withTone(Tone.bright, 0.3)
        .withTone(Tone.saturation, -0.5)
        .withTone(Tone.warm, 0.4);
    await check(
      'frame',
      VideoEdit(
        line: [
          c,
          c.copyWith(turns: 1),
          c.copyWith(turns: 3, flip: true),
          c.copyWith(crop: part),
          c.copyWith(crop: part, turns: 1, fill: true),
          c.copyWith(look: look),
          Clip('photo', 0, s, photo: true, look: look),
        ],
      ),
      const [0.5, 1.5, 2.5, 3.5, 4.5, 5.5, 6.5],
    );
    await check(
      'tall',
      VideoEdit(line: [c.copyWith(turns: 1)], shape: FrameShape.tall),
      const [0.5],
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('colours', () async {
    final look = const Look()
        .withTone(Tone.bright, 0.3)
        .withTone(Tone.saturation, -0.5)
        .withTone(Tone.warm, 0.4);
    await check(
      'colours',
      VideoEdit(
        line: [
          const Clip('color', 0, 3 * s),
          Clip('color', 0, 3 * s, look: look),
        ],
      ),
      const [0.5, 1.5, 2.5, 3.5, 4.5, 5.5],
      most: 14,
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('captions, changes between clips, dark ends', () async {
    const c = Clip('', 0, s);
    const l = Layer(
      LayerKind.text,
      text: 'Банкай',
      at: ui.Offset(0.5, 0.3),
      size: 0.12,
    );
    await check(
      'covers',
      VideoEdit(
        line: [
          c,
          const Clip('', s, 2 * s, transit: Transit.black),
          const Clip('', 2 * s, 3 * s, transit: Transit.white),
          c.copyWith(transit: Transit.melt),
          const Clip('', s, 2 * s, transit: Transit.slide),
          c.copyWith(look: const Look().withTone(Tone.vignette, 0.6)),
        ],
        captions: const [
          Caption(l, s ~/ 4, 5 * s ~/ 2),
          Caption(l, 4 * s, 6 * s, soft: false),
        ],
        fadeIn: true,
        fadeOut: true,
      ),
      const [0.1, 0.5, 0.9, 1.0, 1.2, 2.1, 2.6, 3.2, 3.5, 4.2, 4.4, 5.4, 5.8],
      most: 12,
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('H.265 where the phone can, giving up, no sound', () async {
    await check(
      'hevc',
      const VideoEdit(line: [Clip('', 0, 3 * s, volume: 0)]),
      const [0.5, 2.5],
      hevc: true,
    );
    final m = maker(const VideoEdit(line: [Clip('', 0, 3 * s, speed: 0.25)]));
    final out = await store.fresh('.mp4');
    final work = m.make(out);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    m.stop();
    expect(await work, isFalse);
  }, timeout: const Timeout(Duration(minutes: 3)));

  Future<bool?> played(File src, int ms, File out) =>
      const MethodChannel('notty/window').invokeMethod<bool>('videoFrame', {
        'path': src.path,
        'ms': ms,
        'out': out.path,
        'player': true,
      });

  test('a frame by the player is the frame of the phone', () async {
    final f = store.files['']!;
    for (final t in const [0.5, 2.5]) {
      final jpg = await store.fresh('.jpg');
      expect(await played(f, (t * 1000).round(), jpg), isTrue, reason: '$t');
      final off = _off(
        await _parts(await frame(f, t)),
        await _parts(await PhotoRenderer.decode(await jpg.readAsBytes())),
      );
      // ignore: avoid_print
      print('by the player at $t: off by ${off.toStringAsFixed(1)}');
      expect(off, lessThan(10), reason: 'at $t');
    }
  });

  test('a frame of H.265 of ten bits', () async {
    final d = await store.dir();
    final src = await File('${d.path}/ten.mp4')
        .writeAsBytes(base64Decode(_ten));
    final out = File('${d.path}/ten.jpg');
    final ok = await services.videoFrame(
      src.path,
      const Duration(seconds: 1),
      out,
    );
    // The emulator has only Android's own decoder, which knows no ten bits:
    // there it must say no in good time; a phone gives the picture.
    if (!ok) {
      // ignore: avoid_print
      print('ten bits: NOT CHECKED, no decoder of ten bits here');
      return;
    }
    final p = await _parts(await PhotoRenderer.decode(await out.readAsBytes()));
    // ignore: avoid_print
    print('ten bits: ${p.take(3)} … ${p.skip(21).take(3)}');
    // Red at the left, blue at the right.
    expect(p[0], greaterThan(150));
    expect(p[2], lessThan(90));
    expect(p[21], lessThan(90));
    expect(p[23], greaterThan(150));
  });

  test('a smaller copy: size, length, sound, picture', () async {
    final f = store.files['']!;
    final out = await store.fresh('.mp4');
    expect(
      await services.videoSmall(f.path, out, side: 180, bits: 400000),
      'ok',
    );
    final i = (await services.videoInfo(out.path))!;
    expect((i.width, i.height, i.sound), (320, 180, true));
    expect(i.us / 1e6, closeTo(3, 0.15));
    for (final t in const [0.5, 1.5, 2.5]) {
      final off = _off(
        await _parts(await frame(f, t)),
        await _parts(await frame(out, t)),
      );
      expect(off, lessThan(10), reason: 'at $t');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('in parts by time, and one again', () async {
    final f = store.files['']!;
    final whole = (await services.videoInfo(f.path))!;
    // A limit nothing fits: each part is as short as it can be cut.
    final plan = (await services.videoPartsPlan(f.path, 1000))!;
    expect(plan.length, greaterThan(1));
    expect(plan.first.from, 0);
    final made = <File>[];
    for (final (i, x) in plan.indexed) {
      if (i > 0) expect(x.from, plan[i - 1].to);
      final out = await store.fresh('.mp4');
      expect(
        await services.videoPart(
          f.path,
          out,
          x.from,
          x.to,
          last: i == plan.length - 1,
        ),
        'ok',
      );
      final info = (await services.videoInfo(out.path))!;
      expect((info.width, info.height, info.sound), (640, 360, true));
      expect(info.us, closeTo(x.to - x.from, 200000), reason: 'part $i');
      made.add(out);
    }
    final one = await store.fresh('.mp4');
    expect(await services.videoJoin([for (final m in made) m.path], one), 'ok');
    expect((await services.videoInfo(one.path))!.us, closeTo(whole.us, 200000));
    for (final t in const [0.5, 1.5, 2.5]) {
      final off = _off(
        await _parts(await frame(f, t)),
        await _parts(await frame(one, t)),
      );
      expect(off, lessThan(10), reason: 'at $t');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  // The last one: a screen of Android may stay over the app after it.
  test('an app in parts: Android is asked, or asks to be allowed', () async {
    // The app itself stands for one: nothing can be put on without a tap.
    final own = File((await services.installedApk())!);
    expect(await services.abis(), isNotEmpty);
    final r = await services
        .installParts([own])
        .timeout(const Duration(seconds: 40), onTimeout: () => 'asked');
    // ignore: avoid_print
    print('app in parts: $r');
    // 'asked': the window of Android waits for a tap that nobody makes here.
    expect(r, anyOf('allow', 'asked'));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
