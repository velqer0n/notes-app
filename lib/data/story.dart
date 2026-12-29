/// Stories: a note of many parts, read and written one part at a time.
///
/// The parts are the note's sections (so search, links, photos and export
/// know them already); what only a story has is kept in [Section.more]:
/// the volume, the word count, the writer's own notes, the word goal.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'models.dart';

bool isStory(Node n) =>
    n.type == NodeType.note && n.data['template'] == 'story';

extension StoryPart on Section {
  /// Id of the volume it is in ('' = none).
  String get vol => more['vol'] as String? ?? '';
  set vol(String v) => _put('vol', v.isEmpty ? null : v);

  /// Notes for the writer, never shown when reading.
  String get draft => more['draft'] as String? ?? '';
  set draft(String v) => _put('draft', v.trim().isEmpty ? null : v);

  /// How many words the writer wants here (0 = no goal).
  int get goal => (more['goal'] as num?)?.toInt() ?? 0;
  set goal(int v) => _put('goal', v <= 0 ? null : v);

  /// When its text was last changed.
  DateTime? get edited => switch (more['at']) {
    final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
    _ => null,
  };

  int get words => (more['words'] as int?) ?? countWords(text);

  bool get isBlank => text.trim().isEmpty && images.isEmpty;

  /// Takes new content and remembers its size and the day.
  void write(List<Block> content, DateTime now) {
    blocks = content;
    more['words'] = countWords(text);
    more['at'] = now.millisecondsSinceEpoch;
  }

  void _put(String k, Object? v) => v == null ? more.remove(k) : more[k] = v;
}

/// Kept from elsewhere to read, or written here.
const ownKind = 'Свой';
bool isOwnStory(Node n) => n.str('kind') == ownKind;

/// Whether there is something to read.
bool hasText(Node n) => n.sections.any((s) => !s.isBlank);

String partName(int index, Section s) =>
    s.title.trim().isEmpty ? 'Часть ${index + 1}' : s.title.trim();

final _letterRe = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _letters = <int, bool>{};

/// A letter or a digit of any alphabet; the usual ones without a pattern.
bool _isLetter(int c) {
  if (c < 0x80) {
    return c >= 0x61 && c <= 0x7A ||
        c >= 0x41 && c <= 0x5A ||
        c >= 0x30 && c <= 0x39;
  }
  if (c >= 0x400 && c <= 0x481) return true;
  if (c >= 0x2000 && c <= 0x206F) return false;
  return _letters[c] ??= _letterRe.hasMatch(String.fromCharCode(c));
}

/// Words, «кто-то» and «it's» being one each. By letters, not by a pattern:
/// that took seconds in a book of a thousand pages.
int countWords(String s) {
  var n = 0;
  var inside = false;
  // A hyphen or an apostrophe right after a word: may join the next one.
  var joined = false;
  for (var i = 0; i < s.length; i++) {
    var c = s.codeUnitAt(i);
    if (c >= 0xD800 && c < 0xDC00 && i + 1 < s.length) {
      final d = s.codeUnitAt(i + 1);
      if (d >= 0xDC00 && d < 0xE000) {
        c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
        i++;
      }
    }
    if (_isLetter(c)) {
      if (!inside && !joined) n++;
      inside = true;
      joined = false;
    } else {
      joined = inside && (c == 0x2D || c == 0x27 || c == 0x2019);
      inside = false;
    }
  }
  return n;
}

/// Words a minute, reading calmly.
const readingSpeed = 180;

/// «6 мин», «2 ч 10 мин».
String readingTime(num words) {
  final m = math.max(1, (words / readingSpeed).round());
  if (m < 60) return '$m мин';
  return m % 60 == 0 ? '${m ~/ 60} ч' : '${m ~/ 60} ч ${m % 60} мин';
}

/// «слово», «слова» or «слов» for [n].
String manyWord(int n, String one, String few, String many) {
  final t = n % 100;
  if (t >= 11 && t <= 14) return many;
  return switch (n % 10) {
    1 => one,
    2 || 3 || 4 => few,
    _ => many,
  };
}

String _digits(int n) => '$n'.replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (m) => '${m.group(1)}\u00a0',
);

String wordsLabel(int n) =>
    '${_digits(n)} ${manyWord(n, 'слово', 'слова', 'слов')}';
String partsLabel(int n) => '$n ${manyWord(n, 'часть', 'части', 'частей')}';

// ---- volumes ----

class Volume {
  final String id;
  String name;
  bool folded;
  Volume({String? id, required this.name, this.folded = false})
    : id = id ?? newId();
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (folded) 'folded': true,
  };
}

List<Volume> volumesOf(Node n) => [
  for (final v in (n.data['vols'] as List?) ?? const [])
    if (v is Map && v['id'] is String)
      Volume(
        id: v['id'] as String,
        name: '${v['name'] ?? ''}',
        folded: v['folded'] == true,
      ),
];

