/// What a note or a folder looks like in a list: a picture out of it, so
/// that it is seen what is inside.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'models.dart';
import 'spoilers.dart';
import 'templates.dart';
import 'vault.dart';

/// 'first', 'last' or 'none': of a note by itself (`cover`), else of all.
const coverKey = 'cover';
const noteCoversKey = 'noteCovers';
const folderCoversKey = 'folderCovers';

/// [att] is null when the picture stands elsewhere than among the files of
/// the note (older packs).
typedef Cover = ({String id, Attachment? att});

/// Papers, cards and passwords do not show what is in them by themselves.
bool _private(Node n) =>
    n.type == NodeType.account ||
    const {'card', 'doc', 'ecp', 'med', 'wifi'}.contains(n.template?.id);

/// Pictures of [n] in their order, the gallery first; the films apart.
(List<Attachment>, List<Attachment>) picturesOf(Vault v, Node n) {
  final hidden = v.media.albums.isEmpty ? const <String>{} : v.hiddenMedia;
  final by = {
    for (final a in n.attachments)
      if (!hidden.contains(a.id)) a.id: a,
  };
  final images = [
    for (final id in n.gallery) ?by.remove(id),
    for (final a in by.values)
      if (a.kind == AttachmentKind.image) a,
  ];
  return (
    images,
    [
      for (final a in by.values)
        if (a.kind == AttachmentKind.video) a,
    ],
  );
}

Cover? coverOf(Vault v, Node n) {
  if (n.isFolder) return null;
  var how = n.data[coverKey] as String?;
  if (how == null) {
    if (n.data['photoId'] case final String id) {
      return (id: id, att: n.attachments.where((a) => a.id == id).firstOrNull);
    }
    // A picture of the set chosen by hand says enough.
    if (n.emblem != null || _private(n)) return null;
    how = v.settings.views[noteCoversKey] as String? ?? 'first';
  }
  if (how == 'none') return null;
  final (images, films) = picturesOf(v, n);
  final l = images.isEmpty ? films : images;
  if (l.isEmpty) return null;
  final a = how == 'last' ? l.last : l.first;
  return (id: a.id, att: a);
}

/// Kept with the vault and gone with it.
class _Kept {
  final folders = <String, List<Cover>>{};
  Map<String?, List<Node>>? inside;
  final small = <String, Uint8List>{};
  Future<void> turn = Future.value();
}

final _kept = Expando<_Kept>();
_Kept _of(Vault v) {
  if (_kept[v] case final k?) return k;
  final k = _kept[v] = _Kept();
  v.addListener(() {
    k.folders.clear();
    k.inside = null;
  });
  return k;
}

const folderPictures = 3;

/// Covers of what lies at the top of a folder (or of folders in it). Nothing
/// comes out of a folder with a password, open or not.
List<Cover> folderCovers(Vault v, Node f) {
  if (f.isLocked || v.settings.views[folderCoversKey] == false) return const [];
  final k = _of(v);
  if (k.folders[f.id] case final l?) return l;
  if (k.inside == null) {
    final m = k.inside = {};
    for (final n in v.all) {
      if (!n.isTrashed) (m[n.parentId] ??= []).add(n);
    }
  }
  final out = <Cover>[];
  k.folders[f.id] = out;
  final here = k.inside![f.id] ?? const <Node>[];
  final notes = [
    for (final n in here)
      if (!n.isFolder && coverOf(v, n) != null) n,
  ];
  Vault.sortNodes(notes, v.sortFor(f.id), v.settings);
  for (final n in notes) {
    if (out.length == folderPictures) return out;
    if (spoilerEpisode(v, n) == null) out.add(coverOf(v, n)!);
  }
  for (final n in here) {
    if (!n.isFolder) continue;
    for (final c in folderCovers(v, n)) {
      if (out.length == folderPictures) return out;
      out.add(c);
    }
  }
  return out;
}

String coverMark(Cover c) => '${c.id}_${c.att?.size}';

Uint8List? coverReady(Vault v, Cover c) => _of(v).small[coverMark(c)];

/// Photos lighter than this are shown as they are.
const _light = 150 << 10;

/// The picture itself, small: a big photo is made small once and kept, or a
/// list of notes would unpack all of them each time.
Future<Uint8List?> coverPicture(Vault v, Cover c) async {
  final k = _of(v), mark = coverMark(c);
  if (k.small[mark] case final b?) return b;
  Uint8List keep(Uint8List b) {
    if (k.small.length > 250) k.small.remove(k.small.keys.first);
    return k.small[mark] = b;
  }

  try {
    if (c.att == null || c.att!.size <= _light) {
      return keep(await v.readAttachment(c.id));
    }
    final was = await v.readStill(c.id, 'cover_$mark');
    if (was != null) return keep(was);
  } catch (_) {
    return null;
  }
  // Big ones one by one.
  final done = Completer<Uint8List?>();
  k.turn = k.turn.then((_) async {
    try {
      if (v.isDisposed) return done.complete(null);
      if (k.small[mark] case final b?) return done.complete(b);
      await v.flush();
      final small = await _smaller(
        await v.cipher.decryptFileToBytes(v.store.attachmentFile(c.id)),
      );
      if (small != null && !v.isDisposed) {
        await v.writeStill(c.id, 'cover_$mark', small);
        keep(small);
      }
      done.complete(small);
    } catch (_) {
      if (!done.isCompleted) done.complete(null);
    }
  });
  return done.future;
}

Future<Uint8List?> _smaller(Uint8List b) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(b);
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    // The shorter side: a long strip must not become a thread.
    getTargetSize: (w, h) {
      final by = math.min(1, 256 / math.min(w, h));
      return ui.TargetImageSize(
        width: (w * by).ceil(),
        height: (h * by).ceil(),
      );
    },
  );
  final f = await codec.getNextFrame();
  codec.dispose();
  // Only the top of a strip is ever seen.
  var image = f.image;
  if (image.height > image.width * 2) {
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImage(image, ui.Offset.zero, ui.Paint());
    final p = rec.endRecording();
    final top = await p.toImage(image.width, image.width * 2);
    p.dispose();
    image.dispose();
    image = top;
  }
  final out = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return out?.buffer.asUint8List();
}
