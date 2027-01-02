import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/manga.dart';
import 'package:notty/data/page_stamp.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/ui/manga/manga_page.dart';
import 'package:notty/ui/manga/manga_reader.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A page with a see-through stamp 24 dots off its lower right corner, as
/// a site packs it.
Future<ui.Image> page({
  Color paper = Colors.white,
  void Function(Canvas c, double w)? also,
  bool stamp = true,
  double wide = 900,
  double strength = 0.62,
  Color tone = const Color(0xFF616161),
}) async {
  final jpg = await packed(paper, also, stamp, wide, strength, tone);
  return (await (await ui.instantiateImageCodec(jpg)).getNextFrame()).image;
}

Future<Uint8List> packed(
  Color paper,
  void Function(Canvas c, double w)? also,
  bool stamp,
  double wide,
  double strength,
  Color tone,
) async {
  const high = 1270.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)
    ..drawRect(Rect.fromLTWH(0, 0, wide, high), Paint()..color = paper)
    ..drawRect(
      Rect.fromLTWH(70, 60, wide - 150, 1000),
      Paint()..color = const Color(0xFF707070),
    );
  also?.call(c, wide);
  if (stamp) {
    final p = Paint()
      ..strokeWidth = 7
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = tone;
    c.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, strength));
    for (var i = 0; i < 8; i++) {
      final x = wide - 250 + i * 28, y = high - 54;
      i.isEven
          ? c.drawOval(Rect.fromLTWH(x, y, 18, 28), p)
          : c.drawLine(Offset(x, y), Offset(x + 16, y + 28), p);
    }
    c.restore();
  }
  final i = await rec.endRecording().toImage(wide.toInt(), high.toInt());
  final raw = (await i.toByteData())!;
  return img.encodeJpg(
    img.Image.fromBytes(
      width: i.width,
      height: i.height,
      bytes: raw.buffer,
      numChannels: 4,
    ),
    quality: 92,
  );
}

