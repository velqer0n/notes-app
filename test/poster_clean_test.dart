import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/poster_clean.dart';
import 'package:notty/ui/shikimori_import.dart' show noteShikiPic;
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/title_parts_view.dart' show editTitlePart;
import 'package:notty/ui/widgets/toasts.dart';

import 'fakes.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// A poster-like picture: blocks of colour and a number in the corner.
Future<Uint8List> _poster(int w, int h, String number) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..scale(w / 200, h / 280);
  c.drawRect(
    const Rect.fromLTWH(0, 0, 200, 280),
    Paint()..color = Colors.brown,
  );
  c.drawCircle(const Offset(70, 100), 60, Paint()..color = Colors.amber);
  c.drawRect(
    const Rect.fromLTWH(20, 190, 100, 60),
    Paint()..color = Colors.indigo,
  );
  if (number == '2') {
    c.drawRect(
      const Rect.fromLTWH(150, 200, 30, 50),
      Paint()..color = Colors.white,
    );
  }
  final img = await rec.endRecording().toImage(w, h);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<Node> _title(Vault v) =>
    v.createNode(NodeType.note, null, title: 'Блич', template: 'title');

Future<Attachment> _add(Vault v, Node t, File f, String name) =>
    v.addFileAttachment(t, f, kind: AttachmentKind.image, name: name);

