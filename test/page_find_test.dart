import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/page_find.dart';
import 'package:notty/data/page_looks.dart';
import 'package:notty/data/phone_folder.dart';
import 'package:notty/data/photo_look.dart';
import 'package:notty/ui/manga/manga_reader.dart';
import 'package:notty/ui/who/photo_search.dart';

import 'package:notty/data/models.dart';
import 'package:notty/data/search_places.dart';
import 'package:notty/data/vault.dart';

import 'fakes.dart';
import 'helpers.dart';

/// A page of frames with things drawn in them, always the same for [seed].
/// [words]: bubbles filled another way, as in a translation.
ui.Picture _draw(int seed, {bool words = false}) {
  final r = math.Random(seed);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFFFFFFFF), BlendMode.src);
  for (var i = 0; i < 6; i++) {
    final at = Rect.fromLTWH(20 + (i % 2) * 295, 20 + (i ~/ 2) * 290, 280, 275);
    c
      ..save()
      ..clipRect(at)
      ..drawColor(Color(0xFF000000 | r.nextInt(0xFFFFFF)), BlendMode.src);
    for (var k = 0; k < 7; k++) {
      final o = at.topLeft + Offset(r.nextDouble() * 280, r.nextDouble() * 275);
      final p = Paint()..color = Color(0xFF000000 | r.nextInt(0xFFFFFF));
      k.isEven
          ? c.drawCircle(o, 15 + r.nextDouble() * 60, p)
          : c.drawRect(o & Size(20 + r.nextDouble() * 90, 60), p);
    }
    c
      ..drawOval(
        Rect.fromLTWH(at.left + 20, at.top + 15, 110, 60),
        Paint()..color = const Color(0xFFFFFFFF),
      )
      ..drawRect(
        Rect.fromLTWH(at.left + 40, at.top + (words ? 30 : 42), 70, 8),
        Paint(),
      )
      ..restore();
  }
  return rec.endRecording();
}

Future<Uint8List> _png(int seed, {bool words = false, Rect? cut}) async {
  final all = await _draw(seed, words: words).toImage(600, 900);
  final r = cut ?? const Rect.fromLTWH(0, 0, 600, 900);
  final rec = ui.PictureRecorder();
  Canvas(rec).drawImageRect(all, r, Offset.zero & r.size, Paint());
  final im = await rec.endRecording().toImage(
    r.width.round(),
    r.height.round(),
  );
  final d = await im.toByteData(format: ui.ImageByteFormat.png);
  return d!.buffer.asUint8List();
}

