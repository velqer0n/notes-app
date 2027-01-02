import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// One meaning of a word, with what shows its use.
class WordSense {
  final String text;
  final List<(String said, String means)> examples;
  const WordSense(this.text, [this.examples = const []]);
}

/// A word as a part of speech.
class WordKind {
  final String kind, sound;
  final List<WordSense> senses;
  const WordKind(this.kind, this.sound, this.senses);
}

class WordCard {
  final String word;

  /// What was asked about, when it is a form of [word]: «went» of «go».
  final String form;

  /// How common it is: 1 is the commonest, 0 is not known.
  final int rank;
  final List<WordKind> kinds;

  /// Has a card of its own and is a form of another word: «running» of «run».
  final String near;
  const WordCard(
    this.word,
    this.kinds, {
    this.form = '',
    this.rank = 0,
    this.near = '',
  });

  String get sound =>
      kinds.map((k) => k.sound).where((x) => x.isNotEmpty).firstOrNull ?? '';

  /// Said shortly: the first meanings of the first kinds.
  String get brief => {
    for (final k in kinds.take(2))
      for (final s in k.senses.take(1)) s.text,
  }.join('; ');

  (String, String)? get example {
    for (final k in kinds) {
      for (final s in k.senses) {
        if (s.examples.isNotEmpty) return s.examples.first;
      }
    }
    return null;
  }
}

/// An English–Russian dictionary in the app itself (Russian Wiktionary,
/// CC BY-SA 4.0): a line for a word, in the order of their bytes.
class WordBook {
  final Uint8List _b;
  WordBook(this._b);

  static WordBook? _here;
  static Future<WordBook>? _coming;

  static Future<WordBook> load() async {
    if (_here case final h?) return h;
    return _coming ??= () async {
      try {
        final d = await rootBundle.load('assets/dict/en.txt.gz');
        final z = Uint8List.sublistView(d);
        return _here = WordBook(
          await Isolate.run(() => Uint8List.fromList(gzip.decode(z))),
        );
      } finally {
        _coming = null;
      }
    }();
  }

  static int _compare(Uint8List a, int from, int to, Uint8List b) {
    final n = to - from;
    for (var i = 0; i < n && i < b.length; i++) {
      final d = a[from + i] - b[i];
      if (d != 0) return d;
    }
    return n - b.length;
  }

  List<String>? _line(String word) {
    final w = utf8.encode(word);
    var lo = 0, hi = _b.length;
    while (lo < hi) {
      var s = (lo + hi) >> 1;
      while (s > lo && _b[s - 1] != 10) {
        s--;
      }
      var e = s;
      while (e < hi && _b[e] != 10) {
        e++;
      }
      var k = s;
      while (k < e && _b[k] != 9) {
        k++;
      }
      final c = _compare(_b, s, k, w);
      if (c == 0) return utf8.decode(_b.sublist(s, e)).split('\t');
      if (c < 0) {
        lo = e + 1;
      } else {
        hi = s;
      }
    }
    return null;
  }

  static WordCard _card(List<String> l, [String form = '', String near = '']) =>
      WordCard(
        l[1].isEmpty ? l[0] : l[1],
        [
          for (final k in l.skip(4))
            if (k.split('\x1f') case [final kind, final sound, final senses])
              WordKind(kind, sound, [
                for (final s in senses.split('\x1e'))
                  () {
                    final p = s.split('\x1d');
                    return WordSense(p.first, [
                      for (final x in p.skip(1))
                        if (x.split('\x1c') case [final a, final b]) (a, b),
                    ]);
                  }(),
              ]),
        ],
        form: form,
        near: near,
        rank: int.parse(l[2]),
      );

  /// The commonest of the words [w] may be a form of: «stopped» is of «stop»
  /// and not of «stopp».
  List<String>? _base(String w, bool Function(List<String>) ok) {
    List<String>? best;
    int far(List<String> l) => l[2] == '0' ? 1 << 30 : int.parse(l[2]);
    for (final f in formsOf(w)) {
      final l = f.length > 1 ? _line(f) : null;
      if (l == null || l.length < 5 || !ok(l)) continue;
      if (best == null || far(l) < far(best)) best = l;
    }
    return best;
  }

