import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/page_fix.dart';
import 'package:notty/data/picture_diff.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/media_grid.dart' show MediaItem;
import 'package:notty/ui/widgets/similar_media.dart';

import 'fakes.dart';

/// A left-to-right (or right-to-left) gradient picture of [w]×[h], as PNG.
Future<Uint8List> _picture(int w, int h, {bool flip = false}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  final colors = [Colors.black, Colors.white];
  c.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(w.toDouble(), h / 3),
        flip ? colors.reversed.toList() : colors,
      ),
  );
  final img = await rec.endRecording().toImage(w, h);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

/// One drawing; [eye] is the small thing that differs between variants.
Future<Uint8List> _variant(
  int w,
  int h,
  Color eye, {
  bool shade = false,
}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(w / 900, h / 600);
  c.drawRect(
    const Rect.fromLTWH(0, 0, 900, 600),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(900, 200), [
        const Color(0xff203060),
        const Color(0xffe0d0a0),
      ]),
  );
  for (var i = 0; i < 9; i++) {
    c.drawCircle(
      Offset(60 + i * 95, 420 - i * 30),
      34,
      Paint()..color = Color(0xff406020 + i * 0x101510),
    );
  }
  c.drawRect(const Rect.fromLTWH(500, 480, 26, 20), Paint()..color = eye);
  if (shade) {
    c.drawRect(
      const Rect.fromLTWH(200, 120, 150, 110),
      Paint()..color = const Color(0x18000000),
    );
  }
  final img = await rec.endRecording().toImage(w, h);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

