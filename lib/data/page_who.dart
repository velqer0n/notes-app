/// Who is on the pages of comics: marked by hand on a page, gathered in the
/// note of the character. A page is known by what is in it and not by its
/// number: it stays marked when it is moved or its chapter is cut anew.
library;

import 'day_log.dart' show isSecret;
import 'manga.dart';
import 'models.dart';
import 'page_looks.dart' show FoundPage;
import 'page_zip.dart';
import 'phone_folder.dart' show sealed;
import 'vault.dart';

class PageWho {
  String chapter;
  int page;
  final String key;
  final Set<String> who;
  PageWho(this.chapter, this.page, this.key, this.who);

  Map<String, dynamic> toJson() => {
    'c': chapter,
    'p': page,
    'k': key,
    'w': [...who],
  };
}

String pageKey(ZipEntry e) => '${e.crc.toRadixString(16)}-${e.size}';

List<PageWho> pagesWho(Node n) => [
  if (n.data['pageWho'] case final List l)
    for (final x in l)
      if (x is Map && x['w'] is List)
        PageWho('${x['c']}', (x['p'] as num?)?.toInt() ?? 0, '${x['k']}', {
          for (final w in x['w'] as List) '$w',
        }),
];

Future<void> _put(Vault v, Node n, List<PageWho> l) async {
  final left = [
    for (final x in l)
      if (x.who.isNotEmpty) x.toJson(),
  ];
  left.isEmpty ? n.data.remove('pageWho') : n.data['pageWho'] = left;
  await v.save(n);
}

/// Who is marked on these pages of [chapter] (a number and [pageKey]).
Map<String, Set<String>> whoOnPages(Node n, Iterable<(int, String)> pages) {
  final had = {for (final x in pagesWho(n)) x.key: x.who};
  return {for (final (_, k) in pages) k: had[k] ?? const {}};
}

/// [said]: a name → to mark or to take the mark off.
Future<void> markPages(
  Vault v,
  Node n,
  String chapter,
  Iterable<(int, String)> pages,
  Map<String, bool> said,
) async {
  final l = pagesWho(n);
  for (final (i, key) in pages) {
    var x = l.where((x) => x.key == key).firstOrNull;
    if (x == null) l.add(x = PageWho(chapter, i, key, {}));
    for (final MapEntry(key: who, value: on) in said.entries) {
      on ? x.who.add(who) : x.who.remove(who);
    }
  }
  var names = false;
  for (final MapEntry(key: who, value: on) in said.entries) {
    final note = v.get(who);
    if (on && note != null && v.media.whoNames[who] != note.displayTitle) {
      v.media.whoNames[who] = note.displayTitle;
      names = true;
    }
  }
  // A name without a note is kept there as well.
  if (names || said.keys.any((w) => v.get(w) == null)) await v.saveMedia();
  await _put(v, n, l);
}

/// The marks of [who] become marks of [to]; null = there are none any more.
Future<void> movePagesWho(Vault v, String who, String? to) async {
  for (final n in [...v.all]) {
    if (n.data['pageWho'] == null) continue;
    final l = pagesWho(n);
    var any = false;
    for (final x in l) {
      if (!x.who.remove(who)) continue;
      any = true;
      if (to != null) x.who.add(to);
    }
    if (any) await _put(v, n, l);
  }
}

/// All pages with [who] in the order of the chapters. A comic behind a
/// password is told only to who is behind one as well.
List<(Node, PageWho)> pagesWith(Vault v, String who) {
  final me = v.get(who);
  final secret = me != null && isSecret(v, me);
  final out = <(Node, PageWho)>[];
  for (final n in v.all) {
    if (n.data['pageWho'] == null || n.isTrashed) continue;
    if (v.isHidden(n) || v.isClosed(n) || v.isAgeOut(n)) continue;
    if (!secret && isSecret(v, n)) continue;
    final order = {for (final (i, c) in chaptersOf(n).indexed) c.id: i};
    out.addAll(
      [
        for (final x in pagesWho(n))
          if (x.who.contains(who)) (n, x),
      ]..sort((a, b) {
        final c = (order[a.$2.chapter] ?? 1 << 30).compareTo(
          order[b.$2.chapter] ?? 1 << 30,
        );
        return c != 0 ? c : a.$2.page.compareTo(b.$2.page);
      }),
    );
  }
  return out;
}

/// The page itself, wherever in the comic it is now; null = it is gone or
/// its chapter is not on the phone.
Future<FoundPage?> openPageWho(Vault v, Node n, PageWho x) async {
  final all = [
    for (final c in chaptersOf(n))
      if (!c.away) c,
  ]..sort((a, b) => a.id == x.chapter ? -1 : (b.id == x.chapter ? 1 : 0));
  for (final c in all) {
    try {
      final z = await PageZip.open(sealed(v, c.att));
      final l = z.pages();
      final i = l.indexWhere((e) => pageKey(e) == x.key);
      if (i >= 0) return FoundPage(n, c, i, 1, await z.read(l[i]));
    } catch (_) {
      // A broken chapter: it may be in another.
    }
  }
  return null;
}
