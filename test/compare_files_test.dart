import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_fix.dart';
import 'package:notty/data/page_zip.dart';
import 'package:notty/data/picture_diff.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/compare/compare_pictures.dart';
import 'package:notty/ui/compare/compare_screen.dart';
import 'package:notty/ui/compare/compare_words.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A page with a drawing of its own; [note]: a sign laid over a part of it.
Future<Uint8List> _draw(
  int seed, {
  int w = 400,
  int h = 600,
  bool note = false,
}) async {
  final r = math.Random(seed);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..scale(w / 200, h / 300)
    ..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  for (var i = 0; i < 40; i++) {
    c.drawRect(
      Rect.fromLTWH(
        r.nextDouble() * 180,
        r.nextDouble() * 280,
        5 + r.nextDouble() * 50,
        5 + r.nextDouble() * 50,
      ),
      Paint()..color = Color(0xFF000000 | r.nextInt(0xFFFFFF)),
    );
  }
  if (note) {
    c.drawRect(
      const Rect.fromLTWH(20, 20, 60, 30),
      Paint()..color = const Color(0xFF00FF00),
    );
  }
  final i = await rec.endRecording().toImage(w, h);
  final d = await i.toByteData(format: ui.ImageByteFormat.png);
  i.dispose();
  return d!.buffer.asUint8List();
}

