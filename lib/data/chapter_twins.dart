/// The same chapter got twice, whole and not: told by the pages themselves.
library;

import 'dart:io';

import 'manga.dart';
import 'manga_archive.dart' show deleteChapters;
import 'models.dart';
import 'page_zip.dart';
import 'vault.dart';

/// What a page is known by without being opened.
typedef PagePrint = (int crc, int size);

Future<List<PagePrint>> printsOf(ByteSource s) async => [
  for (final e in (await PageZip.open(s)).pages()) (e.crc, e.size),
];

Future<List<PagePrint>> _printsIn(Vault v, Chapter c) =>
    printsOf(SealedSource(v.cipher, v.store.attachmentFile(c.att)));

bool _named(Chapter a, Chapter b) => a.number.isEmpty
    ? b.number.isEmpty &&
          (a.volume == b.volume || a.volume.isEmpty || b.volume.isEmpty) &&
          a.name.trim().isNotEmpty &&
          a.name.trim().toLowerCase() == b.name.trim().toLowerCase()
    : b.isOf(a.number, a.volume, a.name);

/// The chapter of [n] that [made] is a fuller copy of (or a shorter one): of
/// the same name, and half of the pages are the very same files.
Future<Chapter?> twinOf(Vault v, Node n, Chapter like, File made) async {
  final l = [
    for (final c in chaptersOf(n))
      if (!c.away && c.att.isNotEmpty && _named(like, c)) c,
  ];
  if (l.isEmpty) return null;
  final own = (await printsOf(FileSource(made))).toSet();
  for (final c in l) {
    try {
      final had = (await _printsIn(v, c)).toSet();
      final less = had.length < own.length ? had.length : own.length;
      if (less > 0 && had.intersection(own).length * 2 >= less) return c;
    } catch (_) {
      // Not a file with pages.
    }
  }
  return null;
}

/// Chapters all pages of which another one of the same name has: what may
/// go ([$2]) and what it is in ([$1]).
Future<List<(Chapter, Chapter)>> sameChapters(Vault v, Node n) async {
  final all = [
    for (final c in chaptersOf(n))
      if (!c.away && c.att.isNotEmpty && c.of.isEmpty) c,
  ];
  final prints = <String, Set<PagePrint>>{};
  Future<Set<PagePrint>> of(Chapter c) async {
    if (prints[c.id] case final p?) return p;
    try {
      return prints[c.id] = (await _printsIn(v, c)).toSet();
    } catch (_) {
      return prints[c.id] = const {};
    }
  }

  // The fullest first; of equal ones that which was translated or read.
  int worth(Chapter c) => (c.words.isNotEmpty ? 2 : 0) + (c.read ? 1 : 0);
  final line = [...all]
    ..sort(
      (a, b) => a.pages != b.pages
          ? b.pages.compareTo(a.pages)
          : worth(b).compareTo(worth(a)),
    );
  final out = <(Chapter, Chapter)>[];
  final gone = <String>{};
  for (final (i, keep) in line.indexed) {
    if (gone.contains(keep.id)) continue;
    for (final c in line.skip(i + 1)) {
      if (gone.contains(c.id) || !_named(keep, c)) continue;
      // A translation of it would be lost.
      if (c.words.keys.any((k) => !keep.words.containsKey(k))) continue;
      final less = await of(c);
      if (less.isEmpty || !(await of(keep)).containsAll(less)) continue;
      gone.add(c.id);
      out.add((keep, c));
    }
  }
  return out;
}

/// Leaves the fullest ones. What was read stays read where nothing is new.
Future<void> dropSame(Vault v, Node n, List<(Chapter, Chapter)> l) async {
  final list = chaptersOf(n);
  final to = {for (final (keep, c) in l) c.id: keep.id};
  for (final (keep, c) in l) {
    if (!c.read || c.pages < keep.pages) continue;
    for (final x in list) {
      if (x.id == keep.id) x.read = true;
    }
  }
  setChapters(n, list);
  if (mangaPlace(n) case final at? when to.containsKey(at.chapter)) {
    setMangaPlace(n, (chapter: to[at.chapter]!, page: at.page, into: at.into));
  }
  if (n.data['web'] case final Map web) {
    n.data['web'] = {
      for (final MapEntry(:key, :value) in web.entries)
        key: value is Map && value['got'] is Map
            ? {
                ...value,
                'got': {
                  for (final e in (value['got'] as Map).entries)
                    e.key: to[e.value] ?? e.value,
                },
              }
            : value,
    };
  }
  await deleteChapters(v, n, to.keys.toSet());
}