  /// The card of [word], of its dictionary form if it has none of its own.
  WordCard? find(String word) {
    final w = word
        .trim()
        .toLowerCase()
        .replaceAll('’', "'")
        .replaceAll(RegExp(r'\s+'), ' ');
    if (w.isEmpty) return null;
    final own = _line(w);
    if (own != null && own[3].isNotEmpty) {
      // «left» is a word too, but «went» is only «go».
      final base = _line(own[3]);
      if (base != null && base.length > 4) {
        final a = _card(base, w);
        return own.length > 4
            ? WordCard(
                a.word,
                [...a.kinds, ..._card(own).kinds],
                form: w,
                rank: a.rank,
              )
            : a;
      }
    }
    if (own != null && own.length > 4) {
      final near = w.length > 5 && (w.endsWith('ing') || w.endsWith('ed'))
          ? _base(w, (l) => l[4].startsWith('гл.'))
          : null;
      return _card(own, '', near?.first ?? '');
    }
    if (_base(w, (_) => true) case final l?) {
      // «Called» is a verb before it is a call.
      final c = _card(l, w);
      final first = w.endsWith('ed') || w.endsWith('ing')
          ? 'гл.'
          : w.endsWith('er') || w.endsWith('est')
          ? 'прил.'
          : '';
      if (first.isEmpty) return c;
      return WordCard(
        c.word,
        [
          ...c.kinds.where((k) => k.kind == first),
          ...c.kinds.where((k) => k.kind != first),
        ],
        form: w,
        rank: c.rank,
      );
    }
    return null;
  }

  /// English words that mean the Russian [word], the nearest first.
  Future<List<(String, String)>> english(String word, {int most = 12}) {
    final b = _b, w = word.trim().toLowerCase();
    if (w.length < 2) return Future.value(const []);
    return Isolate.run(() => _meaning(b, w, most));
  }

  static final _mark = RegExp(r'^((и\s+)?[а-яё-]+\.\s*)+');

  static List<(String, String)> _meaning(Uint8List b, String w, int most) {
    final want = utf8.encode(w);
    final out = <(int, String, String)>[];
    var s = 0;
    while (s < b.length) {
      var e = s;
      var hit = false;
      while (e < b.length && b[e] != 10) {
        if (!hit && b[e] == want[0] && e + want.length <= b.length) {
          var i = 1;
          while (i < want.length && b[e + i] == want[i]) {
            i++;
          }
          hit = i == want.length;
        }
        e++;
      }
      if (hit) {
        final l = utf8.decode(b.sublist(s, e)).split('\t');
        final c = _card(l);
        var at = 0;
        (int, String)? best;
        for (final k in c.kinds) {
          for (final x in k.senses) {
            final own = x.text
                .toLowerCase()
                .replaceAll(RegExp(r'\([^)]*\)'), '')
                .split(RegExp('[,;]'))
                // «зоол. собака» is a dog all the same.
                .map((p) => p.trim().replaceFirst(_mark, ''))
                .toList()
                .indexOf(w);
            if (own >= 0) {
              // Its first meaning counts more than how common it is.
              final far = at * 3000 + own * 1500;
              if (best == null || far < best.$1) best = (far, x.text);
            }
            at++;
          }
        }
        if (best != null) {
          final common = c.rank == 0 ? 60000 : c.rank;
          out.add((best.$1 + common, c.word, best.$2));
        }
      }
      s = e + 1;
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final x in out.take(most)) (x.$2, x.$3)];
  }
}

/// What a form may have been made of: «houses», «tried», «running».
List<String> formsOf(String w) => [
  if (w.endsWith("'s") || w.endsWith("s'")) w.substring(0, w.length - 2),
  if (w.endsWith('ies') && w.length > 4) '${w.substring(0, w.length - 3)}y',
  if (w.endsWith('s') && w.length > 3) w.substring(0, w.length - 1),
  if (w.endsWith('es') && w.length > 4) w.substring(0, w.length - 2),
  for (final end in const ['ied', 'ier', 'iest', 'ily'])
    if (w.endsWith(end) && w.length > end.length + 1)
      '${w.substring(0, w.length - end.length)}y',
  for (final end in const ['ed', 'ing', 'er', 'est', 'ly'])
    if (w.endsWith(end) && w.length > end.length + 1) ...[
      w.substring(0, w.length - end.length),
      '${w.substring(0, w.length - end.length)}e',
      if (w.length > end.length + 2 &&
          w[w.length - end.length - 1] == w[w.length - end.length - 2])
        w.substring(0, w.length - end.length - 1),
    ],
];