/// A page of ink lines; [paint]: coloured between them, else grey shades.
Future<Uint8List> _ink(
  int seed, {
  bool paint = false,
  bool note = false,
}) async {
  final r = math.Random(seed), tint = math.Random(seed + 1000);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  for (var i = 0; i < 30; i++) {
    final at = Rect.fromLTWH(
      r.nextDouble() * 600,
      r.nextDouble() * 1000,
      60 + r.nextDouble() * 250,
      60 + r.nextDouble() * 250,
    );
    final grey = 150 + r.nextInt(105);
    final fill = paint
        ? Color.fromARGB(
            255,
            110 + tint.nextInt(145),
            110 + tint.nextInt(145),
            110 + tint.nextInt(145),
          )
        : Color.fromARGB(255, grey, grey, grey);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    if (i.isEven) {
      c
        ..drawOval(at, Paint()..color = fill)
        ..drawOval(at, line);
    } else {
      c
        ..drawRect(at, Paint()..color = fill)
        ..drawRect(at, line);
    }
  }
  if (note) {
    c.drawRect(
      const Rect.fromLTWH(100, 100, 350, 250),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    for (var i = 0; i < 8; i++) {
      c.drawRect(
        Rect.fromLTWH(120, 120 + i * 28, 300, 10),
        Paint()..color = const Color(0xFF000000),
      );
    }
  }
  final i = await rec.endRecording().toImage(800, 1200);
  final d = await i.toByteData(format: ui.ImageByteFormat.png);
  i.dispose();
  return d!.buffer.asUint8List();
}

Future<File> _zip(String path, List<Uint8List> pages) async {
  final f = File(path);
  final z = await ZipOut.create(f);
  for (final (i, b) in pages.indexed) {
    await z.addBytes('стр ${i + 1}.png', b);
  }
  await z.close();
  return f;
}

Future<(PageFacts, PageFacts, PictureDiff?)> _lay(
  Uint8List a,
  Uint8List b,
) async {
  final fa = await lookAtPage(PageSource('a', () async => a));
  final fb = await lookAtPage(PageSource('b', () async => b));
  return (fa, fb, await comparePictures(a, fa, b, fb));
}

const _names = ('Первый', 'Второй');

void main() {
  testWidgets('the same drawing, a smaller one, a changed one, another', (
    t,
  ) async {
    await t.runAsync(() async {
      final big = await _draw(1, w: 1000, h: 1500);
      final (fa, _, same) = await _lay(big, big);
      expect(same!.same, isTrue);
      expect(pictureVerdict(fa, fa, same, _names), [
        'Это один и тот же файл, байт в байт',
      ]);

      final (a, b, d) = await _lay(big, await _draw(1, w: 250, h: 375));
      expect(d!.alike, isTrue, reason: '${d.share}');
      expect(d.clearer, 1, reason: '${d.sharper}');
      final words = pictureVerdict(a, b, d, _names);
      expect(words.first, 'Рисунок один и тот же');
      expect(words, contains('Первый крупнее: 1000 × 1500 против 250 × 375'));

      final (_, _, part) = await _lay(
        big,
        await _draw(1, w: 1000, h: 1500, note: true),
      );
      expect(part!.partly, isTrue);
      // The sign takes 3 % of the page, and stands in its upper left.
      expect(part.share, inInclusiveRange(0.015, 0.06));
      final red = [
        for (final (i, x) in part.fields.indexed)
          if (x > PictureDiff.far) (i % part.across, i ~/ part.across),
      ];
      expect(red.every((f) => f.$1 < part.across * 0.45), isTrue);
      expect(red.every((f) => f.$2 < part.down * 0.2), isTrue);

      final (_, _, other) = await _lay(big, await _draw(2, w: 1000, h: 1500));
      expect(other!.other, isTrue, reason: '${other.share}');
    });
  });

  test('what two comics came to, in words', () {
    PageFacts f(int w, int bytes) => PageFacts(
      bytes: bytes,
      width: w,
      height: w * 3 ~/ 2,
      format: 'JPEG',
      hash: 1,
    );
    PagePair pair(int a, int b, {double sharper = 1, int red = 0}) =>
        PagePair(a, b)
          ..looked = true
          ..diff = PictureDiff(
            across: 10,
            down: 10,
            fields: Uint8List(100)..fillRange(0, red, 200),
            sharper: sharper,
          );
    final a = [for (var i = 0; i < 4; i++) f(1600, 1000000)];
    final b = [for (var i = 0; i < 4; i++) f(1600, 600000)];
    var w = comicVerdict(
      [for (var i = 0; i < 4; i++) pair(i, i)],
      a,
      b,
      (26 << 20, 17 << 20),
      _names,
    );
    expect(w, [
      'Страницы одни и те же: 4',
      'По чёткости разницы почти нет',
      'Второй легче на 9,0 МБ (35 %)',
      'Второй занимает меньше места, а на вид не хуже',
    ]);
    w = comicVerdict(
      [
        pair(0, 0, sharper: 1.4),
        pair(1, 1, sharper: 1.4, red: 5),
        PagePair(2, null),
        PagePair(3, null),
      ],
      a,
      [f(1000, 1), f(1000, 1)],
      (26 << 20, 17 << 20),
      _names,
    );
    expect(w.first, 'Комикс один, но не всё совпало');
    expect(w, contains('Первый: страницы, которых нет в другом — 3–4'));
    expect(w.any((x) => x.endsWith('стр. 2')), isTrue);
    expect(
      w,
      contains('Первый крупнее: обычно 1600 × 2400 против 1000 × 1500'),
    );
    expect(w.any((x) => x.contains('не хуже')), isFalse);
    expect(
      comicVerdict(
        [for (var i = 0; i < 4; i++) pair(i, i, red: 90)],
        a,
        b,
        (1, 1),
        _names,
      ).single,
      startsWith('Это разные комиксы'),
    );
  });

  testWidgets('two archives of one comic: a page missing, a page changed', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (x, y) = await io(t, () async {
      final d = await tempDir();
      Future<Node> put(String title, List<Uint8List> pages) async {
        final n = await v.createNode(NodeType.note, null, title: title);
        await v.addFileAttachment(
          n,
          await _zip('${d.path}/$title.zip', pages),
          kind: AttachmentKind.file,
          name: '$title.zip',
        );
        return n;
      }

      return (
        await put('полный', [for (var i = 1; i < 6; i++) await _draw(i)]),
        await put('лёгкий', [
          await _draw(1),
          await _draw(2, note: true),
          await _draw(4),
          await _draw(5),
        ]),
      );
    });
    final context = t.element(find.byType(Scaffold).last);
    unawaited(compareNotes(context, [x, y]));
    await pumpUntil(t, find.byKey(const Key('compareWords')));
    expect(find.text('Комикс один, но не всё совпало'), findsOneWidget);
    expect(
      find.text('Первый: страницы, которых нет в другом — 3'),
      findsOneWidget,
    );
    expect(find.text('Только отличия: 2'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('compareOnly')));
    await t.tap(find.byKey(const Key('compareOnly')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.byKey(const Key('comparePair_0')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('compareComics')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.tap(find.byKey(const Key('comparePair_0')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(ComparePicturesScreen), findsOneWidget);
    await pumpUntil(t, find.byKey(const Key('compareStage')));
    expect(find.textContaining('Рисунок местами разный'), findsWidgets);
    await t.ensureVisible(find.byKey(const Key('compareLook_marks')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('compareLook_marks')));
    await t.pumpAndSettle();
    expect(find.text('Красным — где рисунок разный'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('a painted comic against a black and white one', (t) async {
    await t.runAsync(() async {
      final (a, b, d) = await _lay(await _ink(1), await _ink(1, paint: true));
      expect((a.coloured, b.coloured), (false, true));
      expect(d!.byLines, isTrue, reason: '${d.share}');
      expect(d.alike, isTrue, reason: '${d.share}');
      final (_, _, part) = await _lay(
        await _ink(1),
        await _ink(1, paint: true, note: true),
      );
      expect((part!.byLines, part.partly), (true, true));
      // Lines of one drawing are told from those of another.
      final own = await pageLines(await _ink(1));
      expect(
        linesAlike(own!, (await pageLines(await _ink(1, paint: true)))!),
        greaterThan(0.7),
      );
      for (var i = 2; i < 8; i++) {
        final far = await pageLines(await _ink(i, paint: true));
        expect(linesAlike(own, far!), lessThan(0.4), reason: '$i');
      }
    });
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (x, y) = await io(t, () async {
      final d = await tempDir();
      Future<Node> put(String title, List<Uint8List> pages) async {
        final n = await v.createNode(NodeType.note, null, title: title);
        await v.addFileAttachment(
          n,
          await _zip('${d.path}/$title.zip', pages),
          kind: AttachmentKind.file,
          name: '$title.zip',
        );
        return n;
      }

      return (
        await put('серый', [for (var i = 1; i < 8; i++) await _ink(i)]),
        await put('цветной', [
          for (var i = 1; i < 8; i++)
            if (i != 4) await _ink(i, paint: true),
        ]),
      );
    });
    unawaited(compareNotes(t.element(find.byType(Scaffold).last), [x, y]));
    await pumpUntil(t, find.byKey(const Key('compareWords')));
    expect(
      find.text('Первый: страницы, которых нет в другом — 4'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Второй цветной, Первый чёрно-белый: сравнил по линиям рисунка',
      ),
      findsOneWidget,
    );
    expect(find.text('Только отличия: 1'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('two photos of notes: one is kept, the other goes to the trash', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (n, m, a, b) = await io(t, () async {
      final d = await tempDir();
      Future<(Node, Attachment)> put(String title, Uint8List x) async {
        final n = await v.createNode(NodeType.note, null, title: title);
        final f = File('${d.path}/$title.png')..writeAsBytesSync(x);
        return (
          n,
          await v.addFileAttachment(
            n,
            f,
            kind: AttachmentKind.image,
            name: '$title.png',
          ),
        );
      }

      final (n, a) = await put('море', await _draw(1, w: 800, h: 1200));
      final (m, b) = await put('копия', await _draw(1, w: 200, h: 300));
      return (n, m, a, b);
    });
    unawaited(
      compareMedia(t.element(find.byType(Scaffold).last), (n, a), (m, b)),
    );
    await pumpUntil(t, find.byKey(const Key('compareWords')));
    expect(find.text('Рисунок один и тот же'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('compareLook_curtain')));
    await t.tap(find.byKey(const Key('compareLook_curtain')));
    await t.pumpAndSettle();
    await t.drag(find.byKey(const Key('compareSplit')), const Offset(80, 0));
    await t.pump();
    await t.tap(find.byKey(const Key('compareKeep')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('compareKeep_1')));
    await t.pumpAndSettle();
    await t.tap(find.text('ОСТАВИТЬ'));
    for (var i = 0; i < 5; i++) {
      await pumpIo(t);
    }
    await t.pumpAndSettle();
    expect(find.byType(ComparePicturesScreen), findsNothing);
    expect(v.get(m.id)!.attachments.single.id, a.id);
    expect(v.media.trash.single.attachment.id, b.id);
    await t.pump(const Duration(seconds: 30));
  });

  testWidgets('two videos by the frame of the same moment', (t) async {
    final (app, s) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    s.onFrame = (_) => true;
    final (n, a, b) = await io(t, () async {
      final d = await tempDir();
      final n = await v.createNode(NodeType.note, null, title: 'Поездка');
      Future<Attachment> put(String name, int size) async {
        final f = File('${d.path}/$name')
          ..writeAsBytesSync(List.filled(size, 5));
        return v.addFileAttachment(
          n,
          f,
          kind: AttachmentKind.video,
          name: name,
        );
      }

      return (n, await put('a.mp4', 900000), await put('b.mp4', 500000));
    });
    s
      ..infos['a.mp4'] = const VideoInfo(width: 1920, height: 1080, us: 9000000)
      ..infos['b.mp4'] = const VideoInfo(width: 1280, height: 720, us: 5000000);
    unawaited(
      compareMedia(t.element(find.byType(Scaffold).last), (n, a), (n, b)),
    );
    await pumpUntil(t, find.byKey(const Key('compareTable')));
    expect(find.textContaining('Длина разная: 0:09 и 0:05'), findsOneWidget);
    expect(
      find.text('Первый крупнее: 1920 × 1080 против 1280 × 720'),
      findsOneWidget,
    );
    await t.tap(find.byKey(const Key('compareBackward')));
    await pumpUntil(t, find.byKey(const Key('compareTable')));
    // A second earlier, and of both the same moment.
    int early() => s.framesTaken.where((x) => x.inMilliseconds == 500).length;
    for (var i = 0; i < 40 && early() < 2; i++) {
      await pumpIo(t);
    }
    expect(early(), 2, reason: '${s.framesTaken}');
    await t.pump(const Duration(seconds: 30));
  });
}
