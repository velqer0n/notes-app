import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/poster_offers.dart';
import 'package:notty/ui/shikimori_import.dart' show noteShikiPic;
import 'package:notty/ui/widgets/attachments_view.dart';
import 'package:notty/ui/widgets/title_parts_view.dart';

import 'fakes.dart';
import 'helpers.dart';

Future<String> _pic(Vault v, Node n, int size) async {
  final f = File('${(await tempDir()).path}/p$size.jpg')
    ..writeAsBytesSync(Uint8List(size));
  return (await v.addFileAttachment(
    n,
    f,
    kind: AttachmentKind.image,
    name: 'Постер.jpg',
  )).id;
}

void main() {
  test('a poster there is not swapped: the new one waits beside it', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final old = await _pic(v, t, 100);
    t.gallery = [old];
    final got = await _pic(v, t, 200);
    final set = await offerPoster(v, t, at: '', cur: old, got: got);
    expect(set, isFalse);
    expect(t.gallery.first, old);
    expect(posterOffers(t).single.got, got);
  });

  test('nothing there: set at once, nothing to compare', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final got = await _pic(v, t, 200);
    expect(await offerPoster(v, t, at: '', cur: null, got: got), isTrue);
    expect(posterOffers(t), isEmpty);
  });

  test('«Заменить» puts the new one first', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final old = await _pic(v, t, 100);
    t.gallery = [old];
    final got = await _pic(v, t, 200);
    await offerPoster(v, t, at: '', cur: old, got: got);
    await acceptPosterOffer(v, t, posterOffers(t).single);
    expect(t.gallery.first, got);
    expect(posterOffers(t), isEmpty);
  });

  test('«Оставить»: the same picture is not offered again', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(NodeType.note, null, template: 'title');
    final old = await _pic(v, t, 100);
    t.gallery = [old];
    final got = await _pic(v, t, 200);
    await offerPoster(v, t, at: '', cur: old, got: got);
    await declinePosterOffer(v, t, posterOffers(t).single);
    expect(t.gallery, [old]);
    expect(t.attachments.any((a) => a.id == got), isFalse);
    final again = await _pic(v, t, 200);
    expect(await offerPoster(v, t, at: '', cur: old, got: again), isFalse);
    expect(posterOffers(t), isEmpty);
    // Another picture is offered.
    final other = await _pic(v, t, 300);
    await offerPoster(v, t, at: '', cur: old, got: other);
    expect(posterOffers(t).single.got, other);
  });

  testWidgets('one season left: no other poster among the pictures below', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (t, ids) = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Баскетбол',
        template: 'title',
      );
      final ids = <String>[];
      for (var i = 0; i < 5; i++) {
        final f = await writeImage(
          '${services.root.path}/$i.bmp',
          0x112233 + i,
        );
        ids.add(
          (await v.addFileAttachment(t, f, kind: AttachmentKind.image)).id,
        );
      }
      t.gallery = [ids[0]];
      t.titleParts = [
        TitlePart(kind: 'Сезон', count: 3)..poster = ids[1],
        TitlePart(kind: 'Сезон', count: 3)..poster = ids[2],
      ];
      noteShikiPic(t, ids[1], true);
      noteShikiPic(t, ids[2], true);
      noteShikiPic(t, ids[3], true);
      await offerPoster(v, t, at: t.titleParts[1].id, cur: ids[2], got: ids[3]);
      await v.save(t);
      return (t, ids);
    });
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).last), t));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    List<String> below() => tester
        .widgetList<EncryptedImage>(
          find.descendant(
            of: find.byType(AttachmentsView, skipOffstage: false),
            matching: find.byType(EncryptedImage, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .map((w) => w.attachmentId)
        .toList();
    await tester.scrollUntilVisible(
      find.byType(AttachmentsView),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // Both seasons and the user's own picture; not the one to decide on.
    expect(below(), [ids[1], ids[2], ids[4]]);
    final ctx = tester.element(find.byType(AttachmentsView));
    unawaited(deleteParts(ctx, t, {t.titleParts[1].id}));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(below(), [ids[4]]);
    expect(posterOffers(t), isEmpty);
    // Gone with the season, to the trash.
    expect(t.attachments.map((a) => a.id), [ids[0], ids[1], ids[4]]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