void main() {
  testWidgets('variants of one drawing are not copies; its smaller copy is', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node a;
    late List<int?> prints;
    late PictureDiff seen, copy;
    await io(t, () async {
      final pics = [
        await _variant(900, 600, Colors.white),
        await _variant(450, 300, Colors.white),
        await _variant(900, 600, Colors.black),
        // Only a slightly other shade, over a bigger part.
        await _variant(900, 600, Colors.white, shade: true),
      ];
      prints = [for (final p in pics) await pictureHash(p)];
      final facts = [
        for (final p in pics) await lookAtPage(PageSource('p', () async => p)),
      ];
      copy = (await comparePictures(pics[0], facts[0], pics[1], facts[1]))!;
      seen = (await comparePictures(pics[0], facts[0], pics[2], facts[2]))!;
      final dir = await services.tempDir();
      a = await v.createNode(NodeType.note, null, title: 'А');
      for (final (i, p) in pics.indexed) {
        final f = File('${dir.path}/$i.png');
        await f.writeAsBytes(p);
        await v.addFileAttachment(a, f, kind: AttachmentKind.image);
      }
    });
    // By the print alone all three are one picture.
    expect(looksSame(prints[0]!, prints[2]!), isTrue);
    expect(copy.alike, isTrue);
    expect(seen.partly, isTrue);

    await t.pumpAndSettle();
    final ids = [for (final x in a.attachments) x.id];
    unawaited(openSimilar(t.element(find.byType(Scaffold).first), [a.id]));
    await pumpUntil(t, find.byKey(Key('samePick_${ids[0]}')));
    expect(find.byKey(Key('samePick_${ids[1]}')), findsOneWidget);
    expect(find.byKey(Key('samePick_${ids[2]}')), findsNothing);
    expect(find.byKey(Key('samePick_${ids[3]}')), findsNothing);
  });

  testWidgets('the same picture in two sizes is one group', (tester) async {
    final hashes = await tester.runAsync(() async {
      return [
        await pictureHash(await _picture(640, 360)),
        await pictureHash(await _picture(320, 180)),
        await pictureHash(await _picture(640, 360, flip: true)),
      ];
    });
    final (big, small, other) = (hashes![0]!, hashes[1]!, hashes[2]!);
    Node n(String id) => Node(id: id, type: NodeType.note, title: id);
    Attachment a(String id) =>
        Attachment(id: id, kind: AttachmentKind.image, name: id);
    final items = [
      (n('1'), a('big')),
      (n('2'), a('small')),
      (n('3'), a('other')),
    ];
    final g = similarGroups(items, {
      'big': big,
      'small': small,
      'other': other,
    });
    expect(g, hasLength(1));
    expect(g.single.map((it) => it.$2.id), ['big', 'small']);
  });

  test('videos of one size are one group; unknown pictures are left', () {
    Node n(String id) => Node(id: id, type: NodeType.note, title: id);
    Attachment v(String id, int size) =>
        Attachment(id: id, kind: AttachmentKind.video, name: id, size: size);
    final g = similarGroups([
      (n('1'), v('a', 100)),
      (n('2'), v('b', 100)),
      (n('3'), v('c', 200)),
    ], const {});
    expect(g.single.map((it) => it.$2.id), ['a', 'b']);
  });

  test('the quick way finds the same groups as looking at every pair', () {
    final rnd = Random(7);
    final prints = <int>[];
    while (prints.length < 600) {
      final h = (rnd.nextInt(1 << 32) << 32) | rnd.nextInt(1 << 32);
      prints.add(h);
      // Some near copies, up to seven bits off: a part is over the line.
      for (var k = rnd.nextInt(3); k > 0; k--) {
        var x = h;
        for (var b = rnd.nextInt(8); b > 0; b--) {
          x ^= 1 << rnd.nextInt(64);
        }
        prints.add(x);
      }
    }
    final items = <MediaItem>[
      for (var i = 0; i < prints.length; i++)
        (
          Node(id: 'n', type: NodeType.note),
          Attachment(id: '$i', kind: AttachmentKind.image, name: '$i'),
        ),
    ];
    final group = List<int>.generate(prints.length, (i) => i);
    for (var i = 0; i < prints.length; i++) {
      for (var j = i + 1; j < prints.length; j++) {
        if (!looksSame(prints[i], prints[j])) continue;
        final (a, b) = (group[i], group[j]);
        for (var k = 0; k < group.length; k++) {
          if (group[k] == b) group[k] = a;
        }
      }
    }
    final want = <int, Set<String>>{};
    for (final (i, g) in group.indexed) {
      (want[g] ??= {}).add('$i');
    }
    String text(Iterable<Iterable<String>> x) =>
        ([for (final g in x) (g.toList()..sort()).join(',')]..sort()).join(' ');
    final got = similarGroups(items, {
      for (final (i, h) in prints.indexed) '$i': h,
    });
    expect(got, isNotEmpty);
    expect(
      text(got.map((g) => g.map((it) => it.$2.id))),
      text(want.values.where((g) => g.length > 1)),
    );
  });

  test('ten thousand pictures take no time', () {
    final rnd = Random(3);
    final items = <MediaItem>[
      for (var i = 0; i < 10000; i++)
        (
          Node(id: 'n', type: NodeType.note),
          Attachment(id: '$i', kind: AttachmentKind.image, name: '$i'),
        ),
    ];
    final w = Stopwatch()..start();
    similarGroups(items, {
      for (var i = 0; i < 10000; i++)
        '$i': (rnd.nextInt(1 << 32) << 32) | rnd.nextInt(1 << 32),
    });
    // ignore: avoid_print
    print('10000: ${w.elapsedMilliseconds} ms');
    expect(w.elapsedMilliseconds, lessThan(2000));
  });

  testWidgets('looked for in one note, in a folder, or against the rest', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node folder, a, b, c;
    await io(t, () async {
      final dir = await services.tempDir();
      Future<void> put(Node n, String name, int fill) async {
        final f = File('${dir.path}/$name');
        await f.writeAsBytes(List.filled(5000 + fill, fill));
        await v.addFileAttachment(n, f, kind: AttachmentKind.file);
      }

      folder = await v.createNode(NodeType.folder, null, title: 'Папка');
      a = await v.createNode(NodeType.note, folder.id, title: 'А');
      b = await v.createNode(NodeType.note, folder.id, title: 'Б');
      c = await v.createNode(NodeType.note, null, title: 'Далеко');
      await put(a, 'a1.zip', 1);
      await put(a, 'a2.zip', 1);
      await put(a, 'a3.zip', 2);
      await put(b, 'b3.zip', 2);
      await put(b, 'b4.zip', 3);
      await put(c, 'c4.zip', 3);
      await put(c, 'c5.zip', 4);
      await put(c, 'c6.zip', 4);
    });
    await t.pumpAndSettle();
    final ctx = t.element(find.byType(Scaffold).first);
    Finder groups() => find.byWidgetPredicate(
      (w) => w is Card && '${w.key}'.contains('same_'),
    );

    unawaited(openSimilar(ctx, [a.id]));
    await t.pumpAndSettle();
    expect(find.text('«А»'), findsOneWidget);
    expect(groups(), findsOneWidget);
    // Against the rest: a3 lies in «Б» too; what is only elsewhere is not
    // shown.
    await t.tap(find.byKey(const Key('sameWide_true')));
    await t.pumpAndSettle();
    expect(groups(), findsNWidgets(2));
    Navigator.of(ctx).pop();
    await t.pumpAndSettle();

    unawaited(openSimilar(ctx, [folder.id]));
    await t.pumpAndSettle();
    expect(groups(), findsNWidgets(2));
    Navigator.of(ctx).pop();
    await t.pumpAndSettle();

    // From the menu of a held note.
    unawaited(showItemActions(ctx, c));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('actionMore')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Найти одинаковые файлы'));
    await t.tap(find.text('Найти одинаковые файлы'));
    await t.pumpAndSettle();
    expect(find.text('«Далеко»'), findsOneWidget);
    expect(groups(), findsOneWidget);
  });

  testWidgets('pictures of one colour: copies go, others of one size stay', (
    t,
  ) async {
    final (app, services) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node a;
    await io(t, () async {
      final dir = await services.tempDir();
      a = await v.createNode(NodeType.note, null, title: 'А');
      for (final (i, c) in const [0x4080c0, 0x4080c0, 0xc08040].indexed) {
        final f = await writeImage('${dir.path}/$i.bmp', c);
        await v.addFileAttachment(a, f, kind: AttachmentKind.image);
        v.media.hashes[a.attachments.last.id] = 0;
      }
    });
    await t.pumpAndSettle();
    final other = a.attachments.last.id;
    unawaited(openSimilar(t.element(find.byType(Scaffold).first), [a.id]));
    final keep = find.byKey(Key('sameKeep_${a.attachments.first.id}'));
    await pumpUntil(t, keep);
    await pumpIo(t);
    await t.tap(keep);
    await pumpUntil(t, find.text('Одинаковых нет'));
    expect(a.attachments, hasLength(2));
    expect(a.attachments.map((x) => x.id), contains(other));
    await t.pump(const Duration(seconds: 12));
  });
}