void setVolumes(Node n, List<Volume> list) => list.isEmpty
    ? n.data.remove('vols')
    : n.data['vols'] = [for (final v in list) v.toJson()];

/// The parts in reading order: those of no volume first, then volume by
/// volume. They are stored in this order.
List<Section> storyParts(Node n) {
  final all = n.sections;
  final vols = volumesOf(n);
  final known = {for (final v in vols) v.id};
  return [
    for (final s in all)
      if (!known.contains(s.vol)) s..vol = '',
    for (final v in vols)
      for (final s in all)
        if (s.vol == v.id) s,
  ];
}

// ---- text ----

/// A stretch of a paragraph that looks the same.
class Run {
  final String text;
  final bool bold;
  final bool italic;

  /// Title of the note it links to (`[[Name]]`).
  final String? link;
  const Run(this.text, {this.bold = false, this.italic = false, this.link});
}

final _markup = RegExp(
  r'\[\[([^\[\]\n]{1,120})\]\]'
  r'|(?<![\p{L}\p{N}*])\*\*\*(\S(?:[^\n]*?\S)?)\*\*\*(?![\p{L}\p{N}*])'
  r'|(?<![\p{L}\p{N}*])\*\*(\S(?:[^\n]*?\S)?)\*\*(?![\p{L}\p{N}*])'
  r'|(?<![\p{L}\p{N}*])\*([^\s*](?:[^\n*]*?[^\s*])?)\*(?![\p{L}\p{N}*])',
  unicode: true,
);

/// `*italic*`, `**bold**` and `[[links]]` of one line.
List<Run> parseRuns(String line, {bool bold = false, bool italic = false}) {
  // Most lines have no marks: looking for them took seconds in a big book.
  if (!line.contains('*') && !line.contains('[[')) {
    return [if (line.isNotEmpty) Run(line, bold: bold, italic: italic)];
  }
  final out = <Run>[];
  var at = 0;
  void plain(int to) {
    if (to > at) {
      out.add(Run(line.substring(at, to), bold: bold, italic: italic));
    }
  }

  for (final m in _markup.allMatches(line)) {
    plain(m.start);
    if (m[1] != null) {
      final name = m[1]!.trim();
      out.add(Run(name, bold: bold, italic: italic, link: name));
    } else {
      out.addAll(
        parseRuns(
          m[2] ?? m[3] ?? m[4]!,
          bold: bold || m[4] == null,
          italic: italic || m[3] == null,
        ),
      );
    }
    at = m.end;
  }
  plain(line.length);
  return out;
}

/// The text without the marks: as it is read.
/// Enough of [s] for a few lines of it: laid out for five of them, a whole
/// book held the screen all the same.
String beginningOf(String s, [int most = 2000]) {
  if (s.length <= most) return s;
  final end = s.lastIndexOf(RegExp(r'\s'), most);
  return s.substring(0, end > 0 ? end : most);
}

String plainText(String s) =>
    s.split('\n').map((l) => parseRuns(l).map((r) => r.text).join()).join('\n');

enum ItemKind { heading, text, scene, image, end }

/// One thing on the page: a paragraph, a picture, a break between scenes,
/// the part's name before them and the way on after them.
class StoryItem {
  final ItemKind kind;

  /// Which part, by its place among the parts.
  final int part;

  /// Its place in the part, as [Place] counts (-1: not of the text).
  final int index;
  final List<Run> runs;
  final String text;

  /// An empty line stands before it.
  final bool gap;
  final Block? image;
  StoryItem(
    this.kind, {
    required this.part,
    this.index = -1,
    this.runs = const [],
    this.gap = false,
    this.image,
  }) : text = runs.map((r) => r.text).join();

  int get size => kind == ItemKind.text ? text.length + 1 : 1;
}

final _sceneRe = RegExp(r'^(?:[*＊⁂•~]\s*){3,}$|^[-—–_=]{3,}$|^⁂$');
bool isSceneBreak(String line) => _sceneRe.hasMatch(line.trim());

/// What part [s] shows, in order.
List<StoryItem> storyItems(Section s, int part) {
  final out = <StoryItem>[];
  void lines(String text) {
    var gap = false;
    for (final raw in text.split('\n')) {
      final l = raw.trim();
      if (l.isEmpty) {
        gap = out.isNotEmpty;
        continue;
      }
      final scene = isSceneBreak(l);
      out.add(
        StoryItem(
          scene ? ItemKind.scene : ItemKind.text,
          part: part,
          index: out.length,
          runs: scene ? const [] : parseRuns(l),
          gap: gap,
        ),
      );
      gap = false;
    }
  }

  for (final b in s.blocks) {
    switch (b.kind) {
      case BlockKind.text:
        lines(b.text);
      case BlockKind.toggle:
        lines('${b.ref}\n${b.text}');
      case BlockKind.checks ||
          BlockKind.table ||
          BlockKind.quote ||
          BlockKind.line ||
          BlockKind.media:
        lines(b.words);
      case BlockKind.image:
        out.add(
          StoryItem(ItemKind.image, part: part, index: out.length, image: b),
        );
    }
  }
  return out;
}

