/// Chapters of different comics that came into one note: which is which, and
/// taking some of them into another note.
library;

import 'dart:convert';

import '../core/natural_sort.dart';
import 'episodes.dart';
import 'manga.dart';
import 'models.dart';
import 'page_zip.dart';
import 'phone_folder.dart';
import 'title_parts.dart' show isRead;
import 'vault.dart';

/// Chapters whose files name one and the same title.
typedef ComicGroup = ({String title, Set<String> ids});

/// What the files of the chapters of [n] say they are of; those that say
/// nothing are in no group.
Future<List<ComicGroup>> comicsIn(Vault v, Node n) async {
  final by = <String, ComicGroup>{};
  for (final c in chaptersOf(n)) {
    final t = await _titleOf(v, c);
    final key = titleKey(t);
    if (key.isEmpty) continue;
    (by[key] ??= (title: t, ids: {})).ids.add(c.id);
  }
  return by.values.toList()..sort((a, b) => naturalCompare(a.title, b.title));
}

final _seriesTag = RegExp(r'<Series>\s*([^<]+?)\s*</Series>');

Future<String> _titleOf(Vault v, Chapter c) async {
  if (!c.away) {
    final t = await comicNameIn(sealed(v, c.att));
    if (t.isNotEmpty) return t;
  }
  return c.number.isNotEmpty ? '' : parseChapterName(c.name)?.title ?? '';
}

/// The title the archive itself names, '' = none.
Future<String> comicNameIn(ByteSource from) async {
  try {
    final z = await PageZip.open(from);
    // Readers (Mihon, Tachiyomi) write there what they saved.
    for (final e in z.entries) {
      if (e.name.split('/').last.toLowerCase() != 'comicinfo.xml') continue;
      if (e.size > 1 << 20) continue;
      final m = _seriesTag.firstMatch(
        utf8.decode(await z.read(e), allowMalformed: true),
      );
      if (m != null) return _plain(m[1]!);
    }
    final top = {
      for (final f in z.folders)
        if (f != '.') f.split('/').first,
    };
    if (top.length == 1) {
      final name = top.single;
      final parsed = parseChapterName(name);
      final t = parsed == null ? name : parsed.title;
      if (t.contains(RegExp(r'[^\d\s]'))) return t;
    }
  } catch (_) {
    // Spoiled: its name may still tell.
  }
  return '';
}

/// Chapters about to be taken that are of different comics, though they are
/// one group, or are all meant for the title [into]: how they would stand
/// apart. Null = they are of one, or nothing tells.
Future<List<FoundGroup>?> comicsApart(FoundFolder f, {Node? into}) async {
  final out = <FoundGroup>[];
  final names = <String>{};
  var mixed = false;
  for (final g in f.groups) {
    if (g.kind != FoundKind.chapters) {
      out.add(g);
      continue;
    }
    final by = <String, FoundGroup>{};
    for (final i in g.items) {
      var t = i.isArchive && !i.isForeign && i.dir == null
          ? await comicNameIn(FileSource(i.files.single.file))
          : '';
      if (t.isEmpty) t = i.chapter!.title;
      // What tells nothing goes where it was going.
      if (titleKey(t).isEmpty) t = into?.title ?? g.title;
      (by[titleKey(t)] ??= FoundGroup(
        g.folder,
        g.kind,
        t,
        [],
        strip: g.strip,
        on: g.on,
      )).items.add(i);
    }
    if (by.length > 1) mixed = true;
    names.addAll(by.keys);
    // Its pictures stay with the first.
    by.values.first.covers.addAll(g.covers);
    out.addAll(by.length > 1 || into != null ? by.values : [g]);
  }
  if (into != null) {
    if (names.length < 2) return null;
    final own = titleKeys(into);
    for (final g in out) {
      if (g.kind == FoundKind.chapters && own.contains(titleKey(g.title))) {
        g.to = into;
      }
    }
  } else if (!mixed) {
    return null;
  }
  return out;
}

