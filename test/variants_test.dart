import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_fix.dart';
import 'package:notty/data/picture_diff.dart';
import 'package:notty/data/variants.dart';
import 'package:notty/ui/frames/changes_screen.dart';
import 'package:notty/ui/frames/frame_viewer.dart';
import 'package:notty/ui/widgets/note_media.dart';
import 'package:notty/ui/widgets/similar_media.dart';

import 'fakes.dart';
import 'helpers.dart' show newVault;

/// A made-up drawing by [seed]; [eye] — the detail that changes, [pose] —
/// how many of its shapes stand elsewhere, [hue] — its colours, [page] — of
/// a comic drawn with a few paints, [bars] — as a phone's screenshot has it.
Future<Uint8List> drawing(
  int seed, {
  Color? eye,
  int pose = 0,
  double hue = 200,
  bool bars = false,
  bool page = false,
  double scale = 1,
}) async {
  final r = Random(seed), other = Random(seed + 1000);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(scale);
  if (bars) {
    c
      ..drawColor(Colors.black, BlendMode.src)
      ..translate(0, 700);
  }
  c
    ..clipRect(const Rect.fromLTWH(0, 0, 900, 600))
    ..drawColor(HSVColor.fromAHSV(1, hue, 0.3, 0.8).toColor(), BlendMode.src);
  for (var i = 0; i < 40; i++) {
    final x = r.nextDouble() * 900, y = r.nextDouble() * 600;
    final w = 40 + r.nextDouble() * 160, h = 30 + r.nextDouble() * 120;
    final col = HSVColor.fromAHSV(
      1,
      page ? hue + i % 4 * 12 : (hue + r.nextDouble() * 60) % 360,
      page ? 0.6 : 0.3 + r.nextDouble() * 0.6,
      page ? 0.4 + i % 4 * 0.15 : 0.3 + r.nextDouble() * 0.7,
    ).toColor();
    final at = i >= 40 - pose
        ? Offset(other.nextDouble() * 900, other.nextDouble() * 600)
        : Offset(x, y);
    c.drawRect(at & Size(w, h), Paint()..color = col);
  }
  if (eye != null) {
    c.drawRect(const Rect.fromLTWH(500, 300, 24, 20), Paint()..color = eye);
  }
  final img = await rec.endRecording().toImage(
    (900 * scale).round(),
    ((bars ? 2000 : 600) * scale).round(),
  );
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

/// [base] with something drawn over it, cut and made smaller.
Future<Uint8List> _over(
  Uint8List base,
  void Function(Canvas c) draw, {
  Rect crop = const Rect.fromLTWH(0, 0, 900, 600),
  double scale = 1,
}) async {
  final codec = await ui.instantiateImageCodec(base);
  final img = (await codec.getNextFrame()).image;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..scale(scale)
    ..translate(-crop.left, -crop.top)
    ..drawImage(
      img,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
  draw(c);
  final out = await rec.endRecording().toImage(
    (crop.width * scale).round(),
    (crop.height * scale).round(),
  );
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<FrameLook> _look(Future<Uint8List> p) async =>
    (await FrameLook.of(await p))!;

void main() {
  testWidgets('a detail — one frame, another pose — a frame beside it', (
    t,
  ) async {
    await t.runAsync(() async {
      final looks = [
        await _look(drawing(1, eye: Colors.white)),
        await _look(drawing(1, eye: Colors.black)),
        await _look(drawing(1, pose: 6)),
        await _look(drawing(2)),
        // The same as a screenshot, bars around.
        await _look(drawing(1, eye: Colors.red, bars: true)),
      ];
      final s = alikeInPlace(looks[0], looks[2]);
      expect(s, inExclusiveRange(sameDrawing, sameFrame));
      final r = framesOf(looks);
      expect(r.frames, [
        [0, 1, 4],
        [2],
        [3],
      ]);
      expect(r.links, {1: 0});
      // Said to be apart, it is not put back.
      expect(framesOf(looks, alone: {1}).frames.first, [0, 4]);
      expect(
        framesOf(
          looks,
          known: [
            [1, 3],
          ],
        ).frames.first,
        containsAll([1, 3]),
      );
    });
  });

  testWidgets('a small change is seen on a screenshot with bars too', (
    t,
  ) async {
    await t.runAsync(() async {
      final a = await drawing(1, eye: Colors.white, bars: true);
      final b = await drawing(1, eye: Colors.black, bars: true);
      final small = await drawing(1, eye: Colors.white, bars: true, scale: 0.5);
      final (p, q) = (await changePixels(a, b))!;
      final c = findChanges(p, q);
      expect(c.places, hasLength(1));
      expect(
        c.places.single.a.contains(const Offset(512 / 900, 1010 / 2000)),
        isTrue,
      );
      final (x, y) = (await changePixels(a, small))!;
      expect(findChanges(x, y).places, isEmpty);

      final looks = [
        for (final e in [a, b, small]) (await CloseLook.of(e))!,
      ];
      expect(looks[0].sameAs(looks[1]), isFalse);
      expect(looks[0].sameAs(looks[2]), isTrue);
      Future<PictureDiff> diff(Uint8List o) async => (await comparePictures(
        a,
        await lookAtPage(PageSource('a', () async => a)),
        o,
        await lookAtPage(PageSource('b', () async => o)),
      ))!;
      expect((await diff(b)).alike, isFalse);
      expect((await diff(small)).alike, isTrue);
    });
  });

  test('frames: joined, parted, renamed files, saved and read', () {
    final m = MediaLibrary();
    m.joinFrame(['a', 'b', 'c']);
    m.scenes['s'] = 'Дождь';
    m.putInScene(['a', 'd'], 's');
    expect(m.frames.map((f) => f.files), [
      ['a', 'b', 'c'],
      ['d'],
    ]);
    // Out of its variants, still in the story.
    m.partFrame(['b']);
    expect(m.ofScene('s').map((f) => f.files), [
      ['a', 'c'],
      ['b'],
      ['d'],
    ]);
    expect(m.alone, {'b'});
    m.orderScene(m.ofScene('s').reversed.toList());
    m.moveTo({'a': ('n', 'a2')});
    final o = MediaLibrary.fromJson(m.toJson());
    expect(o.frames.map((f) => f.files), [
      ['d'],
      ['b'],
      ['a2', 'c'],
    ]);
    expect(o.scenes, {'s': 'Дождь'});
    // Deleted for good: nothing of them stays.
    o.forgetFrames(['a2', 'b', 'c', 'd']);
    expect([...o.frames, ...o.scenes.keys, ...o.alone], isEmpty);
  });

  testWidgets('what may differ: shade, shadow, light, crop, words, size', (
    t,
  ) async {
    await t.runAsync(() async {
      Paint grey(int v, double a) =>
          Paint()..color = Color.fromRGBO(v, v, v, a);
      void shadow(Canvas c, double to) => c.drawRect(
        const Rect.fromLTWH(0, 0, 900, 600),
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(to, 0), const [
            Color(0x55000000),
            Color(0x00000000),
          ]),
      );
      const dress = Rect.fromLTWH(300, 200, 130, 100);
      const eye = Rect.fromLTWH(200, 200, 24, 20);
      final a = await drawing(1);
      Future<Changes> to(
        void Function(Canvas c) f, {
        Rect crop = const Rect.fromLTWH(0, 0, 900, 600),
        double scale = 1,
      }) async =>
          (await changesOf(a, await _over(a, f, crop: crop, scale: scale)))!;
      void at(Changes c, Rect where, {int n = 1, Matcher? count}) {
        expect(c.places, count ?? hasLength(n));
        final r = c.places.first.a;
        final got = Rect.fromLTRB(
          r.left * 900,
          r.top * 600,
          r.right * 900,
          r.bottom * 600,
        );
        expect((got.center - where.center).distance, lessThan(16));
      }

      // A dress of a slightly other shade; a net of thin lines on it.
      at(await to((c) => c.drawRect(dress, grey(0, .06))), dress);
      at(
        await to((c) {
          for (var i = 0; i < 14; i++) {
            c.drawLine(
              Offset(300.0 + i * 8, 200),
              Offset(300.0 + i * 8, 300),
              grey(0, .35)..strokeWidth = 2,
            );
          }
        }),
        const Rect.fromLTWH(296, 200, 112, 100),
      );
      // A soft shadow is one place; a small thing in it is told apart, first.
      expect((await to((c) => shadow(c, 500))).places, hasLength(1));
      at(
        await to((c) {
          shadow(c, 700);
          c.drawRect(eye, grey(255, 1));
        }),
        eye,
        count: hasLength(greaterThan(1)),
      );
      // The whole darker: nothing; with an eye: only the eye.
      const all = Rect.fromLTWH(0, 0, 900, 600);
      expect((await to((c) => c.drawRect(all, grey(0, .3)))).places, isEmpty);
      at(
        await to((c) {
          c.drawRect(all, grey(0, .3));
          c.drawRect(eye, grey(255, 1));
        }),
        eye,
      );
      // Edges cut off.
      final cut = await to(
        (c) => c.drawRect(eye, grey(255, 1)),
        crop: const Rect.fromLTRB(40, 25, 870, 580),
      );
      expect(cut.moved, isTrue);
      at(cut, eye);
      // Words over the bottom.
      const words = Rect.fromLTWH(100, 520, 500, 50);
      at(await to((c) => c.drawRect(words, grey(255, 1))), words);
      // Saved smaller: no change, the same drawing.
      for (final k in [.5, .34]) {
        final small = await _over(a, (_) {}, scale: k);
        expect(await samePicture(a, small), isTrue);
        final (:frames, links: _) = framesOf([
          (await FrameLook.of(a))!,
          (await FrameLook.of(small))!,
        ]);
        expect(frames, hasLength(1));
      }
    });
  });

  testWidgets('a spot of a few points on a big page is no copy', (t) async {
    await t.runAsync(() async {
      const all = Rect.fromLTWH(0, 0, 900, 600);
      final base = await drawing(1);
      final a = await _over(base, (_) {}, scale: 2);
      const spot = Rect.fromLTWH(500, 300, 9, 2.5);
      final b = await _over(
        base,
        (c) => c.drawRect(spot, Paint()..color = Colors.white),
        scale: 2,
      );
      expect(await samePicture(a, b), isFalse);
      final at = (await changesOf(a, b))!.places.single.a;
      expect(at.contains(const Offset(504.5 / 900, 301.2 / 600)), isTrue);
      expect(at.width, lessThan(.03));
      // Darker as a whole and with less in the shadows: still the same.
      final c = await _over(
        base,
        (c) => c.drawRect(all, Paint()..color = const Color(0x28000000)),
        scale: 2,
      );
      expect(await samePicture(a, c), isTrue);
    });
  });

  testWidgets('half of it covered, a cage, a window with a detail: one group', (
    t,
  ) async {
    await t.runAsync(() async {
      final a = await drawing(1, eye: Colors.white);
      final blurred = Paint()..color = const Color(0xffe8d8d8);
      // Someone stands before the left part, up to the top and the bottom.
      void other(Canvas c) {
        c.drawRect(const Rect.fromLTWH(0, 0, 330, 600), blurred);
        for (var i = 0; i < 9; i++) {
          c.drawOval(
            Rect.fromLTWH(20.0 + i * 25, 10.0 + i * 60, 210, 90),
            Paint()..color = Color(0xff303050 + i * 0x101810),
          );
        }
      }

      void cage(Canvas c) {
        for (var x = 60.0; x < 900; x += 90) {
          c.drawRect(
            Rect.fromLTWH(x, 0, 14, 600),
            Paint()..color = Colors.grey,
          );
        }
      }

      void window(Canvas c) {
        c.drawRect(
          const Rect.fromLTWH(560, 20, 320, 260),
          Paint()..color = const Color(0xff606068),
        );
        c.drawOval(
          const Rect.fromLTWH(600, 50, 200, 190),
          Paint()..color = const Color(0xffe0b0a0),
        );
      }

      final all = [
        a,
        await drawing(3),
        await _over(a, other),
        await drawing(4),
        await _over(a, (c) {
          cage(c);
          window(c);
        }),
        await drawing(5),
        await _over(a, (c) {
          other(c);
          cage(c);
        }),
      ];
      final looks = [for (final p in all) (await FrameLook.of(p))!];
      for (final i in [2, 4, 6]) {
        expect(fieldsAlike(looks[0], looks[i]), greaterThan(sameFields));
      }
      for (final i in [1, 3, 5]) {
        expect(fieldsAlike(looks[0], looks[i]), lessThan(0.1));
      }
      // In whatever order they lie.
      for (final o in [
        [0, 1, 2, 3, 4, 5, 6],
        [6, 5, 4, 3, 2, 1, 0],
        [2, 1, 4, 3, 6, 5, 0],
      ]) {
        final r = storiesOf([for (final i in o) looks[i]]);
        final group = r.stories.firstWhere(
          (s) => s.any((n) => r.frames[n].any((i) => o[i] == 0)),
        );
        expect({
          for (final n in group) ...r.frames[n].map((i) => o[i]),
        }, containsAll([0, 2, 4, 6]));
      }
      // Put apart by hand, they stay so.
      final r = storiesOf(
        [looks[0], looks[2]],
        known: [
          [0],
          [1],
        ],
        scenes: ['a', 'b'],
      );
      expect(r.stories, hasLength(2));
    });
  });

  testWidgets('sorted, shown one by one, picked whole, sent with the note', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(1080, 2340)
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node n;
    late Directory dir;
    await io(t, () async {
      dir = await services.tempDir();
      n = await v.createNode(NodeType.note, null, title: 'Рисунки');
      for (final (i, p) in [
        await drawing(1, eye: Colors.white),
        await drawing(1, eye: Colors.black),
        await drawing(1, eye: Colors.red),
        await drawing(1, pose: 6),
        await drawing(5, hue: 20),
        // Pages of a comic: all different, of the same colours.
        await drawing(11, hue: 110, page: true),
        await drawing(12, hue: 110, page: true),
        await drawing(13, hue: 110, page: true),
        await drawing(14, hue: 110, page: true),
      ].indexed) {
        final f = File('${dir.path}/$i.png');
        await f.writeAsBytes(p);
        await v.addFileAttachment(n, f, kind: AttachmentKind.image);
      }
    });
    final ids = [for (final a in n.attachments) a.id];
    unawaited(
      Navigator.push(
        t.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) => NoteMediaScreen(node: n, items: (x) => x.attachments),
        ),
      ),
    );
    await pumpUntil(t, find.byKey(const Key('mediaMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('mediaMore')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('albumFrames')), findsNothing);
    await t.tap(find.byKey(const Key('albumSortFrames')));
    await pumpUntil(t, find.byKey(const Key('framesSave')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Кадр 1 · 3 вариации'), findsOneWidget);
    expect(
      t.widget<FilterChip>(find.byKey(const Key('frameLink_1'))).selected,
      isTrue,
    );
    // Nothing is written until agreed.
    expect(v.media.frames, isEmpty);
    await t.tap(find.byKey(const Key('framesSave')));
    await pumpUntil(t, find.byKey(const Key('mediaMore')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(
      v.media.frames.map((f) => [for (final x in f.files) ids.indexOf(x)]),
      [
        [0, 1, 2],
        [3],
        [5],
        [6],
        [7],
        [8],
      ],
    );
    expect(v.media.scenes.values, ['Группа 1', 'Группа 2']);
    expect(n.attachments, hasLength(9));
    expect(find.byKey(Key('gridTile_${ids[0]}')), findsOneWidget);
    expect(find.byKey(Key('gridTile_${ids[1]}')), findsNothing);

    // The word about it goes away by itself.
    await t.pump(const Duration(seconds: 12));
    await t.pumpAndSettle();

    // Sideways the next drawing, up the next variant.
    await t.tap(find.byKey(Key('gridTile_${ids[0]}')));
    await pumpUntil(t, find.byType(FrameViewer));
    await t.pumpAndSettle();
    String line(String key) => t.widget<Text>(find.byKey(Key(key))).data!;
    expect(line('frameVariant'), 'Группа 1 · вариация 1 из 3');
    await t.fling(
      find.byKey(const Key('framePages')),
      const Offset(0, -300),
      1500,
    );
    await t.pumpAndSettle();
    expect(line('frameVariant'), 'Группа 1 · вариация 2 из 3');
    await t.tap(find.byKey(const Key('frameChanges')));
    await pumpUntil(t, find.byKey(const Key('change_0')));
    expect(find.text('Мест с отличиями: 1'), findsOneWidget);
    expect(find.byKey(const Key('change_1')), findsNothing);
    // Either side may be any of them, the first one too.
    await t.tap(find.byKey(const Key('changesSide_false')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('changesPick_2')));
    await t.tap(find.byKey(const Key('changesPick_2')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(find.text('Вариация 3'), findsOneWidget);
    expect(find.text('Вариация 2'), findsOneWidget);
    // The one of the other side: they change places.
    await t.ensureVisible(find.byKey(const Key('changesPick_1')));
    await t.tap(find.byKey(const Key('changesPick_1')));
    await pumpIo(t);
    await t.pumpAndSettle();
    expect(
      t
          .widget<ChoiceChip>(find.byKey(const Key('changesSide_true')))
          .label
          .toString(),
      contains('Вариация 3'),
    );
    Navigator.pop(t.element(find.byType(ChangesScreen)));
    await t.pumpAndSettle();
    await t.fling(
      find.byKey(const Key('framePages')),
      const Offset(-300, 0),
      1500,
    );
    await t.pumpAndSettle();
    expect(line('frameTitle'), 'Кадр 2 из 7');
    Navigator.pop(t.element(find.byType(FrameViewer)));
    await t.pumpAndSettle();

    // One tile picked is all its variants.
    await t.longPress(find.byKey(Key('gridTile_${ids[0]}')));
    await t.pumpAndSettle();
    expect(find.textContaining('Выбрано 3'), findsWidgets);

    // With the note into another notebook.
    late MediaLibrary there;
    late List<String> at;
    await io(t, () async {
      final f = File('${dir.path}/a.notty');
      await exportFolder(v, n, 'секрет', f, dir, iterations: 1000);
      final (_, w) = await newVault();
      final got = await importFolder(w, f, 'секрет', null, dir);
      at = [for (final a in got.attachments) a.id];
      there = w.media;
    });
    expect(there.frames.first.files, at.take(3));
    expect(there.ofScene(there.frames.last.scene!), hasLength(4));
    expect(there.scenes.values, ['Группа 1', 'Группа 2']);
  });
}