// ---- one text for writing ----

/// A part as one editable text: a picture is a single private-use letter
/// on a line of its own, [pics] says which.
class PartText {
  String text;
  final Map<String, Block> pics;
  PartText(this.text, this.pics);

  static const _first = 0xE000;
  static bool isPic(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= _first && c < 0xF900;
  }

  static bool hasPic(String s) => s.split('').any(isPic);

  /// A letter for one more picture.
  String add(Block b) {
    var c = _first;
    while (pics.containsKey(String.fromCharCode(c))) {
      c++;
    }
    final ch = String.fromCharCode(c);
    pics[ch] = b;
    return ch;
  }

  factory PartText.of(Section s) {
    final t = PartText('', {});
    t.text = [
      for (final b in s.blocks)
        switch (b.kind) {
          BlockKind.text => b.text,
          BlockKind.toggle => '${b.ref}\n${b.text}',
          BlockKind.image => t.add(b),
          _ => b.words,
        },
    ].join('\n');
    return t;
  }

  List<Block> toBlocks([String? from]) {
    final src = from ?? text;
    final out = <Block>[];
    final used = <String>{};
    var at = 0;
    void words(int to) {
      var piece = src.substring(at, to);
      if (at > 0 && piece.startsWith('\n')) piece = piece.substring(1);
      if (to < src.length && piece.endsWith('\n')) {
        piece = piece.substring(0, piece.length - 1);
      }
      if (piece.isNotEmpty) out.add(Block(text: piece));
    }

    for (var i = 0; i < src.length; i++) {
      final ch = src[i];
      if (!isPic(ch)) continue;
      words(i);
      at = i + 1;
      final b = pics[ch];
      // Pasted twice: a picture stands in a part once.
      if (b != null && used.add(ch)) out.add(b);
    }
    words(src.length);
    return out.isEmpty ? [Block()] : out;
  }

  /// Where item [index] (as [storyItems] counts) begins.
  int offsetOf(int index) {
    var n = 0;
    var at = 0;
    for (final l in text.split('\n')) {
      if (l.trim().isNotEmpty) {
        if (n == index) return at;
        n++;
      }
      at += l.length + 1;
    }
    return text.length;
  }

  /// The item the letter at [offset] belongs to.
  int indexAt(int offset) {
    final before = text.substring(0, offset.clamp(0, text.length));
    final n = before.split('\n').where((l) => l.trim().isNotEmpty).length;
    return math.max(0, before.trim().isEmpty ? 0 : n - 1);
  }
}

// ---- places, bookmarks, highlights ----

String _start(String s) => s.length <= 60 ? s : s.substring(0, 60);

/// Where the reader is: a paragraph (found again by its first words when
/// the text was changed) and how far down in it.
class Place {
  final String part;
  final int index;
  final double into;
  final String quote;
  const Place(this.part, this.index, {this.into = 0, this.quote = ''});

  factory Place.at(String part, StoryItem i, [double into = 0]) =>
      Place(part, i.index, into: into, quote: _start(i.text));

  Map<String, dynamic> toJson() => {
    'c': part,
    'p': index,
    if (into > 0) 'f': double.parse(into.toStringAsFixed(3)),
    if (quote.isNotEmpty) 'q': quote,
  };

  static Place? fromJson(Object? j) => j is Map && j['c'] is String
      ? Place(
          j['c'] as String,
          (j['p'] as num?)?.toInt() ?? 0,
          into: (j['f'] as num?)?.toDouble() ?? 0,
          quote: j['q'] as String? ?? '',
        )
      : null;

  /// The item meant, among [items] of its part (0 when there are none).
  int find(List<StoryItem> items) {
    if (items.isEmpty) return 0;
    final near = index.clamp(0, items.length - 1);
    if (quote.isEmpty) return near;
    return _nearest(items, near, (t) => t.startsWith(quote)) ?? near;
  }
}

int? _nearest(List<StoryItem> items, int from, bool Function(String) ok) {
  for (var d = 0; d < items.length; d++) {
    for (final i in {from - d, from + d}) {
      if (i >= 0 && i < items.length && ok(items[i].text)) return i;
    }
  }
  return null;
}

const markColors = [0xFFFFD54F, 0xFF81C784, 0xFF64B5F6, 0xFFF48FB1];

/// A colour of highlighting and what it is for («смешное»), '' = not said.
typedef MarkKind = ({int color, String name});

const markKindsKey = 'mark.kinds';

/// The colours offered, for all books: the first four until changed.
List<MarkKind> markKindsOf(Object? kept) => [
  if (kept is! List)
    for (final c in markColors) (color: c, name: '')
  else
    for (final k in kept)
      if (k is Map && k['c'] is int)
        (color: k['c'] as int, name: '${k['n'] ?? ''}'),
];
Object markKindsJson(List<MarkKind> list) => [
  for (final k in list) {'c': k.color, if (k.name.isNotEmpty) 'n': k.name},
];

