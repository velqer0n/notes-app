/// Chapters of different comics that came into one note: which is which, and
/// taking some of them into another note.
library;

import 'dart:convert';

import '../core/natural_sort.dart';
import 'episodes.dart';
import 'manga.dart';
import 'models.dart';
import 'page_zip.dart';
import 'phone_folder.dart' show sealed;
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
    try {
      final z = await PageZip.open(sealed(v, c.att));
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
  }
  return c.number.isNotEmpty ? '' : parseChapterName(c.name)?.title ?? '';
}

String _plain(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

/// Puts everything back as it was; false when the notes changed since.
typedef UndoMove = Future<bool> Function();

/// Takes the chapters [ids] of [from] into [to] with their pages, ticks and
/// the place of reading. A number [to] has already becomes a name there:
/// nothing is put over anything.
Future<UndoMove> moveChapters(
  Vault v,
  Node from,
  Node to,
  Set<String> ids,
) async {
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
  markChapters(to, read, true);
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