void main() {
  testWidgets('«Убрать постер» of a season: the file goes, undo brings it', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    late Attachment theirs, mine;
    final t = await io(tester, () async {
      final t = await _title(v);
      final dir = services.root.path;
      theirs = await _add(
        v,
        t,
        await writeImage('$dir/a.bmp', 0x336699),
        'a.bmp',
      );
      mine = await _add(
        v,
        t,
        await writeImage('$dir/b.bmp', 0x993366),
        'b.bmp',
      );
      noteShikiPic(t, theirs.id, true);
      applyParts(t, [
        TitlePart(count: 12, poster: theirs.id),
        TitlePart(count: 12, poster: mine.id),
      ]);
      await v.save(t);
      return t;
    });
    await _settle(tester);

    Future<void> takeOff(int i) async {
      unawaited(
        editTitlePart(tester.element(find.byType(Scaffold).last), t, i),
      );
      await _settle(tester);
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const Key('partPosterPick')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('partPosterRemove')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('partSave')));
      await _settle(tester);
      await tester.pumpAndSettle();
    }

    await takeOff(0);
    expect(t.titleParts.first.poster, '');
    expect(t.attachments.map((a) => a.id), [mine.id]);
    expect(allMedia(v).map((it) => it.$2.id), [mine.id]);
    expect(v.media.trash.single.attachment.id, theirs.id);

    Toasts.instance.items.last.action!.onPressed();
    await _settle(tester);
    expect(t.titleParts.first.poster, theirs.id);
    expect(t.attachments.map((a) => a.id), contains(theirs.id));
    expect(v.media.trash, isEmpty);
    expect((t.data['shikiImg'] as Map).keys, contains(theirs.id));

    // A photo of the user's is not thrown away: it is among the photos.
    await takeOff(1);
    expect(t.titleParts.last.poster, '');
    expect(t.attachments.map((a) => a.id), contains(mine.id));
    expect(v.media.trash, isEmpty);

    // One picked on that screen and taken off again leaves nothing.
    services.images.add(
      await io(
        tester,
        () => writeImage('${services.root.path}/c.bmp', 0x00aa00),
      ),
    );
    unawaited(editTitlePart(tester.element(find.byType(Scaffold).last), t, 1));
    await _settle(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partPosterPick')));
    await _settle(tester);
    expect(t.attachments, hasLength(3));
    await tester.longPress(find.byKey(const Key('partPosterPick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partPosterRemove')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('partSave')));
    await _settle(tester);
    expect(t.attachments, hasLength(2));
  });

  testWidgets('old hidden posters and weak copies go, look-alikes stay', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final bad = await io(tester, () async {
      final bad = <String>[];
      void same(Object? a, Object? b, String what) {
        if (!wrapMatcher(b).matches(a, {})) bad.add('$what: $a, not $b');
      }

      Future<Attachment> pic(Node t, int w, String number, String name) async {
        final f = File('${services.root.path}/$name$w$number.png');
        await f.writeAsBytes(await _poster(w, w * 7 ~/ 5, number));
        return _add(v, t, f, '$name.png');
      }

      final t = await _title(v);
      final hidden = await pic(t, 300, '1', 'old');
      final big = await pic(t, 700, '1', 'Постер');
      final weak = await pic(t, 225, '1', '1 сезон');
      final other = await pic(t, 225, '2', '2 сезон');
      final own = await pic(t, 200, '1', 'моё фото');
      for (final a in [hidden, big, weak, other]) {
        noteShikiPic(t, a.id, a == big);
      }
      t.gallery = [big.id];
      applyParts(t, [
        TitlePart(count: 12, poster: weak.id),
        TitlePart(count: 12, poster: other.id),
      ]);
      await v.save(t);
      final at = t.updatedAt;

      same(await cleanPosters(v), 2, '1');
      same(t.attachments.map((a) => a.id), [big.id, other.id, own.id], '2');
      same(t.titleParts.map((p) => p.poster), [big.id, other.id], '3');
      same(v.media.trash.map((x) => x.attachment.id).toSet(), {
        hidden.id,
        weak.id,
      }, '4');
      same(t.updatedAt, at, '5');
      same(await cleanPosters(v), 0, '6');

      // Put back by hand it is a plain photo: not thrown away again.
      await v.restoreMedia(
        v.media.trash.firstWhere((x) => x.attachment.id == hidden.id),
      );
      same((t.data['shikiImg'] as Map).keys, isNot(contains(hidden.id)), '7');

      // The very same file twice: one stays, in both places.
      final t2 = await _title(v);
      final one = await pic(t2, 400, '1', 'Постер');
      final two = await pic(t2, 400, '1', '1 сезон');
      t2.gallery = [one.id];
      applyParts(t2, [TitlePart(count: 12, poster: two.id)]);
      same(await cleanPosters(v), 1, '8');
      same(t2.attachments.map((a) => a.id), [one.id], '9');
      same(t2.titleParts.single.poster, one.id, '10');

      // One in an album is wanted.
      final kept = await pic(t, 640, '2', 'x');
      noteShikiPic(t, kept.id, true);
      await v.toggleFavorite(kept.id);
      // The weak copy goes, the wanted one stands in its place.
      same(await cleanPosters(v), 1, '11');
      same(t.attachments.any((a) => a.id == kept.id), true, '12');
      same(t.titleParts.last.poster, kept.id, '13');
      return bad;
    });
    expect(bad, isEmpty);
  });

  testWidgets('a ready album loses what was deleted; the trash is by day', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await _title(v);
      for (var i = 0; i < 3; i++) {
        final f = await writeImage(
          '${services.root.path}/$i.bmp',
          0x112233 * (i + 1),
          width: 48 + 16 * i,
        );
        await _add(v, t, f, '$i.bmp');
      }
      return t;
    });
    final [a, b, c] = [...t.attachments];
    final nav = Navigator.of(tester.element(find.byType(Scaffold).last));
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumScreen(title: 'Тяжёлые', items: allMedia(v)),
        ),
      ),
    );
    await _settle(tester);
    Finder tile(Attachment x) => find.byKey(Key('gridTile_${x.id}'));
    expect(tile(a), findsOneWidget);
    await io(tester, () => v.trashAttachment(t, a.id));
    await _settle(tester);
    expect(tile(a), findsNothing);
    expect(tile(b), findsOneWidget);

    await io(tester, () => v.trashAttachment(t, b.id));
    await io(tester, () => v.trashAttachment(t, c.id));
    final i = v.media.trash.indexWhere((x) => x.attachment.id == a.id);
    v.media.trash[i] = TrashedMedia(
      attachment: a,
      nodeId: t.id,
      deletedAt: v.clock().subtract(const Duration(days: 1)),
    );
    nav.pop();
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const MediaTrashScreen()),
      ),
    );
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Сегодня', findRichText: true), findsOneWidget);
    expect(find.textContaining('Вчера', findRichText: true), findsOneWidget);
    expect(find.textContaining('Занимает'), findsOneWidget);
    await tester.tap(find.byKey(const Key('trashSort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trashSort_note')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Блич', findRichText: true), findsOneWidget);
    expect(find.textContaining('Вчера', findRichText: true), findsNothing);
    await tester.tap(find.byKey(const Key('trashSort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trashSort_date')));
    await tester.pumpAndSettle();
  });
}