/// A bookmark, or a highlighted phrase with a note.
class StoryMark {
  final String id;
  String part;
  int index;

  /// Highlight: the phrase; bookmark: how the paragraph begins.
  String quote;

  /// Null = a bookmark.
  int? color;
  String note;
  final DateTime at;
  StoryMark({
    String? id,
    required this.part,
    required this.index,
    required this.quote,
    this.color,
    this.note = '',
    required this.at,
  }) : id = id ?? newId();

  bool get isBookmark => color == null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'c': part,
    'p': index,
    'q': quote,
    'color': ?color,
    if (note.isNotEmpty) 'note': note,
    'at': at.millisecondsSinceEpoch,
  };

  /// The item it is in and where its phrase begins there; null when that
  /// text is gone.
  (int, int)? find(List<StoryItem> items) {
    if (items.isEmpty) return null;
    final near = index.clamp(0, items.length - 1);
    if (quote.isEmpty) return isBookmark ? (near, 0) : null;
    final i = _nearest(
      items,
      near,
      (t) => isBookmark ? t.startsWith(quote) : t.contains(quote),
    );
    return i == null ? null : (i, math.max(0, items[i].text.indexOf(quote)));
  }
}

List<StoryMark> marksOf(Node n) => [
  for (final m in (n.data['marks'] as List?) ?? const [])
    if (m is Map && m['c'] is String)
      StoryMark(
        id: m['id'] as String?,
        part: m['c'] as String,
        index: (m['p'] as num?)?.toInt() ?? 0,
        quote: m['q'] as String? ?? '',
        color: (m['color'] as num?)?.toInt(),
        note: m['note'] as String? ?? '',
        at: DateTime.fromMillisecondsSinceEpoch((m['at'] as int?) ?? 0),
      ),
];

void setMarks(Node n, List<StoryMark> list) => list.isEmpty
    ? n.data.remove('marks')
    : n.data['marks'] = [for (final m in list) m.toJson()];

// ---- what is read ----

Map<String, dynamic> _reading(Node n) => {
  ...?(n.data['reading'] as Map?)?.cast<String, dynamic>(),
};

Place? placeOf(Node n) => Place.fromJson(_reading(n)['at']);
void setPlace(Node n, Place p) =>
    n.data['reading'] = _reading(n)..['at'] = p.toJson();

/// When it was open last.
void setSeen(Node n, DateTime at) =>
    n.data['reading'] = _reading(n)..['seen'] = at.millisecondsSinceEpoch;
int daysAway(Node n, DateTime now) => switch (_reading(n)['seen']) {
  final int t => now.difference(DateTime.fromMillisecondsSinceEpoch(t)).inDays,
  _ => 0,
};

Set<String> readParts(Node n) =>
    ((_reading(n)['done'] as List?) ?? const []).whereType<String>().toSet();
void setRead(Node n, String part, bool read) {
  final done = readParts(n);
  if (read ? !done.add(part) : !done.remove(part)) return;
  n.data['reading'] = _reading(n)..['done'] = done.toList();
}

// ---- changing the parts ----

/// Cuts part [id] in two before item [index]; [before] and [after] are the
/// two contents. Bookmarks and the reading place go with their text.
Section splitPart(
  Node n,
  String id, {
  required int index,
  required List<Block> before,
  required List<Block> after,
  required DateTime now,
}) {
  final parts = storyParts(n);
  final i = parts.indexWhere((s) => s.id == id);
  final old = parts[i]..write(before, now);
  final fresh = Section()
    ..vol = old.vol
    ..write(after, now);
  parts.insert(i + 1, fresh);
  n.sections = parts;
  _moved(
    n,
    (part, at) => part == id && at >= index ? (fresh.id, at - index) : null,
  );
  return fresh;
}

/// Joins part [id] with the one after it; false when it is the last.
bool joinNext(Node n, String id, DateTime now) {
  final parts = storyParts(n);
  final i = parts.indexWhere((s) => s.id == id);
  if (i < 0 || i + 1 >= parts.length) return false;
  final a = parts[i];
  final b = parts.removeAt(i + 1);
  final shift = storyItems(a, 0).length;
  a.write([
    for (final x in [...a.blocks, ...b.blocks])
      if (x.kind != BlockKind.text || x.text.trim().isNotEmpty) x,
  ], now);
  a.draft = [a.draft, b.draft].where((d) => d.trim().isNotEmpty).join('\n\n');
  n.sections = parts;
  _moved(n, (part, at) => part == b.id ? (a.id, at + shift) : null);
  setRead(n, b.id, false);
  return true;
}

