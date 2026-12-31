import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;

import '../core/avif.dart';
import '../core/image_size.dart';
import '../data/models.dart';
import '../data/title_parts.dart';
import '../data/vault.dart';
import '../services/background_work.dart';
import 'poster_offers.dart';
import 'shikimori_import.dart' show shikiPicBig;
import 'widgets/attachments_view.dart' show picturesInParts;
import 'widgets/similar_media.dart' show looksSame, pictureHash;
import 'widgets/toasts.dart';

/// Posters picked from the phone as posters (not photos of the note).
const _pickedKey = 'posterPics';

/// Notes that picture [id] came into [t] only to be a poster.
void notePickedPoster(Node t, String id) {
  t.data[_pickedKey] = [...?(t.data[_pickedKey] as List?), id];
}

/// Is picture [id] shown by [t] itself: its cover, a part, an episode, a
/// section, or waiting to be compared?
bool posterShown(Node t, String id) =>
    t.str('photoId') == id ||
    t.gallery.contains(id) ||
    t.titleParts.any((p) => p.poster == id) ||
    picturesInParts(t).contains(id) ||
    posterOffers(t).any((o) => o.got == id || o.cur == id);

bool _marked(Node t, String id) {
  final m = t.data['shikiImg'], l = t.data[_pickedKey];
  return (m is Map && m.containsKey(id)) || (l is List && l.contains(id));
}

/// Posters [ids] (id → the name of the part they were for) were taken off
/// or replaced. Those that were only posters go to the media trash when
/// nothing shows them any more: hidden in the note, they went on taking
/// room. A photo of the user's stays among the note's photos.
/// Returns the ones that went.
Future<Set<String>> dropPosters(
  Vault vault,
  Node t,
  Map<String, String> ids,
) async {
  final gone = <String>{};
  for (final MapEntry(key: id, value: label) in ids.entries) {
    if (!t.attachments.any((a) => a.id == id) || posterShown(t, id)) continue;
    if (!_marked(t, id) && shikiPicBig(t, id, label) == null) continue;
    await vault.trashAttachment(t, id);
    gone.add(id);
  }
  return gone;
}

/// «Постер в корзине» with «ОТМЕНИТЬ»: [back] puts it where it stood, its
/// file comes from the trash.
void toastPosterGone(
  Vault vault,
  Node t,
  Set<String> ids,
  void Function() back,
) {
  if (ids.isEmpty) return;
  Toasts.instance.show(
    'Постер в корзине',
    action: ToastAction('ОТМЕНИТЬ', () async {
      if (vault.get(t.id) == null) return;
      // First its place: a poster nothing shows would come as a photo.
      back();
      for (final x
          in vault.media.trash
              .where((x) => x.nodeId == t.id && ids.contains(x.attachment.id))
              .toList()) {
        await vault.restoreMedia(x);
      }
      await vault.save(t);
    }),
  );
}

/// Posters left behind before they were dropped at once: brought by the
/// app, shown nowhere in their note, yet in the gallery and taking room;
/// and a weak copy of a poster beside the same one in better quality, which
/// takes its places. All go to the media trash. Returns how many.
Future<int> cleanPosters(Vault vault, {bool Function()? stopped}) async {
  var n = 0;
  final known = vault.media.hashes.length;
  for (final t in vault.all.toList()) {
    if (t.data['template'] != 'title' || t.isTrashed) continue;
    // A picture on its way is not shown yet either.
    if (BackgroundWork.instance.running || (stopped?.call() ?? false)) {
      return n;
    }
    try {
      n += await cleanTitlePosters(vault, t);
    } catch (_) {
      // An unreadable picture: the next note.
    }
  }
  // The fingerprints are not made again next time.
  if (vault.media.hashes.length != known) await vault.saveMedia();
  return n;
}

