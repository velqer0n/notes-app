/// What making photos and videos lighter would give: looked through without
/// touching anything, by folder, note and file.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../core/image_size.dart';
import 'models.dart';
import 'odd_pictures.dart' show isOddPicture;
import 'page_fix.dart' show pictureFormat;
import 'vault.dart';

/// What a photo is, by its first bytes.
class PhotoLook {
  final int width, height;
  final String format;

  /// Moves, was written by hand, is a camera's raw file: not to be touched.
  final bool special;
  const PhotoLook(this.width, this.height, this.format, {this.special = false});

  static const none = PhotoLook(0, 0, '', special: true);

  factory PhotoLook.of(Uint8List head, String name, {bool special = false}) {
    final s = imageSize(head);
    final f = pictureFormat(head);
    return s == null || s.$1 <= 0 || s.$2 <= 0
        // Not measured (HEIC): only making it shows what it gives.
        ? PhotoLook(0, 0, f, special: special || isOddPicture(name))
        : PhotoLook(s.$1, s.$2, f, special: special || f == 'GIF');
  }

  bool get measured => width > 0 && height > 0;
}

/// The longest side to save a photo with: a long strip (a chat, a comic)
/// keeps its size, or its letters could not be read.
int photoSideFor(int w, int h, int side) {
  final long = math.max(w, h), short = math.min(w, h);
  return short > 0 && long > short * 2.5 ? math.max(long, side) : side;
}

/// About how much a photo of [bytes] would take; 0: it is left as it is.
int photoGuess(PhotoLook p, int bytes, int side, {double by = 1}) {
  if (side == 0 || p.special || !p.measured) return 0;
  final long = math.max(p.width, p.height);
  // More than this the format cannot hold.
  if (long > 16000 && photoSideFor(p.width, p.height, side) > 16000) return 0;
  final scale = math.min(1.0, photoSideFor(p.width, p.height, side) / long);
  final packed = p.format == 'WebP' || p.format == 'AVIF';
  if (packed && scale == 1) return 0;
  final px = p.width * p.height;
  final dense = bytes / px;
  // Lossy kinds tell by their weight how much is drawn there; a PNG weighs
  // much whatever is drawn.
  final now = switch (p.format) {
    'PNG' || 'BMP' => (dense * 0.12).clamp(0.03, 0.16),
    'WebP' || 'AVIF' => dense,
    _ => (dense * 0.6).clamp(0.03, 0.2),
  };
  // Made smaller, a picture has more in each of its points.
  final each = math.min(0.3, now / math.pow(scale, 0.6));
  final made = (px * scale * scale * each * by).round();
  return made < bytes * 0.9 ? math.max(1, made) : 0;
}

/// Whether the gain is worth losing a little of the quality for.
bool worthIt(int bytes, int less) => less >= 100 << 10 && less >= bytes * 0.2;

class ShrinkFile {
  final Node note;
  final Attachment att;
  const ShrinkFile(this.note, this.att);
  bool get video => att.kind == AttachmentKind.video;
}

/// A folder or a note with what can be made lighter in it.
class ShrinkBranch {
  final Node node;
  final List<ShrinkBranch> inside;
  final List<ShrinkFile> own;
  ShrinkBranch(this.node, this.inside, this.own);

  /// Everything in it, however deep.
  late final List<ShrinkFile> files = [
    ...own,
    for (final b in inside) ...b.files,
  ];
  late final int bytes = files.fold(0, (s, f) => s + f.att.size);
}

bool canShrink(Attachment a) =>
    a.hasBlob &&
    a.size > 0 &&
    (a.kind == AttachmentKind.image || a.kind == AttachmentKind.video);

/// [ids] with everything inside them; a file that stands in several notes
/// is counted in the first. The second: folders with a password, not looked
/// into.
(List<ShrinkBranch>, int) shrinkTree(Vault v, Iterable<String> ids) {
  final kids = <String, List<Node>>{};
  for (final n in v.all) {
    if (!n.isTrashed && n.parentId != null) (kids[n.parentId!] ??= []).add(n);
  }
  final seen = <String>{}, taken = <String>{};
  var locked = 0;
  ShrinkBranch? walk(Node n) {
    if (n.isTrashed || !seen.add(n.id)) return null;
    if (n.isFolder && v.needsUnlock(n)) {
      locked++;
      return null;
    }
    final own = [
      for (final a in n.attachments)
        if (canShrink(a) && taken.add(a.id)) ShrinkFile(n, a),
    ];
    final inside = [for (final k in kids[n.id] ?? const <Node>[]) ?walk(k)];
    return own.isEmpty && inside.isEmpty ? null : ShrinkBranch(n, inside, own);
  }

  return (
    [
      for (final id in ids)
        if (v.get(id) case final n?) ?walk(n),
    ],
    locked,
  );
}