void _moved(Node n, (String, int)? Function(String part, int index) to) {
  final marks = marksOf(n);
  for (final m in marks) {
    if (to(m.part, m.index) case (final p, final i)) {
      m
        ..part = p
        ..index = i;
    }
  }
  setMarks(n, marks);
  final at = placeOf(n);
  if (at == null) return;
  if (to(at.part, at.index) case (final p, final i)) {
    setPlace(n, Place(p, i, into: at.into, quote: at.quote));
  }
}

/// Parts taken out wait here with the day, until the trash is due.
List<(Section, DateTime)> removedParts(Node n) => [
  for (final j in (n.data['cutParts'] as List?) ?? const [])
    if (j is Map)
      (
        Section.fromJson({...j}.cast<String, dynamic>()..remove('cutAt')),
        DateTime.fromMillisecondsSinceEpoch((j['cutAt'] as int?) ?? 0),
      ),
];

/// Between which parts each one taken out stood: (before it, after it).
Map<String, (String, String)> _removedFrom(Node n) => {
  for (final j in (n.data['cutParts'] as List?) ?? const [])
    if (j is Map && j['cutPrev'] is String)
      '${j['id']}': ('${j['cutPrev']}', '${j['cutNext']}'),
};

void _setRemoved(
  Node n,
  List<(Section, DateTime)> list, [
  Map<String, (String, String)> more = const {},
]) {
  final from = {..._removedFrom(n), ...more};
  if (list.isEmpty) {
    n.data.remove('cutParts');
    return;
  }
  n.data['cutParts'] = [
    for (final (s, at) in list)
      {
        ...s.toJson(),
        'cutAt': at.millisecondsSinceEpoch,
        if (from[s.id] case (final prev, final next)) ...{
          'cutPrev': prev,
          'cutNext': next,
        },
      },
  ];
}

void removePart(Node n, String id, DateTime now, {int keepDays = 30}) {
  final parts = storyParts(n);
  final s = parts.where((s) => s.id == id).firstOrNull;
  if (s == null) return;
  // An empty one is not worth keeping.
  final keep = !s.isBlank || s.draft.isNotEmpty;
  final i = parts.indexOf(s);
  _setRemoved(
    n,
    [
      if (keep) (s, now),
      for (final r in removedParts(n))
        if (keepDays <= 0 || now.difference(r.$2).inDays < keepDays) r,
    ],
    {
      s.id: (
        i > 0 ? parts[i - 1].id : '',
        i + 1 < parts.length ? parts[i + 1].id : '',
      ),
    },
  );
  n.sections = parts..remove(s);
}

void restorePart(Node n, String id) {
  final gone = removedParts(n);
  final at = gone.indexWhere((r) => r.$1.id == id);
  if (at < 0) return;
  final s = gone.removeAt(at).$1;
  final from = _removedFrom(n);
  final (prev, next) = from[id] ?? ('', '');
  // Its neighbours still taken out will stand by it again.
  _setRemoved(n, gone, {
    if (from[prev] case (final p, _)) prev: (p, id),
    if (from[next] case (_, final x)) next: (id, x),
  });
  // Where it stood, if a neighbour is still there; else at the end.
  final parts = storyParts(n);
  final b = parts.indexWhere((p) => p.id == next);
  final a = parts.indexWhere((p) => p.id == prev);
  parts.insert(
    b >= 0
        ? b
        : a >= 0
        ? a + 1
        : parts.length,
    s,
  );
  n.sections = parts;
  n.sections = storyParts(n);
}

// ---- text from outside ----

/// A piece of a long text that begins with a heading.
class FoundPart {
  final String title;
  final String text;

  /// The heading's line as it stood (goes back when it was no heading).
  final String line;

  /// Name of the volume that begins here.
  final String volume;
  const FoundPart(this.title, this.text, {this.line = '', this.volume = ''});
}

final _num =
    r'(?:\d{1,4}|[IVXLCМХ]{1,7}|перв\w*|втор\w*|трет\w*|четв[её]рт\w*|пят\w*|'
            r'шест\w*|седьм\w*|восьм\w*|девят\w*|десят\w*|одиннадцат\w*|'
            r'двенадцат\w*|тринадцат\w*|четырнадцат\w*|пятнадцат\w*)'
        .replaceAll(r'\w', '[а-яё]');
final _headRe = RegExp(
  '^(?:(?:глава|часть|серия|эпизод|chapter|part)\\s+(?:№\\s*)?$_num'
  r'(?=$|[\s.,:;—–-])[^!?…]*$'
  r'|(?:пролог|эпилог|интерлюдия|экстра|послесловие|предисловие|'
  r'prologue|epilogue)(?=$|\s*[.:—–-]|\s+\d).*$)',
  caseSensitive: false,
);
final _volRe = RegExp(
  '^(?:том|книга|арка|volume|book)\\s+$_num'
  r'(?=$|[\s.,:;—–-])[^!?…]*$',
  caseSensitive: false,
);
final _hashRe = RegExp(r'^(#{1,6})\s+(\S.*)$');

