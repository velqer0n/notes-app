import 'package:flutter/foundation.dart';

import '../data/manga.dart';
import '../data/models.dart';
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
import '../data/vault.dart';
import 'comic_words.dart';

/// A phrase found on a page of a comic.
class ComicHit {
  final Node node;
  final Chapter chapter;

  /// The page, as in [wordsKey].
  final String key;
  final String said;
  const ComicHit(this.node, this.chapter, this.key, this.said);
}

typedef _Said = ({String key, String text, String low});

/// Looks for words in what was read off the pages and in translations. The
/// files are opened once, at the first search, and only in memory.
class ComicSearch extends ChangeNotifier {
  ComicSearch._(this._v);
  static final _of = Expando<ComicSearch>();
  static ComicSearch of(Vault v) => _of[v] ??= ComicSearch._(v);

  final Vault _v;
  final _files = <String, List<_Said>>{};
  bool loading = false;

  static String _low(String s) =>
      s.toLowerCase().replaceAll('ё', 'е').replaceAll(RegExp(r'\s+'), ' ');

  Iterable<(Node, Chapter)> get _all sync* {
    for (final n in _v.everyNote) {
      if (_v.isBehindLock(n)) continue;
      for (final c in chaptersOf(n)) {
        if (c.words.isNotEmpty) yield (n, c);
      }
    }
  }

  /// Opens what was not opened yet; tells when there is more to show.
  Future<void> load() async {
    if (loading) return;
    final need = [
      for (final (_, c) in _all)
        for (final l in c.words.entries)
          if (!_files.containsKey(l.value)) (c, l.key, l.value),
    ];
    if (need.isEmpty) return;
    loading = true;
    notifyListeners();
    final since = Stopwatch()..start();
    try {
      for (final (c, lang, id) in need) {
        if (_v.isDisposed) return;
        final w = await readWords(_v, c, lang);
        _files[id] = [
          for (final e in w?.pages.entries ?? const [].cast<Never>())
            for (final b in e.value)
              // The original stands beside its translation: both are found.
              for (final t in {b.out, b.text})
                if (t.trim().isNotEmpty)
                  (
                    key: e.key,
                    text: t.replaceAll(RegExp(r'\s+'), ' ').trim(),
                    low: _low(t),
                  ),
        ];
        if (since.elapsedMilliseconds > 300) {
          since.reset();
          notifyListeners();
        }
      }
    } finally {
      loading = false;
      if (!_v.isDisposed) notifyListeners();
    }
  }

  /// Not more than [most]; a page is named once.
  List<ComicHit> find(
    String query,
    bool Function(Node n) where, {
    int most = 60,
  }) {
    final q = _low(query).trim();
    if (q.length < 2) return const [];
    final out = <ComicHit>[];
    for (final (n, c) in _all) {
      // Read all the same: the ages shown may be changed at any time.
      if (_v.isAgeOut(n) || _v.ages.files.contains(c.att)) continue;
      if (!where(n)) continue;
      final pages = <String>{};
      for (final id in c.words.values) {
        for (final s in _files[id] ?? const <_Said>[]) {
          if (!s.low.contains(q) || !pages.add(s.key)) continue;
          out.add(ComicHit(n, c, s.key, s.text));
          if (out.length >= most) return out;
        }
      }
    }
    return out;
  }

  /// The number of the page [h] was found on; null: it is not there now.
  Future<int?> pageOf(ComicHit h) async {
    final z = await PageZip.open(sealed(_v, h.chapter.att));
    final i = z.pages().indexWhere((e) => wordsKey(e) == h.key);
    return i < 0 ? null : i;
  }
}
