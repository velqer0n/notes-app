// Cuts figures out of real pictures with the real network, to be looked at:
//   CASES=dir flutter test tool/figure_check_test.dart
// dir/NAME.png with dir/NAME.txt: a line of «x,y» (0…1) around the figure,
// then a line for every tap. Results: dir/NAME.outN.png. Needs python3 with
// onnxruntime (tool/figure_net.py).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/editor/figure_cut.dart';
import 'package:notty/editor/smart_cut.dart';

class PipeNet implements FigureNet {
  final Process p;
  final _in = BytesBuilder();
  Completer<void>? _more;
  PipeNet(this.p) {
    p.stdout.listen((b) {
      _in.add(b);
      _more?.complete();
      _more = null;
    });
    p.stderr.transform(utf8.decoder).listen(stderr.write);
  }

  Future<Uint8List> _read(int n) async {
    while (_in.length < n) {
      await (_more = Completer<void>()).future;
    }
    return Uint8List.fromList(_in.takeBytes());
  }

  @override
  Future<Object> look(Float32List pixels) async {
    p.stdin.add(utf8.encode('L'));
    p.stdin.add(pixels.buffer.asUint8List());
    await p.stdin.flush();
    await _read(1);
    return 0;
  }

  @override
  Future<(Float32List, List<double>)> ask(
    Object seen,
    Float32List points,
    List<int> labels,
  ) async {
    p.stdin.add(utf8.encode('A'));
    p.stdin.add(Int32List.fromList([labels.length]).buffer.asUint8List());
    p.stdin.add(points.buffer.asUint8List());
    p.stdin.add(Int32List.fromList(labels).buffer.asUint8List());
    await p.stdin.flush();
    const n = 3 * 256 * 256;
    final f = (await _read((n + 3) * 4)).buffer.asFloat32List();
    return (Float32List.sublistView(f, 0, n), f.sublist(n).toList());
  }

  @override
  Future<void> forget(Object seen) async {}
  @override
  Future<void> close() => p.stdin.close();
}

void main() {
  final dir = Platform.environment['CASES'];
  test('look at the cuts', skip: dir == null, () async {
    for (final f in Directory(dir!).listSync().whereType<File>()) {
      if (!f.path.endsWith('.txt')) continue;
      final name = f.path.substring(0, f.path.length - 4);
      final codec = await ui.instantiateImageCodec(
        File('$name.png').readAsBytesSync(),
      );
      final img = (await codec.getNextFrame()).image;
      final px = (await img.toByteData())!.buffer.asUint8List();
      final w = img.width, h = img.height;
      final net = PipeNet(
        await Process.start('python3', ['tool/figure_net.py']),
      );
      final c = FigureCutter(net, px, w, h);
      var m = CutMask(w, h);
      var n = 0;
      for (final l in f.readAsLinesSync().where((l) => l.trim().isNotEmpty)) {
        final pts = [
          for (final p in l.trim().split(' '))
            (double.parse(p.split(',')[0]), double.parse(p.split(',')[1])),
        ];
        final t = Stopwatch()..start();
        if (pts.length > 1) {
          m = await c.outline(pts);
        } else {
          m = await c.tap(pts[0].$1, pts[0].$2, m) ?? m;
        }
        stdout.writeln('$name $n ${pts.length} ${t.elapsedMilliseconds} ms');
        final out = Uint8List(w * h * 4);
        for (var i = 0; i < w * h; i++) {
          final a = m.a[i];
          for (var q = 0; q < 3; q++) {
            out[i * 4 + q] =
                (px[i * 4 + q] * a + const [150, 40, 150][q] * (255 - a)) ~/
                255;
          }
          out[i * 4 + 3] = 255;
        }
        final done = Completer<ui.Image>();
        ui.decodeImageFromPixels(
          out,
          w,
          h,
          ui.PixelFormat.rgba8888,
          done.complete,
        );
        final png = await (await done.future).toByteData(
          format: ui.ImageByteFormat.png,
        );
        File('$name.out${n++}.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
      await c.close();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