/// Whether a line reads as the name of a part or a volume.
bool isPartHeading(String line) {
  final l = line.replaceAll('*', '').trim();
  return l.length <= 90 && (_headRe.hasMatch(l) || _volRe.hasMatch(l));
}

/// The name of the whole story standing over its text as «# Название», and the
/// text without it; null when the first heading is but one of the parts.
(String, String)? liftName(String text) {
  final lines = text.replaceAll('\r\n', '\n').split(RegExp('[\r\n]'));
  final at = lines.indexWhere((l) => l.trim().isNotEmpty);
  if (at < 0) return null;
  final m = _hashRe.firstMatch(lines[at].trim());
  final name = (m?[2] ?? '').replaceAll('*', '').trim();
  if (name.isEmpty || name.length > 90 || isPartHeading(name)) return null;
  final level = m![1]!.length;
  final rest = lines.skip(at + 1).toList();
  int levelOf(String l) => _hashRe.firstMatch(l.trim())?[1]!.length ?? 0;
  final next = rest.where((l) => l.trim().isNotEmpty).firstOrNull;
  if (next == null) return null;
  // Another of the same rank: they are parts, unless this one is only a line
  // over the next («# Название», «# Глава 1»).
  if (rest.any((l) => levelOf(l) > 0 && levelOf(l) <= level) &&
      levelOf(next) != level) {
    return null;
  }
  return (name, rest.join('\n').trim());
}

final _contentsRe = RegExp(
  r'^(?:содержание|оглавление|(?:table of )?contents)[:.]?$',
  caseSensitive: false,
);

