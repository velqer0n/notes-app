/// «Разобрать»: what in the notebook asks for a hand.
library;

import 'day_log.dart';
import 'manga.dart';
import 'models.dart';
import 'smart.dart';
import 'vault.dart';

enum TidyKind {
  loose('Без папки'),
  empty('Пустые'),
  poster('Без постера'),
  status('Без статуса'),
  gaps('Пропуски в главах');

  final String label;
  const TidyKind(this.label);
}

/// [about] is what is wrong, said again only when it becomes another thing.
typedef TidyItem = ({Node note, String about});

/// Nothing but a name in it, and nothing leads to it.
bool isBlank(Node n) {
  if (n.isFolder || n.isSmart || n.pinned || n.starred) return false;
  if (n.text.trim().isNotEmpty ||
      n.attachments.isNotEmpty ||
      n.tags.isNotEmpty) {
    return false;
  }
  bool said(Object? x) => switch (x) {
    null || false || '' || 0 => false,
    String s => s.trim().isNotEmpty,
    List l => l.any(said),
    Map m => m.values.any(said),
    _ => true,
  };
  const own = {'template', 'kind', 'viewMode', 'color', 'icon', 'status'};
  return !n.data.entries.any((e) => !own.contains(e.key) && said(e.value));
}

/// Whole numbers of chapters missing between those there are: «5–7, 12».
String chapterGaps(Node n) {
  final by = <String, Set<int>>{};
  final list = chaptersOf(n);
  // Numbers that start anew in each volume are looked at volume by volume.
  final seen = <String>{};
  final anew = list.any((c) => c.number.isNotEmpty && !seen.add(c.number));
  for (final c in list) {
    final no = double.tryParse(c.number);
    if (no != null) {
      (by[anew ? c.volume : ''] ??= {}).add(no.floor());
    }
  }
  final out = <String>[];
  for (final e in by.entries) {
    final l = e.value.toList()..sort();
    for (var i = 1; i < l.length; i++) {
      final from = l[i - 1] + 1, to = l[i] - 1;
      if (from > to) continue;
      out.add(
        '${e.key.isEmpty ? '' : 'том ${e.key}: '}'
        '${from == to ? '$from' : '$from–$to'}',
      );
    }
  }
  return out.join(', ');
}

Map<TidyKind, List<TidyItem>> tidyUp(Vault v) {
  final out = {for (final k in TidyKind.values) k: <TidyItem>[]};
  final notes = [
    for (final n in v.allNotes())
      if (!isSecret(v, n)) n,
  ];
  void add(TidyKind k, Node n, [String about = '']) {
    if (v.log.fine[k.name]?[n.id] != about) {
      out[k]!.add((note: n, about: about));
    }
  }

  final blank = [
    for (final n in notes)
      if (isBlank(n)) n,
  ];
  if (blank.isNotEmpty) {
    // A name others point at is not empty: «Клан Кита» of ten people.
    final ids = {for (final n in blank) n.id};
    final named = <String>{};
    void walk(Object? x) {
      if (x is String) {
        if (ids.contains(x)) named.add(x);
      } else if (x is List) {
        x.forEach(walk);
      } else if (x is Map) {
        x.values.forEach(walk);
      }
    }

    for (final n in v.all) {
      for (final a in n.attachments) {
        if (a.kind == AttachmentKind.noteLink) walk(a.url);
      }
      for (final e in n.data.entries) {
        if (e.key != 'sections') walk(e.value);
      }
    }
    for (final n in blank) {
      if (!named.contains(n.id)) add(TidyKind.empty, n);
    }
  }
  for (final n in notes) {
    if (n.parentId == null && !n.isSmart && !n.pinned) add(TidyKind.loose, n);
    if (n.data['template'] != 'title') continue;
    if (n.str('status').isEmpty) add(TidyKind.status, n);
    if (!n.attachments.any((a) => a.kind == AttachmentKind.image)) {
      add(TidyKind.poster, n);
    }
    final g = chapterGaps(n);
    if (g.isNotEmpty) add(TidyKind.gaps, n, g);
  }
  return out;
}

/// «Так и надо».
Future<void> tidyFine(Vault v, TidyKind k, TidyItem i) {
  (v.log.fine[k.name] ??= {})[i.note.id] = i.about;
  v.notifyListeners();
  return v.saveLog();
}
