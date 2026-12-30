import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/whole_comic.dart';
import 'package:notty/services/whole_comic_maker.dart';
import 'package:notty/ui/manga/chapters_screen.dart' show wholeSaid;

import 'fakes.dart';
import 'helpers.dart';

/// Looks far from each other.
int _look(int page) {
  var x = page * 0x9E3779B9 + 77;
  var h = 0;
  for (var i = 0; i < 64; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    h = (h << 1) | (x >> 16 & 1);
  }
  return h;
}

/// Files that hold pages [parts] of a comic; its pages in order again.
Future<(List<int>, WholeOrder)> _put(
  List<List<int>> parts, {
  Set<(int, int)> changed = const {},
}) async {
  final o = await wholeOrder(
    [
      for (final l in parts) [for (final p in l) _look(p)],
    ],
    (a, b) async => parts[a.$1][a.$2] != parts[b.$1][b.$2]
        ? PageLike.other
        : changed.contains(a) || changed.contains(b)
        ? PageLike.changed
        : PageLike.same,
  );
  return ([for (final l in o.places) parts[l.first.$1][l.first.$2]], o);
}

List<int> _run(int from, int to) => [for (var i = from; i <= to; i++) i];

Future<Uint8List> _draw(int seed, {double scale = 1, bool spot = false}) async {
  final r = ui.PictureRecorder();
  final c = Canvas(r)
    ..scale(scale)
    ..drawColor(Colors.white, BlendMode.src);
  var x = seed * 7919 + 13;
  int next(int m) => (x = (x * 1103515245 + 12345) & 0x7fffffff) ~/ 7 % m;
  for (var i = 0; i < 40; i++) {
    c.drawOval(
      Rect.fromLTWH(
        next(360).toDouble(),
        next(540).toDouble(),
        20.0 + next(120),
        20.0 + next(120),
      ),
      Paint()..color = Color(0xFF000000 | next(0xFFFFFF)),
    );
  }
  if (spot) {
    c.drawRect(
      const Rect.fromLTWH(180, 280, 40, 30),
      Paint()..color = Colors.pink,
    );
  }
  final i = await r.endRecording().toImage(
    (400 * scale).round(),
    (600 * scale).round(),
  );
  return (await i.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
}

void main() {
  test('3–40, 1–38 and 5–50 make 1–50', () async {
    final (l, o) = await _put([_run(3, 40), _run(1, 38), _run(5, 50)]);
    expect(l, _run(1, 50));
    expect((o.doubtful, o.apart.length, o.files.length), (0, 0, 3));
  });

  test('parts inside the whole one add nothing', () async {
    final (l, _) = await _put([_run(4, 26), _run(1, 30), _run(10, 28)]);
    expect(l, _run(1, 30));
  });

  test('two that meet only through a third; one that meets none', () async {
    final (l, o) = await _put([
      _run(1, 20),
      _run(29, 45),
      _run(17, 32),
      _run(80, 90),
    ]);
    expect(l, _run(1, 45));
    expect(o.apart, [3]);
  });

  test(
    'holes in the middle are filled; where nothing tells, it is said',
    () async {
      final (l, o) = await _put([
        [..._run(1, 5), ..._run(9, 20)],
        _run(3, 12),
      ]);
      expect(l, _run(1, 20));
      expect(o.doubtful, 0);
      final (_, d) = await _put([
        [1, 2, 3, 50, 51, 8, 9, 10],
        [1, 2, 3, 60, 8, 9, 10],
      ]);
      expect(d.doubtful, 1);
    },
  );

  test(
    'a changed page stays beside; another edition is not mixed in',
    () async {
      final (l, o) = await _put([_run(1, 10), _run(6, 12)], changed: {(1, 2)});
      expect(l, [1, 2, 3, 4, 5, 6, 7, 8, 8, 9, 10, 11, 12]);
      expect(o.changed, 1);
      final (m, e) = await _put(
        [_run(1, 10), _run(6, 12)],
        changed: {for (var i = 0; i < 7; i++) (1, i)},
      );
      expect(m, _run(1, 10));
      expect(e.editions, [1]);
    },
  );

  testWidgets('real pages: a new chapter, the finer ones, the old ones stay', (
    t,
  ) async {
    await t.runAsync(() async {
      final (_, v) = await newVault();
      final s = FakeServices(await tempDir());
      final n = await v.createNode(NodeType.note, null, title: 'Кит');
      Future<String> chapter(String name, Map<int, (double, bool)> l) async {
        final a = Archive();
        var k = 0;
        for (final e in l.entries) {
          a.addFile(
            ArchiveFile.bytes(
              '${++k}.png',
              await _draw(e.key, scale: e.value.$1, spot: e.value.$2),
            ),
          );
        }
        final f = File('${(await tempDir()).path}/$name.cbz');
        await f.writeAsBytes(ZipEncoder().encode(a));
        final c = Chapter(id: newId(), name: name);
        await putChapter(v, n, c, await v.importFile(f));
        return c.id;
      }

      final one = await chapter('A', {
        for (var i = 3; i < 9; i++) i: (1, false),
      });
      final two = await chapter('B', {
        for (var i = 1; i < 6; i++) i: (1.5, i == 5),
      });
      final r = await makeWhole(v, s, n, [one, two]);
      final c = r!.chapter!;
      // 1–8 and the changed 5 beside its like.
      expect((c.pages, r.order.changed), (9, 1));
      expect(chaptersOf(n), hasLength(3));
      final z = await PageZip.open(sealed(v, c.att));
      final wide = <int>[];
      for (final e in z.pages()) {
        final f = await ui.instantiateImageCodec(await z.read(e));
        wide.add((await f.getNextFrame()).image.width);
      }
      expect(wide.take(4), everyElement(600));
      expect(wide.last, 400);
      expect(wholeSaid(r), contains('«Собрано целиком»: 9 стр.'));
      final again = await makeWhole(v, s, n, [c.id, one]);
      expect(again!.chapter, isNull);
      expect(wholeSaid(again), startsWith('Всё уже есть в «Собрано целиком»'));
      SealedSource.forget();
    });
  });
}