/// [text] without the list of its own chapters (three or more names in a row
/// with nothing under them, each of which stands over a text elsewhere): cut
/// at its headings it would give as many empty parts. Whether there was one.
(String, bool) dropContents(String text) {
  final lines = text.split('\n');
  String bare(String l) =>
      (_hashRe.firstMatch(l.trim())?[2] ?? l).replaceAll('*', '').trim();
  String plain(String s) => s
      .toLowerCase()
      // «Глава 2 ..... 14»: the page it is on.
      .replaceFirst(RegExp(r'(?:\s*[.…·_]){2,}\s*\d+$'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
  // Lines with words: where they stand, their names, whether they are heads.
  final at = <int>[];
  final names = <String>[];
  final heads = <bool>[];
  for (final (i, l) in lines.indexed) {
    if (l.trim().isEmpty) continue;
    final b = bare(l);
    at.add(i);
    names.add(b.length > 90 ? '' : plain(b));
    heads.add(
      b.length <= 90 && (_hashRe.hasMatch(l.trim()) || isPartHeading(b)),
    );
  }
  // Names over a text: right over it, or with one more heading between.
  final over = <String, List<int>>{};
  final volumes = <String, int>{};
  for (var i = 0; i < at.length; i++) {
    if (!heads[i]) continue;
    if (_volRe.hasMatch(bare(lines[at[i]]))) {
      volumes.update(names[i], (n) => n + 1, ifAbsent: () => 1);
    }
    var k = i + 1;
    while (k < at.length && k < i + 3 && heads[k]) {
      k++;
    }
    if (k < at.length && !heads[k]) (over[names[i]] ??= []).add(i);
  }
  bool elsewhere(int i) {
    final n = names[i];
    if (n.isEmpty) return false;
    if (over[n]?.any((x) => x != i) ?? false) return true;
    if (!heads[i]) return false;
    if ((volumes[n] ?? 0) > 1) return true;
    // «Глава 1» for «Глава 1. Встреча», «Глава 1 … 12» for «Глава 1».
    return over.entries.any(
      (e) =>
          (e.key.startsWith('$n ') || n.startsWith('${e.key} ')) &&
          e.value.any((x) => x != i),
    );
  }

  final out = <int>{};
  for (var i = 0; i < at.length; i++) {
    if (!elsewhere(i)) continue;
    var last = i;
    var known = 1;
    var end = i + 1;
    final had = {names[i]};
    for (; end < at.length; end++) {
      // A volume named again: the book itself begins.
      if (!had.add(names[end]) && volumes.containsKey(names[end])) break;
      if (elsewhere(end)) {
        last = end;
        known++;
      } else if (!heads[end]) {
        break;
      }
    }
    if (known >= 3 && known >= (last - i + 1) * 0.8) {
      final from = i > 0 && _contentsRe.hasMatch(bare(lines[at[i - 1]]))
          ? i - 1
          : i;
      out.addAll([for (var k = from; k <= last; k++) at[k]]);
    }
    i = end - 1;
  }
  if (out.isEmpty) return (text, false);
  final rest = [
    for (final (i, l) in lines.indexed)
      if (!out.contains(i)) l,
  ];
  return (squeeze(rest.join('\n')).$1.trim(), true);
}

/// Cuts a long text at its headings («Глава 1», «Часть 2», «Пролог»,
/// «# Название»). Text before the first heading is a part of its own; a heading
/// with nothing under it but lesser ones is a volume.
List<FoundPart> findParts(String text) {
  final out = <FoundPart>[];
  var title = '';
  var line = '';
  var volume = '';
  var pendingVolume = '';
  var level = 0;
  final body = <String>[];
  void close() {
    final t = body.join('\n').trim();
    if (t.isNotEmpty || line.isNotEmpty) {
      out.add(FoundPart(title, t, line: line, volume: volume));
    }
    body.clear();
  }

  // The heading just read turns out to be the name of a volume.
  void toVolume() {
    pendingVolume = [volume, title].where((t) => t.isNotEmpty).join('. ');
    title = line = volume = '';
    body.clear();
  }

  bool bareHash() =>
      level > 0 &&
      line.isNotEmpty &&
      !isPartHeading(title) &&
      body.every((l) => l.trim().isEmpty);

  for (final raw in text.replaceAll('\r\n', '\n').split(RegExp('[\r\n]'))) {
    final l = raw.trim();
    final hash = _hashRe.firstMatch(l);
    final bare = (hash?.group(2) ?? l).replaceAll('*', '').trim();
    if (bare.isEmpty || bare.length > 90) {
      body.add(raw.trimRight());
      continue;
    }
    if (_volRe.hasMatch(bare)) {
      if (bareHash()) toVolume();
      close();
      title = line = volume = '';
      pendingVolume = pendingVolume.isEmpty ? bare : '$pendingVolume. $bare';
      continue;
    }
    if (hash != null || _headRe.hasMatch(bare)) {
      final now = hash?[1]!.length ?? 0;
      if (bareHash() && (now > level || _headRe.hasMatch(bare))) toVolume();
      close();
      level = now;
      title = bare;
      line = raw.trim();
      volume = pendingVolume;
      pendingVolume = '';
      continue;
    }
    if (pendingVolume.isNotEmpty) {
      volume = pendingVolume;
      pendingVolume = '';
    }
    body.add(raw.trimRight());
  }
  close();
  return out;
}

/// [found] with the parts not in [keep] put back into the one before.
List<FoundPart> joinUnticked(List<FoundPart> found, Set<int> keep) {
  final out = <FoundPart>[];
  for (final (i, p) in found.indexed) {
    if (i == 0 || keep.contains(i)) {
      out.add(p);
      continue;
    }
    final a = out.removeLast();
    out.add(
      FoundPart(
        a.title,
        [a.text, p.line, p.text].where((t) => t.isNotEmpty).join('\n\n'),
        line: a.line,
        volume: a.volume,
      ),
    );
  }
  return out;
}

/// Adds [found] after the parts of [n], with their volumes.
/// [pics] = the pictures standing in the texts as single letters
/// ([PartText.isPic]).
void addParts(
  Node n,
  List<FoundPart> found,
  DateTime now, {
  Map<String, Block> pics = const {},
}) {
  final parts = storyParts(n);
  final vols = volumesOf(n);
  // Without volumes of their own they go on from the last part.
  var vol = parts.isEmpty ? '' : parts.last.vol;
  for (final f in found) {
    if (f.volume.isNotEmpty) {
      final v = Volume(name: f.volume);
      vols.add(v);
      vol = v.id;
    }
    parts.add(
      Section(title: f.title)
        ..vol = vol
        ..write(PartText(f.text, pics).toBlocks(), now),
    );
  }
  setVolumes(n, vols);
  n.sections = parts;
}

/// Cuts part [id] of [n] into [found] (made of its own text): the first
/// stays that part, the others follow it. Bookmarks go with their words.
void splitFound(Node n, String id, List<FoundPart> found, DateTime now) {
  if (found.isEmpty) return;
  final parts = storyParts(n);
  final vols = volumesOf(n);
  final i = parts.indexWhere((s) => s.id == id);
  if (i < 0) return;
  final old = parts[i];
  final pics = PartText.of(old).pics;
  final made = <Section>[];
  // Where each begins, in paragraphs of the old text.
  final from = <int>[];
  var at = 0;
  var vol = old.vol;
  var volAt = vols.indexWhere((v) => v.id == vol) + 1;
  for (final (k, f) in found.indexed) {
    if (f.volume.isNotEmpty) {
      final v = Volume(name: f.volume);
      vols.insert(volAt++, v);
      vol = v.id;
      at++;
    }
    if (f.line.isNotEmpty) at++;
    from.add(at);
    final s = k == 0 ? old : Section();
    if (k > 0 || f.title.isNotEmpty) s.title = f.title;
    s
      ..vol = vol
      ..write(PartText(f.text, pics).toBlocks(), now);
    at += storyItems(s, 0).length;
    made.add(s);
  }
  parts.replaceRange(i, i + 1, made);
  setVolumes(n, vols);
  n.sections = parts;
  _moved(n, (part, index) {
    if (part != id) return null;
    final k = from.lastIndexWhere((x) => x <= index);
    return k < 0 ? (id, 0) : (made[k].id, index - from[k]);
  });
}

const _cp1251 =
    'ЂЃ‚ѓ„…†‡€‰Љ‹ЊЌЋЏђ‘’“”•–—\u0098™љ›њќћџ\u00a0ЎўЈ¤Ґ¦§Ё©Є«¬\u00ad®Ї°±Ііґµ¶·ё№є»јЅѕї';

/// A text file's bytes as text: UTF-8, UTF-16, else Windows-1251.
String decodeTextFile(Uint8List b) {
  if (b.length >= 2 &&
      ((b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF))) {
    final little = b[0] == 0xFF;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2)
        little ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1],
    ]);
  }
  try {
    final s = utf8.decode(b);
    return s.startsWith('\uFEFF') ? s.substring(1) : s;
  } on FormatException {
    return String.fromCharCodes([
      for (final c in b)
        c < 0x80
            ? c
            : c < 0xC0
            ? _cp1251.codeUnitAt(c - 0x80)
            : 0x410 + c - 0xC0,
    ]);
  }
}

