/// «Освободить место»: which photos, films and sounds of a folder may go,
/// and which are to stay: the loved ones and the faces of the notes.
library;

import 'covers.dart';
import 'manga.dart';
import 'models.dart';
import 'title_parts.dart';
import 'vault.dart';

typedef CleanFile = (Node note, Attachment file);

/// Something lying right in the folder, with what may go out of it.
class CleanBranch {
  final Node node;
  final List<CleanFile> files;
  const CleanBranch(this.node, this.files);
}

class CleanPlan {
  final List<CleanBranch> branches;

  /// What stays for its heart, or the star of its note or folder; the covers;
  /// files of comics.
  final List<CleanFile> loved, covers, comics;

  /// Notes and folders behind a password or not shown for their age: nothing
  /// of them is touched.
  final int shut;

  /// Files that other notes need, outside of what goes: taken out of here,
  /// they give no room back.
  final Set<String> elsewhere;
  const CleanPlan(
    this.branches,
    this.loved,
    this.covers,
    this.comics,
    this.shut,
    this.elsewhere,
  );

  bool get isEmpty =>
      branches.isEmpty && loved.isEmpty && covers.isEmpty && comics.isEmpty;
}

const cleanKinds = {
  AttachmentKind.image,
  AttachmentKind.video,
  AttachmentKind.audio,
};

/// The room [files] take, one standing in several notes counted once.
int cleanBytes(Iterable<CleanFile> files, [Set<String> not = const {}]) {
  final seen = <String>{...not};
  return files.fold(0, (s, f) => seen.add(f.$2.id) ? s + f.$2.size : s);
}

CleanPlan cleanPlan(Vault v, Iterable<String> ids) {
  final kids = <String, List<Node>>{};
  for (final n in v.all) {
    if (!n.isTrashed && n.parentId != null) (kids[n.parentId!] ??= []).add(n);
  }
  final loved = <CleanFile>[], covers = <CleanFile>[], comics = <CleanFile>[];
  final seen = <String>{};
  var shut = 0;

  void walk(Node n, List<CleanFile> go, {bool starred = false, int deep = 0}) {
    if (n.isTrashed || !seen.add(n.id)) return;
    if (v.isAgeOut(n) || n.isFolder && v.needsUnlock(n)) {
      shut++;
      return;
    }
    // The folder that is cleaned may be a favourite itself: it was chosen.
    final star = starred || deep > 0 && n.starred;
    final faces = {
      ?coverOf(v, n)?.id,
      if (n.data['photoId'] case final String x) x,
      for (final p in n.titleParts) p.poster,
      ...folderPhotos(n),
    };
    final pages = {
      for (final c in chaptersOf(n)) ...[c.att, ...c.words.values],
    };
    for (final a in n.attachments) {
      if (!a.hasBlob) continue;
      final f = (n, a);
      if (pages.contains(a.id)) {
        comics.add(f);
      } else if (!cleanKinds.contains(a.kind)) {
        continue;
      } else if (star || v.media.favorites.contains(a.id)) {
        loved.add(f);
      } else if (faces.contains(a.id)) {
        covers.add(f);
      } else {
        go.add(f);
      }
    }
    for (final k in kids[n.id] ?? const <Node>[]) {
      walk(k, go, starred: star, deep: deep + 1);
    }
  }

  final branches = <CleanBranch>[];
  void branch(Node n, int deep, [bool starred = false]) {
    final go = <CleanFile>[];
    walk(n, go, deep: deep, starred: starred);
    if (go.isNotEmpty) branches.add(CleanBranch(n, go));
  }

  final roots = [for (final id in ids) ?v.get(id)];
  final one = roots.length == 1 && roots.single.isFolder ? roots.single : null;
  if (one != null && !v.needsUnlock(one) && !v.isAgeOut(one)) {
    // What lies in the folder is told apart.
    final inside = kids.remove(one.id) ?? const <Node>[];
    branch(one, 0);
    for (final k in [
      ...inside,
    ]..sort((a, b) => a.displayTitle.compareTo(b.displayTitle))) {
      branch(k, 1);
    }
  } else {
    for (final n in roots) {
      branch(n, 0);
    }
  }
  final here = <String>{
    for (final b in branches)
      for (final f in b.files) f.$2.id,
  };
  final from = <(String, String)>{
    for (final b in branches)
      for (final f in b.files) (f.$1.id, f.$2.id),
  };
  return CleanPlan(branches, loved, covers, comics, shut, {
    for (final n in v.all)
      if (!v.isHidden(n))
        for (final a in n.attachments)
          if (here.contains(a.id) && !from.contains((n.id, a.id))) a.id,
  });
}