void main() {
  test('a light page in all detail is not lost', () {
    // The sum of its squares does not go into 32 bits.
    const w = 300, h = 420;
    final page = Grey(Uint8List(w * h), w, h);
    for (var i = 0; i < w * h; i++) {
      page.px[i] = 255 - (((i % w) ~/ 30) * 7 + (i ~/ w ~/ 30) * 5) % 40;
    }
    final at = layAt(page, page, (sure: 0, wide: 1, x: 0, y: 0));
    expect(at.sure, closeTo(1, 0.001));
    expect((at.wide, at.x, at.y), (1.0, 0.0, 0.0));
  });

  test('a crop finds its page and its place on it', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final looks = <String, Grey>{
      for (var i = 0; i < 12; i++)
        '$i': pageLook((await pagePixels(await _png(i), 300))!),
    };
    for (final (seed, cut) in [
      (3, const Rect.fromLTWH(300, 300, 290, 290)),
      (7, const Rect.fromLTWH(20, 590, 280, 180)),
      (9, const Rect.fromLTWH(0, 100, 600, 500)),
    ]) {
      final p = (await pagePixels(
        await _png(seed, words: true, cut: cut),
        900,
      ))!;
      final q = await askedLook(p);
      final all = likelyPages(q, looks);
      expect(all.first.$1, '$seed');
      final page = (await pagePixels(await _png(seed), wideFor(all.first.$2)))!;
      final at = await layOpened(page, q, all.first.$2);
      expect(worthShowing([at.sure, 0.6]), 1);
      // Even edges of the crop were left out: what stayed is looked for.
      // The black line said elsewhere pulls the place a little.
      final b = insideOf(p);
      expect(at.x * 600, closeTo(cut.left + b.l, 20), reason: '$seed');
      expect(at.y * 600, closeTo(cut.top + b.t, 20), reason: '$seed');
      expect(at.wide * 600, closeTo(b.w, 20), reason: '$seed');
    }
    // A page that is not there is not made up.
    final q = await askedLook((await pagePixels(await _png(77), 900))!);
    final all = <double>[];
    for (final (id, at) in likelyPages(q, looks).take(4)) {
      final page = (await pagePixels(await _png(int.parse(id)), 300))!;
      all.add((await layOpened(page, q, at)).sure);
    }
    expect(worthShowing(all..sort((a, b) => b.compareTo(a))), 0);
  });

  testWidgets('a crop leads to the page of a comic', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    late Uint8List asked;
    await io(tester, () async {
      final root = await tempDir();
      for (var c = 0; c < 2; c++) {
        final a = Archive();
        for (var i = 0; i < 4; i++) {
          final b = await _png(c * 4 + i);
          a.addFile(ArchiveFile('$i.png', b.length, b));
        }
        File('${root.path}/Кит ${c + 1}.zip')
            .writeAsBytesSync(ZipEncoder().encode(a));
      }
      await takeIn(app.vault, (await scanFolder(root))!, null, await tempDir());
      asked = await _png(
        6,
        words: true,
        cut: const Rect.fromLTWH(300, 300, 290, 290),
      );
    });
    final n = app.vault.allNotes().single;
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(builder: (_) => PhotoSearchScreen(asked)),
        );
    await pumpUntil(tester, find.byKey(const Key('searchFillPages')));
    expect(find.textContaining('страниц комиксов: 8'), findsOneWidget);
    await tester.tap(find.byKey(const Key('searchFillPages')));
    await pumpUntil(tester, find.byKey(const Key('foundPage_0')));
    expect(find.byKey(const Key('foundPage_1')), findsNothing);
    expect(find.textContaining('Глава 2, стр. 3'), findsOneWidget);
    // Nothing of the pages lies open on the phone.
    await io(tester, () async {
      final f = Directory('${app.vault.store.root.path}/looks').listSync();
      expect(f.length, 2);
    });

    await tester.tap(find.byKey(const Key('foundPage_0')));
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 500));
    // Looking at it does not move the place where the comic was left.
    expect(n.data['mangaAt'], isNull);
    await tester.tap(find.byKey(const Key('foundRead')));
    await pumpIo(tester, rounds: 25);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<MangaReader>(find.byType(MangaReader)).page, 2);
    await tester.pumpWidget(const SizedBox());

    // Left out for its age (not looked at yet) it is not found.
    Future<int> found() async => (await tester.runAsync(
      () async =>
          (await PageLooks.of(app.vault).find((await pagePixels(asked, 900))!))
              .length,
    ))!;
    expect(await found(), 1);
    await io(
      tester,
      () => app.vault.saveSettings(
        app.vault.settings.copyWith(
          views: {
            Vault.agesKey: ['ordinary'],
          },
        ),
      ),
    );
    expect(await found(), 0);

    // In the bin it is not found.
    await io(tester, () => app.vault.trash(n.id));
    expect(PageLooks.of(app.vault).chapters(), isEmpty);
  });

  testWidgets('folders are searched one after another', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Uint8List asked;
    late Node a, b, shut;
    await io(tester, () async {
      a = await v.createFolder(null, 'Автор А');
      b = await v.createFolder(null, 'Манга');
      shut = await v.createFolder(null, 'Тайная');
      Future<void> comic(String name, List<int> pages, Node? to) async {
        final root = await tempDir();
        final z = Archive();
        for (final i in pages) {
          final x = await _png(i);
          z.addFile(ArchiveFile('$i.png', x.length, x));
        }
        File('${root.path}/$name 1.zip')
            .writeAsBytesSync(ZipEncoder().encode(z));
        final had = {for (final n in v.allNotes()) n.id};
        await takeIn(v, (await scanFolder(root))!, null, await tempDir());
        final n = v.allNotes().firstWhere((n) => !had.contains(n.id));
        await v.move([n.id], to?.id);
      }

      await comic('Кит', [0, 1], a);
      await comic('Пруд', [6, 7], b);
      await comic('Рыба', [6, 5], null);
      asked = await _png(
        6,
        words: true,
        cut: const Rect.fromLTWH(300, 300, 290, 290),
      );
    });
    unawaited(v.setFolderPassword(shut.id, 'xyzt'));
    await pumpIo(tester, rounds: 15);
    v.log.places = {
      'photo': SearchPlaces([shut.id, 'gone', b.id]),
    };
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => PhotoSearchScreen(asked, from: a.id),
          ),
        );
    await pumpUntil(tester, find.byKey(const Key('searchFillPages')));
    // The folder it is asked in goes first, the shut one is not searched.
    expect(find.text('Автор А → Манга → всё остальное'), findsOneWidget);
    await tester.tap(find.byKey(const Key('searchFillPages')));
    await pumpUntil(tester, find.byKey(const Key('searchOn')));
    // Nothing in the first: gone on by itself. Found in the second: stopped.
    expect(find.textContaining('Нашлось в «Манга»'), findsOneWidget);
    expect(find.text('Пруд'), findsOneWidget);
    expect(find.text('Рыба'), findsNothing);
    await tester.tap(find.byKey(const Key('searchOn')));
    await pumpUntil(tester, find.text('Рыба'));
    expect(find.text('Пруд'), findsOneWidget);
    await pumpIo(tester);
    expect(find.byKey(const Key('searchOn')), findsNothing);

    // Only in the first folder.
    await tester.tap(find.byKey(const Key('searchPlaces')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('placeDrop_${b.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('placeRest')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('placeOk')));
    await pumpUntil(tester, find.textContaining('в этих папках нет'));
    expect(v.log.places['photo']!.folders, [a.id]);
    expect(find.text('Пруд'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