/// [n] as it goes to a file: parts named and numbered, no `*marks*`;
/// [only] = just that part.
Node storyForExport(Node n, {String? only}) {
  final out = n.clone();
  final names = {for (final v in volumesOf(n)) v.id: v.name};
  final parts = storyParts(out);
  // A story of one unnamed part is just the text: no «Часть 1».
  final single = parts.length == 1;
  var vol = '';
  for (final (i, s) in parts.indexed) {
    final name = single ? s.title.trim() : partName(i, s);
    final head = s.vol != vol && names[s.vol] != null && only == null;
    vol = s.vol;
    s.title = head ? '${names[vol]}\n$name' : name;
    s.blocks = [
      for (final b in s.blocks)
        if (b.kind == BlockKind.image)
          b
        else
          switch (b.kind) {
            BlockKind.text || BlockKind.toggle => Block(
              kind: b.kind,
              ref: b.ref,
              text: plainText(b.text),
            ),
            _ => Block(text: plainText(b.words)),
          },
    ];
  }
  out.sections = [
    for (final s in parts)
      if (only == null || s.id == only) s,
  ];
  return out;
}

/// The story (or one part of it) as a text to read or paste elsewhere:
/// names, parts, nothing of the note around it.
String storyText(Node n, {String? only}) {
  final out = storyForExport(n, only: only);
  final about = plainText(n.text).trim();
  return [
    if (only == null) n.displayTitle,
    if (only == null && about.isNotEmpty) about,
    for (final s in out.sections)
      [s.title, s.text.trim()].where((t) => t.isNotEmpty).join('\n\n'),
  ].join('\n\n\n');
}

/// Blank lines more than one in a row, in the story's parts.
int extraBlanks(Node n) => n.sections.fold(
  0,
  (a, s) =>
      a +
      s.blocks.fold(
        0,
        (x, b) => x + (b.kind == BlockKind.text ? squeeze(b.text).$2 : 0),
      ),
);

/// Leaves one blank line at most between paragraphs. Paragraphs keep their
/// places, so bookmarks and highlights do too.
void dropExtraBlanks(Node n) {
  final parts = storyParts(n);
  for (final s in parts) {
    final blocks = [
      for (final b in s.blocks)
        if (b.kind == BlockKind.text) b..text = squeeze(b.text).$1 else b,
    ];
    s.blocks = blocks;
  }
  n.sections = parts;
}

final _blanks = RegExp(r'\n(?:[^\S\n]*\n){2,}');

/// [text] with single blank lines, and how many were taken out.
(String, int) squeeze(String text) {
  var out = 0;
  final t = text.replaceAllMapped(_blanks, (m) {
    out += '\n'.allMatches(m[0]!).length - 2;
    return '\n\n';
  });
  return (t, out);
}

// ---- finding ----

class StoryHit {
  final int part;
  final int index;
  final int start;
  final int length;
  final String text;
  const StoryHit(this.part, this.index, this.start, this.length, this.text);
}

/// Where [query] stands in the parts (case and ё do not matter).
List<StoryHit> findInStory(
  List<Section> parts,
  String query, {
  int limit = 200,
}) {
  String norm(String s) => s.toLowerCase().replaceAll('ё', 'е');
  final q = norm(query.trim());
  if (q.isEmpty) return const [];
  final out = <StoryHit>[];
  for (final (p, s) in parts.indexed) {
    for (final i in storyItems(s, p)) {
      if (i.kind != ItemKind.text) continue;
      final t = norm(i.text);
      if (t.length != i.text.length) continue;
      for (var at = t.indexOf(q); at >= 0; at = t.indexOf(q, at + q.length)) {
        out.add(StoryHit(p, i.index, at, q.length, i.text));
        if (out.length >= limit) return out;
      }
    }
  }
  return out;
}