String _plain(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

/// [name], or with a number after it when it is [taken]; it is taken then.
String freeName(String name, Set<String> taken) {
  var t = name;
  for (var i = 2; !taken.add(t.toLowerCase()); i++) {
    t = '$name $i';
  }
  return t;
}

/// The title that a chapter taken out got by itself once («Кит · Глава 21»)
/// without that tail; null when [n] is not such a note.
String? nameBeforeTail(Node n) {
  final list = chaptersOf(n);
  if (list.length != 1) return null;
  final tail = ' · ${list.single.label}';
  return n.title.endsWith(tail) && n.title.length > tail.length
      ? n.title.substring(0, n.title.length - tail.length)
      : null;
}

/// The notes taken out of the same comic as [n] (itself first), still named
/// and counted as they were there.
List<Node> takenOutWith(Vault v, Node n) {
  final name = nameBeforeTail(n);
  return [
    n,
    if (name != null)
      ...[
        for (final x in v.allNotes())
          if (x.id != n.id &&
              x.parentId == n.parentId &&
              nameBeforeTail(x) == name)
            x,
      ]..sort((a, b) => naturalCompare(a.title, b.title)),
  ];
}

/// What the archive of the first chapter of [n] calls itself, '' = nothing.
Future<String> comicNameOf(Vault v, Node n) async {
  final c = chaptersOf(n).where((c) => !c.away).firstOrNull;
  return c == null ? '' : comicNameIn(sealed(v, c.att));
}

/// Puts everything back as it was; false when the notes changed since.
typedef UndoMove = Future<bool> Function();

/// Takes the chapters [ids] of [from] into [to] with their pages, ticks and
/// the place of reading. A number [to] has already becomes a name there:
/// nothing is put over anything.
Future<UndoMove> moveChapters(
  Vault v,
  Node from,
  Node to,
  Set<String> ids, {
  bool fromOne = false,
}) async {
  final before = [(from, _Kept(from)), (to, _Kept(to))];
  final list = chaptersOf(from);
  final moving = [
    for (final c in list)
      if (ids.contains(c.id)) c,
  ];
  final left = [
    for (final c in list)
      if (!ids.contains(c.id)) c,
  ];
  final days = chapterDays(from);
  final place = mangaPlace(from);
  final there = chaptersOf(to);
  final keys = {for (final c in there) c.key};
  final read = <String>{};
  final names = <String, String>{};
  for (var c in moving) {
    if (c.read) read.add(c.id);
    c.read = false;
    final base = '${c.label} · ${from.displayTitle}';
    for (var i = 1; keys.contains(c.key); i++) {
      c = c.renamed(volume: '', number: '', name: i == 1 ? base : '$base · $i');
    }
    keys.add(c.key);
    there.add(c);
    if (!c.away) names[c.att] = '${c.label}.cbz';
    for (final e in c.words.entries) {
      names[e.value] = wordsFileName(c, e.key);
    }
  }

  for (final a in [
    for (final a in from.attachments)
      if (names.containsKey(a.id)) a,
  ]) {
    from.attachments.remove(a);
    if (!to.attachments.any((x) => x.id == a.id)) to.attachments.add(a);
    a.name = names[a.id]!;
  }
  setChapters(to, there);
  markChapters(to, read, true, days: days);
  if (fromOne) countFromOne(to);
  // A tick «глава 16» came from what is gone now.
  if (isRead(from)) {
    final numbers = {for (final c in left) c.number};
    for (final c in moving) {
      final no = int.tryParse(c.number);
      if (no == null || !read.contains(c.id) || numbers.contains(c.number)) {
        continue;
      }
      if (isWatched(from, no)) unmarkWatched(from, no, no);
    }
  }
  setChapters(from, left);
  if (place != null && ids.contains(place.chapter)) {
    from.data.remove('mangaAt');
    if (mangaPlace(to) == null) setMangaPlace(to, place);
  }
  // The new owner first: the files are never without one.
  await v.save(to);
  await v.save(from);

  Set<String> now(Node n) => {for (final c in chaptersOf(n)) c.id};
  final after = [now(from), now(to)];
  return () async {
    bool same(Set<String> a, Set<String> b) =>
        a.length == b.length && a.containsAll(b);
    if (v.get(from.id) == null ||
        v.get(to.id) == null ||
        !same(now(from), after[0]) ||
        !same(now(to), after[1])) {
      return false;
    }
    for (final (n, k) in before) {
      k.putBack(n, names.keys.toSet());
      await v.save(n);
    }
    return true;
  };
}

/// What moving changes in a note.
class _Kept {
  final Map<String, dynamic> data;
  final Map<String, (Attachment, String)> files;
  _Kept(Node n)
    : data = (jsonDecode(jsonEncode(n.data)) as Map).cast(),
      files = {for (final a in n.attachments) a.id: (a, a.name)};

  void putBack(Node n, Set<String> moved) {
    n.data
      ..clear()
      ..addAll(data);
    n.attachments.removeWhere((a) => moved.contains(a.id));
    for (final id in moved) {
      if (files[id] case (final a, final name)?) {
        n.attachments.add(a..name = name);
      }
    }
  }
}
