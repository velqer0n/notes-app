import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/poster_offers.dart';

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
}