/// The same for one title.
Future<int> cleanTitlePosters(Vault vault, Node t) async {
  var n = 0;
  // Hearted, in an album: kept, it is seen there.
  final wanted = vault.media.referred;
  for (final a in [...t.attachments]) {
    if (a.kind != AttachmentKind.image ||
        !_marked(t, a.id) ||
        wanted.contains(a.id) ||
        posterShown(t, a.id)) {
      continue;
    }
    // Just picked on a season's screen that is still open.
    if (t.data['shikiImg'] is! Map ||
        !(t.data['shikiImg'] as Map).containsKey(a.id)) {
      if (vault.clock().difference(a.createdAt).inHours < 1) continue;
    }
    await vault.trashAttachment(t, a.id, touch: false);
    n++;
  }

  // The same picture twice: the better one stands everywhere, the weak
  // copy goes. Ones waiting to be compared are left to the user.
  final asked = {
    for (final o in posterOffers(t)) ...[o.cur, o.got],
  };
  final images = [
    for (final a in t.attachments)
      if (a.kind == AttachmentKind.image && !asked.contains(a.id)) a.id,
  ];
  final labels = {'Постер', for (final p in t.titleParts) partLabel(t, p)};
  // Only what the app brought; a picture of the user's stays.
  bool mayGo(String id) =>
      !wanted.contains(id) &&
      (_marked(t, id) || labels.any((l) => shikiPicBig(t, id, l) != null));
  if (images.length < 2) return n;
  final size = {for (final a in t.attachments) a.id: a.size};
  final weak = <String, String>{}; // copy → the better one
  for (var i = 0; i < images.length; i++) {
    for (var j = i + 1; j < images.length; j++) {
      final (a, b) = (images[i], images[j]);
      if (weak.containsKey(a)) break;
      if (weak.containsKey(b)) continue;
      // The very same file twice: whoever brought it, one is enough.
      if (size[a] == size[b] && !(wanted.contains(a) && wanted.contains(b))) {
        if (listEquals(
          await vault.readAttachment(a),
          await vault.readAttachment(b),
        )) {
          final (keep, drop) = wanted.contains(b) ? (b, a) : (a, b);
          weak.updateAll((_, v) => v == drop ? keep : v);
          weak[drop] = keep;
          continue;
        }
      }
      if (!mayGo(a) && !mayGo(b)) continue;
      final (x, y) = (await _hash(vault, a), await _hash(vault, b));
      // Only a rough sieve: the fingerprint of a far smaller copy is quite
      // off.
      if (!looksSame(x, y, maxDiff: 18)) continue;
      final (pa, pb) = (
        await vault.readAttachment(a),
        await vault.readAttachment(b),
      );
      // 0: not a picture that could be read, or one flat colour.
      if (x == 0 || y == 0 || !await samePicture(pa, pb)) continue;
      final (wa, wb) = (imageSize(pa)?.$1 ?? 0, imageSize(pb)?.$1 ?? 0);
      final better = wa == wb ? pa.length >= pb.length : wa > wb;
      final (keep, drop) = better ? (a, b) : (b, a);
      if (!mayGo(drop)) continue;
      weak.updateAll((_, v) => v == drop ? keep : v);
      weak[drop] = keep;
    }
  }
  if (weak.isEmpty || BackgroundWork.instance.running) return n;
  t.titleParts = [
    for (final p in t.titleParts) p..poster = weak[p.poster] ?? p.poster,
  ];
  t.gallery = [
    ...{for (final g in t.gallery) weak[g] ?? g},
  ];
  if (weak[t.str('photoId')] case final k?) t.data['photoId'] = k;
  await vault.save(t, touch: false);
  for (final id in weak.keys) {
    if (posterShown(t, id)) continue;
    await vault.trashAttachment(t, id, touch: false);
    n++;
  }
  return n;
}

Future<int> _hash(Vault vault, String id) async => vault.media.hashes[id] ??=
    await pictureHash(await vault.readAttachment(id)) ?? 0;

/// Are [a] and [b] one picture in two sizes or qualities? Stricter than
/// the fingerprint: posters that differ in a number («2», «3») are not.
Future<bool> samePicture(Uint8List a, Uint8List b) async {
  final (sa, sb) = (imageSize(a), imageSize(b));
  if (sa == null || sb == null) return false;
  final (ra, rb) = (sa.$1 / sa.$2, sb.$1 / sb.$2);
  if ((ra - rb).abs() > ra * .03) return false;
  final (x, y) = (await _small(a), await _small(b));
  if (x == null || y == null) return false;
  var sum = 0, off = 0;
  for (var i = 0; i < x.length; i += 4) {
    var d = 0;
    for (var c = 0; c < 3; c++) {
      final k = (x[i + c] - y[i + c]).abs();
      if (k > d) d = k;
    }
    sum += d;
    if (d > 50) off++;
  }
  final n = x.length ~/ 4;
  return sum / n < 12 && off / n < .01;
}

Future<Uint8List?> _small(Uint8List bytes) async {
  const w = 40, h = 56;
  try {
    // Drawn, not decoded small: the decoder skips lines, and two sizes of
    // one picture come out unlike each other.
    final codec = await ui.instantiateImageCodec(await drawable(bytes));
    final img = (await codec.getNextFrame()).image;
    var from = img;
    // By halves, so that every point of the picture counts.
    while (from.width > w * 2 || from.height > h * 2) {
      final next = await _drawn(
        from,
        math.max(w, from.width ~/ 2),
        math.max(h, from.height ~/ 2),
      );
      from.dispose();
      from = next;
    }
    final out = await _drawn(from, w, h);
    from.dispose();
    codec.dispose();
    final data = await out.toByteData();
    out.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

Future<ui.Image> _drawn(ui.Image from, int w, int h) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawImageRect(
    from,
    ui.Rect.fromLTWH(0, 0, from.width.toDouble(), from.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.low,
  );
  final p = rec.endRecording();
  final img = await p.toImage(w, h);
  p.dispose();
  return img;
}