/// Tones and lines going under the stamp.
void art(Canvas c, double w) {
  c.drawRect(
    Rect.fromLTWH(w - 400, 1100, 220, 170),
    Paint()..color = const Color(0xFF303030),
  );
  for (var i = 0; i < 12; i++) {
    c.drawLine(
      Offset(w - 190 + i * 20, 1270),
      Offset(w - 150 + i * 20, 1150),
      Paint()
        ..color = const Color(0xFF202020)
        ..strokeWidth = 6,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<Uint8List> corner(Future<ui.Image> p) async =>
      (await cornerOf(await p, right: true))!;
  PageStamp? stampOf(List<Uint8List> l) =>
      findStamp((left: const [], right: l));

  /// How far the dots are from those of the page without a stamp.
  double off(Uint8List clean, StampCover c) {
    var sum = 0.0, n = 0;
    for (var y = c.t; y < c.b; y++) {
      for (var x = c.l; x < c.r; x++) {
        final a = clean[(y * cornerW + x) * 4];
        final b = c.rgba[((y - c.t) * (c.r - c.l) + x - c.l) * 4];
        sum += (a - b).abs();
        n++;
      }
    }
    return sum / n;
  }

  test('a see-through name goes, the drawing under it stays', () async {
    final plain = await corner(page());
    final black = await corner(page(paper: Colors.black));
    final other = await corner(page(wide: 1100));
    final drawn = await corner(page(also: art));
    final s = stampOf([plain, drawn, black, other, drawn])!;
    for (final (paper, seen) in [
      (Colors.white, plain),
      (Colors.black, black),
    ]) {
      final c = coverOf(seen, s)!;
      expect(
        off(await corner(page(paper: paper, stamp: false)), c),
        lessThan(2),
      );
    }
    final c = coverOf(drawn, s)!;
    expect(off(await corner(page(also: art, stamp: false)), c), lessThan(7));
    // None there: nothing to cover, on paper or on a drawing.
    expect(coverOf(await corner(page(stamp: false)), s), isNull);
    expect(coverOf(await corner(page(stamp: false, also: art)), s), isNull);
  });

  test('black on light pages and white on dark ones', () async {
    void dim(Canvas c, double w) {
      c.drawRect(
        Rect.fromLTWH(w - 500, 1080, 500, 190),
        Paint()..color = const Color(0xFF404040),
      );
      c.drawCircle(
        Offset(w - 150, 1230),
        40,
        Paint()..color = const Color(0xFF6A6A6A),
      );
    }

    Future<Uint8List> black({void Function(Canvas, double)? also}) =>
        corner(page(also: also, strength: 0.38, tone: Colors.black));
    Future<Uint8List> white({
      void Function(Canvas, double)? also,
      Color paper = Colors.black,
    }) => corner(
      page(also: also, strength: 0.24, tone: Colors.white, paper: paper),
    );
    final light = await black(), drawn = await black(also: art);
    final dark = await white(), dimmed = await white(also: dim);
    final s = stampOf([light, drawn, dark, dimmed, light])!;
    final c = coverOf(drawn, s)!;
    expect(off(await corner(page(also: art, stamp: false)), c), lessThan(5));
    final d = coverOf(dimmed, s)!;
    expect(
      off(await corner(page(also: dim, stamp: false, paper: Colors.black)), d),
      lessThan(5),
    );
  });

  test('one that hides what is under it goes from bare paper only', () async {
    final plain = await corner(page(strength: 1));
    final black = await corner(page(strength: 1, paper: Colors.black));
    final drawn = await corner(page(strength: 1, also: art));
    final s = stampOf([plain, plain, black, drawn, plain])!;
    expect(coverOf(plain, s), isNotNull);
    expect(coverOf(drawn, s), isNull);
  });

  test('two pages are too few; numbers and edges are no name', () async {
    final a = await corner(page());
    expect(stampOf([a, a]), isNull);
    void number(Canvas c, double w) =>
        c.drawRect(Rect.fromLTWH(w - 40, 1240, 20, 16), Paint());
    final n = await corner(page(stamp: false, also: number));
    expect(stampOf([n, n, n, n]), isNull);
    void edge(Canvas c, double w) =>
        c.drawRect(Rect.fromLTWH(70, 1230, w - 150, 20), Paint());
    final e = await corner(page(stamp: false, also: edge));
    expect(stampOf([e, e, e, e]), isNull);
  });

  test('with it covered, the empty foot is a margin', () async {
    final p = await page();
    final cover = PageCover(
      await page(stamp: false).then((i) async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawColor(Colors.white, BlendMode.src);
        return rec.endRecording().toImage(270, 50);
      }),
      630,
      60,
      900,
    );
    expect((await contentOf(p)).bottom, greaterThan(0.96));
    expect((await contentOf(p, cover: cover)).bottom, lessThan(0.93));
  });

  test('one page with it on bare paper is enough, if others show it', () async {
    void panel(Canvas c, double w) {
      art(c, w);
      c.drawRect(Rect.fromLTWH(0, 900, w - 480, 370), Paint());
    }

    void beside(Canvas c, double w) =>
        c.drawRect(Rect.fromLTWH(0, 900, w - 480, 370), Paint());
    Future<Uint8List> one(void Function(Canvas, double) also) =>
        corner(page(also: also, strength: 0.38, tone: Colors.black));
    final clean = await one(beside), drawn = await one(panel);
    final s = stampOf([clean, drawn, await one(art), drawn])!;
    expect(coverOf(clean, s), isNotNull);
    final c = coverOf(drawn, s)!;
    expect(off(await corner(page(also: panel, stamp: false)), c), lessThan(5));
    // The same words on one page alone are no stamp.
    Future<Uint8List> no(void Function(Canvas, double) also) =>
        corner(page(also: also, stamp: false));
    expect(
      stampOf([clean, await no(panel), await no(art), await no(beside)]),
      isNull,
    );
  });

  testWidgets('the reader hides it when told, and shows it again', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final n = await io(t, () async {
      final a = Archive();
      for (var i = 0; i < 4; i++) {
        final b = await packed(
          Colors.white,
          i == 2 ? art : null,
          true,
          900,
          0.38,
          Colors.black,
        );
        a.addFile(ArchiveFile('$i.jpg', b.length, b));
      }
      final root = await tempDir();
      File('${root.path}/Кит 1.zip').writeAsBytesSync(ZipEncoder().encode(a));
      await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
      final n = app.vault.allNotes().single;
      n.data['mangaMode'] = 'pages';
      await app.vault.save(n);
      return n;
    });
    unawaited(
      readManga(t.element(find.byType(Scaffold).last), n, chaptersOf(n).single),
    );
    await pumpUntil(t, find.byType(PagePicture));
    PagePicture now() =>
        t.widget<PagePicture>(find.byType(PagePicture).hitTestable().first);
    expect(now().clean, isFalse);
    Future<void> turn() async {
      if (find.byKey(const Key('mangaLook')).hitTestable().evaluate().isEmpty) {
        await t.tapAt(t.getSize(find.byType(PagePicture)).center(Offset.zero));
        await t.pump(const Duration(seconds: 1));
      }
      await t.tap(find.byKey(const Key('mangaLook')));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.ensureVisible(find.byKey(const Key('mangaClean')));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const Key('mangaClean')));
      await t.pump();
      await t.tapAt(const Offset(20, 20));
      await t.pump(const Duration(seconds: 1));
    }

    await turn();
    expect(now().clean, isTrue);
    final o = now().image.chapter;
    for (var i = 0; i < 40 && o.stamp.value == null; i++) {
      await pumpIo(t);
    }
    expect(o.stamp.value, isNotNull);
    await pumpIo(t, rounds: 30);
    expect(o.covered(0), isTrue);
    await turn();
    expect(now().clean, isFalse);
    for (var i = 0; i < 6; i++) {
      await pumpIo(t, rounds: 10);
      await t.pump(const Duration(seconds: 3));
    }
  });
}
