/// Chapters of a manga or manhwa kept in its title: what they are called,
/// what was read and where it was left.
library;

import '../core/natural_sort.dart';
import 'episodes.dart';
import 'models.dart';
import 'templates.dart' show progressOf;
import 'title_parts.dart' show isRead;

/// Squares a phone draws as black emoji, unseen on dark, as letters are drawn.
String plainMarks(String s) => s
    .replaceAll(RegExp('[\u25AA\u25FC\u25FE]\uFE0F?'), '\u25A0')
    .replaceAll(RegExp('[\u25AB\u25FB\u25FD]\uFE0F?'), '\u25A1');

/// One chapter: an archive of pages among the title's files ([att]), or only
/// its line when the pages were sent away ([att] is empty).
class Chapter {
  final String id;
  String att;

  /// «3» and «12.5», '' when the name had none.
  final String volume;
  final String number;
  final String name;
  int pages;
  int size;
  bool strip;
  bool read;

  /// When it was sent to the archive (milliseconds), 0 = never.
  int sent;

  /// Its translations: a language and the file with the words.
  Map<String, String> words;

  /// Who translated it, by language: «smart», «both»; none: the light one.
  Map<String, String> by;

  /// The chapter this one is another cutting of, to be looked at and put in
  /// its place or thrown away; '' = a chapter like any other.
  String of;

  /// How many pages did not come from the site; 0 = all are here.
  int lack;

  Chapter({
    required this.id,
    this.att = '',
    this.volume = '',
    this.number = '',
    this.name = '',
    this.pages = 0,
    this.size = 0,
    this.strip = false,
    this.read = false,
    this.sent = 0,
    this.words = const {},
    this.by = const {},
    this.of = '',
    this.lack = 0,
  });

  /// The pages are not on the phone.
  bool get away => att.isEmpty;

  String get label => number.isEmpty
      ? (name.isEmpty
            ? (volume.isEmpty ? 'Без номера' : 'Том $volume')
            // Each volume may have an extra of its own.
            : volume.isEmpty || _vol.hasMatch(name)
            ? name
            : 'Том $volume · $name')
      : [
          if (volume.isNotEmpty) 'Том $volume,',
          volume.isEmpty ? 'Глава $number' : 'глава $number',
          if (shownName.isNotEmpty) '· $shownName',
        ].join(' ');

  /// The name without the marks its file had before it («· 3»), and not the
  /// number once more.
  String get shownName {
    final s = _tidy(name);
    return s == number ? '' : s;
  }

  Chapter renamed({String? volume, String? number, String? name}) => Chapter(
    id: id,
    att: att,
    volume: volume ?? this.volume,
    number: number ?? this.number,
    name: name ?? this.name,
    pages: pages,
    size: size,
    strip: strip,
    read: read,
    sent: sent,
    words: words,
    by: by,
    of: of,
    lack: lack,
  );

  /// What is the same chapter, wherever it came from. The coloured one
  /// stands beside the one of the same number.
  String get key => number.isEmpty
      // Each volume may have an extra of its own.
      ? 'n:${volume.isEmpty ? '' : '$volume:'}${name.toLowerCase()}'
      : '${volume.isEmpty ? '' : '$volume:'}$number'
            '${isColoured(name) ? ':цвет' : ''}';

  /// It is the chapter of this [number], [volume] and version, as far as
  /// both say it.
  bool isOf(String number, String volume, String name) =>
      this.number == number &&
      (this.volume == volume || this.volume.isEmpty || volume.isEmpty) &&
      isColoured(this.name) == isColoured(name);

  Map<String, dynamic> toJson() => {
    'id': id,
    if (att.isNotEmpty) 'att': att,
    if (volume.isNotEmpty) 'vol': volume,
    if (number.isNotEmpty) 'no': number,
    if (name.isNotEmpty) 'name': name,
    'pages': pages,
    'size': size,
    if (strip) 'strip': true,
    if (read) 'read': true,
    if (sent > 0) 'sent': sent,
    if (words.isNotEmpty) 'words': words,
    if (by.isNotEmpty) 'by': by,
    if (of.isNotEmpty) 'of': of,
    if (lack > 0) 'lack': lack,
  };

  factory Chapter.fromJson(Map j) => Chapter(
    id: '${j['id'] ?? ''}',
    att: '${j['att'] ?? ''}',
    volume: '${j['vol'] ?? ''}',
    number: '${j['no'] ?? ''}',
    name: plainMarks('${j['name'] ?? ''}'),
    pages: (j['pages'] as num?)?.toInt() ?? 0,
    size: (j['size'] as num?)?.toInt() ?? 0,
    strip: j['strip'] == true,
    read: j['read'] == true,
    sent: (j['sent'] as num?)?.toInt() ?? 0,
    of: '${j['of'] ?? ''}',
    lack: (j['lack'] as num?)?.toInt() ?? 0,
    by: {
      for (final e in ((j['by'] as Map?) ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
    words: {
      if (j['words'] case final Map m)
        for (final e in m.entries) '${e.key}': '${e.value}',
    },
  );
}

final _coloured = RegExp(
  r'(?:^|[\s(\[,·.\-–—])(?:цветн(?:ая|ой|ое)|в цвете|'
  r'(?:full[\s\-]?)?colou?r(?:ed)?)'
  r'(?:\s+(?:версия|вариант|version|ver\.?))?[\s)\].]*$',
  caseSensitive: false,
);

/// «цветная», «Встреча (в цвете)», «Full Color»: a version of the chapter,
/// not its name.
bool isColoured(String name) => _coloured.hasMatch(name);

/// The chapter of [list] that [c] is: of two under one number the one of the
/// same name.
Chapter? chapterLike(Iterable<Chapter> list, Chapter c) {
  final l = list.where((o) => o.key == c.key);
  return l.where((o) => _sameName(o, c)).firstOrNull ?? l.firstOrNull;
}

bool _sameName(Chapter a, Chapter b) =>
    a.shownName.toLowerCase() == b.shownName.toLowerCase();

int compareChapters(Chapter a, Chapter b) {
  if (a.volume.isNotEmpty && b.volume.isNotEmpty) {
    final v = _compareNumbers(a.volume, b.volume);
    if (v != 0) return v;
  }
  if (a.number.isEmpty != b.number.isEmpty) return a.number.isEmpty ? 1 : -1;
  final n = _compareNumbers(a.number, b.number);
  return n != 0 ? n : naturalCompare(a.name, b.name);
}

int _compareNumbers(String a, String b) {
  final x = double.tryParse(a), y = double.tryParse(b);
  return x != null && y != null ? x.compareTo(y) : naturalCompare(a, b);
}

List<Chapter> chaptersOf(Node n) => [
  if (n.data['chapters'] case final List l)
    for (final e in l)
      if (e is Map) Chapter.fromJson(e),
];

void setChapters(Node n, List<Chapter> list) {
  final before = n.data['selfDone'] == true
      ? {for (final c in chaptersOf(n)) c.id}
      : const <String>{};
  if (list.isEmpty) {
    n.data.remove('chapters');
    n.data.remove('chOrder');
    n.data.remove('mangaAt');
    return;
  }
  n.data['chapters'] = [for (final c in _inOrder(n, list)) c.toJson()];
  _goesOn(n, before);
}

/// The order was set by hand: then numbers do not say it any more.
bool hasOwnOrder(Node n) => n.data['chOrder'] is List;

/// By numbers; of an order set by hand, those that came later stand after the
/// last one they would follow by number.
List<Chapter> _inOrder(Node n, List<Chapter> list) {
  final sorted = [...list]..sort(compareChapters);
  final own = n.data['chOrder'];
  if (own is! List) return sorted;
  final by = {for (final c in list) c.id: c};
  final out = [for (final id in own) ?by.remove(id)];
  for (final c in sorted) {
    if (!by.containsKey(c.id)) continue;
    out.insert(out.lastIndexWhere((o) => compareChapters(o, c) <= 0) + 1, c);
  }
  return out;
}

/// Puts the chapters in the order of [ids]; null = by their numbers again.
void orderChapters(Node n, List<String>? ids) {
  final list = chaptersOf(n);
  ids == null ? n.data.remove('chOrder') : n.data['chOrder'] = [...ids];
  final next = _inOrder(n, list);
  // The same as by numbers: nothing to remember.
  final plain = [...list]..sort(compareChapters);
  if (ids != null &&
      [for (final c in next) c.id].join() ==
          [for (final c in plain) c.id].join()) {
    n.data.remove('chOrder');
  }
  setChapters(n, next);
}

/// Files of [n] that are its chapters, not to be listed among the others.
Set<String> chapterFiles(Node n) => {
  for (final c in chaptersOf(n)) ...[
    if (c.att.isNotEmpty) c.att,
    ...c.words.values,
  ],
};

// ---------------------------------------------------------------- place

/// Where the reading stopped: the page and how far down it.
typedef MangaPlace = ({String chapter, int page, double into});

MangaPlace? mangaPlace(Node n) {
  final m = n.data['mangaAt'];
  if (m is! Map) return null;
  return (
    chapter: '${m['ch']}',
    page: (m['page'] as num?)?.toInt() ?? 0,
    into: (m['into'] as num?)?.toDouble() ?? 0,
  );
}

void setMangaPlace(Node n, MangaPlace at) => n.data['mangaAt'] = {
  'ch': at.chapter,
  'page': at.page,
  if (at.into > 0) 'into': (at.into * 1000).round() / 1000,
};

/// The chapter to go on with: the one left in the middle, else the first
/// not read; null when everything was read.
Chapter? nextChapter(Node n) {
  final list = chaptersOf(n);
  final at = mangaPlace(n);
  // A chapter only looked into, of a title nobody has begun, is no place.
  final begun =
      at != null && (at.page > 0 || at.into > 0 || list.any((c) => c.read));
  final i = begun ? list.indexWhere((c) => c.id == at.chapter) : -1;
  if (i >= 0 && !list[i].read) return list[i];
  for (final c in list.skip(i + 1)) {
    if (!c.read && c.of.isEmpty) return c;
  }
  for (final c in list) {
    if (!c.read && c.of.isEmpty) return c;
  }
  return null;
}

/// A number as typed: «3», «12,5» → «12.5»; null when it is not one.
String? chapterNumber(String s) {
  final t = s.trim();
  if (t.isEmpty) return '';
  return RegExp(r'^\d{1,4}(?:[.,]\d{1,2})?$').hasMatch(t) ? _num(t) : null;
}

/// Puts [changed] chapters in the place of those of the same id. False, and
/// nothing is done, when two would be the same chapter then. Of one number
/// but of different names they are not, unless [strict].
bool renameChapters(Node n, List<Chapter> changed, {bool strict = false}) {
  final by = {for (final c in changed) c.id: c};
  final list = [for (final c in chaptersOf(n)) by[c.id] ?? c];
  String id(Chapter c) =>
      strict ? c.key : '${c.key} ${c.shownName.toLowerCase()}';
  final keys = <String, int>{};
  for (final c in list) {
    keys[id(c)] = (keys[id(c)] ?? 0) + 1;
  }
  if (changed.any((c) => keys[id(c)]! > 1)) return false;
  final names = {
    for (final c in changed)
      if (c.att.isNotEmpty) c.att: '${c.label}.cbz',
  };
  for (final a in n.attachments) {
    if (names[a.id] case final s?) a.name = s;
  }
  setChapters(n, list);
  return true;
}

/// How the chapters would be counted from 1, in the order they stand in:
/// «21, 21.5, 23» → «1, 1.5, 2». Empty: they are so already, or have no
/// numbers.
List<Chapter> countedFromOne(List<Chapter> list) {
  final out = <Chapter>[];
  var last = '';
  var no = 0;
  for (final c in list) {
    if (c.number.isEmpty) continue;
    final [whole, ...rest] = c.number.split('.');
    if ('${c.volume}:$whole' != last || no == 0) no++;
    last = '${c.volume}:$whole';
    final to = [no, ...rest].join('.');
    if (to != c.number) out.add(c.renamed(volume: '', number: to));
  }
  // «Том 2, глава 1» alone is chapter 1 as it is.
  return out;
}

/// When the read chapters of [n] were read, by the diary; '' = not said.
Map<String, String> chapterDays(Node n) {
  final diary = n.diary;
  return {
    for (final c in chaptersOf(n))
      if (c.read)
        c.id: switch (int.tryParse(c.number)) {
          final no? =>
            diary
                    .where(
                      (e) => e.view == n.viewNo && e.from <= no && no <= e.to,
                    )
                    .lastOrNull
                    ?.day ??
                '',
          _ => '',
        },
  };
}

/// Makes the chapters of [n] count from 1; what is read stays read, and the
/// title's own count goes along. False: nothing to do.
bool countFromOne(Node n) {
  final list = chaptersOf(n);
  final to = countedFromOne(list);
  if (to.isEmpty) return false;
  final days = chapterDays(n);
  final was = n.data['mangaBefore'];
  final read = {
    for (final c in list)
      if (c.read) c.id,
  };
  final first = [for (final c in list) ?int.tryParse(c.number)]
      .fold<int>(0, (a, b) => a == 0 || b < a ? b : a);
  markChapters(n, read, false);
  // «1–20 прочитаны» was said of chapters that are not of this one.
  if (was == true && first > 1) unmarkWatched(n, 1, first - 1);
  final by = {for (final c in to) c.id: c};
  // All at once, or none: a volume left out would make two of one number.
  final ok = renameChapters(n, [
    for (final c in chaptersOf(n))
      c.renamed(volume: '', number: by[c.id]?.number ?? c.number),
  ], strict: true);
  if (ok) n.data.remove('mangaBefore');
  if (!ok && was == true && first > 1) markWatched(n, 1, first - 1, day: '');
  markChapters(n, read, true, days: days);
  return ok;
}

/// Marks the chapters [ids] read or not; whole numbers go into the title's
/// own count too («прочитано 80 из 201»), as if ticked there.
/// [day] as in [markWatched]: null = today, '' = not remembered; [days] says
/// it for single chapters.
void markChapters(
  Node n,
  Set<String> ids,
  bool read, {
  String? day,
  Map<String, String> days = const {},
}) {
  final list = chaptersOf(n);
  final counts = isRead(n) && _plainNumbers(list);
  for (final c in list) {
    if (!ids.contains(c.id) || c.read == read) continue;
    c.read = read;
    final no = counts ? int.tryParse(c.number) : null;
    if (no == null || no < 1) continue;
    final total = int.tryParse('${n.data['count'] ?? ''}') ?? 0;
    if (total > 0 && no > total) continue;
    if (isWatched(n, no) == read) continue;
    // Its other version was read: so was the chapter.
    if (!read &&
        list.any(
          (o) => o.read && o.number == c.number && !ids.contains(o.id),
        )) {
      continue;
    }
    read
        ? markWatched(n, no, no, day: days[c.id] ?? day)
        : unmarkWatched(n, no, no);
  }
  setChapters(n, list);
  _finish(n, read);
}

/// Every chapter of a comic that is here whole was read. Of a title from
/// Shikimori, or with a count of its own, its count tells that.
bool allHereRead(Node n) {
  final l = chaptersOf(n).where((c) => c.of.isEmpty);
  return l.isNotEmpty && l.every((c) => c.read);
}

/// An extra, an ending, chapter 0: to be read or not, as an OVA is.
bool optionalChapter(Chapter c) => (double.tryParse(c.number) ?? 0) <= 0;

/// Every chapter that has a number was read; where none has, all of them.
bool numberedRead(Node n) {
  final l = chaptersOf(n).where((c) => c.of.isEmpty && !optionalChapter(c));
  return l.isEmpty ? allHereRead(n) : l.every((c) => c.read);
}

bool hereIsAll(Node n) =>
    isRead(n) &&
    n.data['shiki'] == null &&
    n.data['out'] == null &&
    !n.data.containsKey('airs') &&
    progressOf(n).total == 0 &&
    chaptersOf(n).isNotEmpty;

/// A comic that is all here, and all of it read: there is no next chapter to
/// offer. Read once more, it has one.
bool readWhole(Node n) => n.viewNo <= 1 && hereIsAll(n) && allHereRead(n);

/// «Прочитано» by itself with the last chapter, and back with one unticked.
void _finish(Node n, bool read) {
  if (!hereIsAll(n)) return;
  final s = n.str('status');
  final all = numberedRead(n);
  if (read && all) {
    if (s != 'Брошено' && s != 'Отложено') {
      if (s != 'Завершено') n.data['selfDone'] = true;
      n.data['status'] = 'Завершено';
    }
  } else if (read) {
    if (s.isEmpty || s == 'Хочу' || s == 'Может быть') {
      n.data['status'] = 'В процессе';
    }
  } else if (s == 'Завершено' && !all) {
    n.data['status'] = 'В процессе';
    n.data.remove('selfDone');
  }
}

/// A chapter came to a comic that had become «Прочитано» by itself: there is
/// something to read again. What the user has set is left.
void _goesOn(Node n, Set<String> before) {
  if (n.data['selfDone'] != true) return;
  if (!chaptersOf(n).any((c) => !c.read && !before.contains(c.id))) return;
  n.data.remove('selfDone');
  if (n.str('status') == 'Завершено') n.data['status'] = 'В процессе';
}

/// The last whole number among the chapters here: so many there are at
/// least; 0 when their numbers say nothing of the whole.
int lastChapterNumber(Node n) {
  if (n.data['chapters'] == null || !isRead(n)) return 0;
  final list = chaptersOf(n);
  if (!_plainNumbers(list)) return 0;
  return [for (final c in list) ?double.tryParse(c.number)?.floor()]
      .fold<int>(0, (a, b) => b > a ? b : a);
}

/// The numbers ticked in the title's own count, before a change there.
Set<int> tickedChapters(Node n) => {
  if (lastChapterNumber(n) > 0)
    for (final c in chaptersOf(n))
      if (int.tryParse(c.number) case final no? when isWatched(n, no)) no,
};

/// What was ticked or unticked there since [before] is so for the chapters
/// here too; the others are left as they are.
void followTicks(Node n, Set<int> before) {
  if (lastChapterNumber(n) == 0) return;
  final now = tickedChapters(n);
  final list = chaptersOf(n);
  var changed = false;
  for (final c in list) {
    final no = int.tryParse(c.number);
    if (no == null || before.contains(no) == now.contains(no)) continue;
    if (c.read == now.contains(no)) continue;
    c.read = now.contains(no);
    changed = true;
  }
  if (!changed) return;
  setChapters(n, list);
  _finish(n, numberedRead(n));
}

/// How many chapters come before the first one here, when nothing says
/// whether they were read («с 79-й»: 78); 0: nothing to ask.
int chaptersBefore(Node n) {
  final list = chaptersOf(n);
  if (n.data['mangaBefore'] != null || !isRead(n) || !_plainNumbers(list)) {
    return 0;
  }
  final first = [for (final c in list) ?int.tryParse(c.number)]
      .fold<int>(0, (a, b) => a == 0 || b < a ? b : a);
  return first > 1 && watchedIn(n, 1, first - 1) == 0 ? first - 1 : 0;
}

/// The answer to it; [day] as in [markWatched].
void setChaptersBefore(Node n, int before, bool read, {String day = ''}) {
  n.data['mangaBefore'] = read;
  if (read) markWatched(n, 1, before, day: day);
}

/// Every volume beginning with chapter 1 again says nothing of the whole.
/// Two versions of a chapter are of one volume.
bool _plainNumbers(List<Chapter> list) {
  final seen = <String, String>{};
  return list.every(
    (c) =>
        c.number.isEmpty ||
        seen.putIfAbsent(c.number, () => c.volume) == c.volume,
  );
}

// ---------------------------------------------------------------- names

typedef ChapterName = ({
  String title,
  String volume,
  String number,
  String name,
});

const _no = r'(\d{1,4}(?:[.,]\d{1,2})?)';
final _vol = RegExp(
  r'(?:^|[\s_\-,\[(])(?:том|т|tom|vol(?:ume)?|v)(?:[\s._]*|(?<=том|tom|volume)-)' +
      _no +
      r'(?=$|[^\d])',
  caseSensitive: false,
);
final _chap = RegExp(
  '(?:^|[\\s_\\-,\\[(\\d])'
  '(?:глава|гл|glava|chapter|chap|ch|ep(?:isode)?|эпизод|серия|c)'
  // «glava-1», as links write it: after a whole word only.
  '(?:[\\s._#№]*|(?<=глава|glava|chapter)-)$_no(?=\$|[^\\d])',
  caseSensitive: false,
);
final _chapAfter = RegExp(
  '(?:^|[\\s_\\-])$_no[\\s_]*(?:глава|гл\\b|화)',
  caseSensitive: false,
);
final _last = RegExp(
  '(?:^|[\\s_\\-#№(\\[])$_no[)\\]]?(?:\\s*[-–—:]\\s*(.+))?\$',
);

final _site = RegExp(r'^[\s\-]*\[[A-Za-z0-9 ._\-]+\]\s*$');

/// «Название 79», «Название - Том 3 Глава 12.5 - Имя», «79» → the title, the
/// volume and the chapter; null when no number of a chapter is there.
ChapterName? parseChapterName(String file) {
  // A copy the phone made: «… (1)».
  final bare = file.replaceFirst(RegExp(r'(?<=\S)\s*\(\d\)$'), '');
  return _parse(bare) ?? (bare == file ? null : _parse(file));
}

/// «2024-2025.9», «2019–21» at the end: years, not a chapter.
final _years = RegExp(
  r'(?:^|\D)(?:19|20)\d\d\s*[-–—]\s*(?:(?:19|20)\d\d(?:[.,]\d{1,2})?|\d\d)$',
);

final _extra = RegExp(
  r'^(?:пролог|эпилог|экстра|бонус|омаке|послесловие|предисловие|интерлюдия|'
  r'prologue|epilogue|extra|bonus|omake|afterword)(?![a-zа-яё])',
  caseSensitive: false,
);

ChapterName? _parse(String file) {
  var s = file.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  // A team or a site in front: «[Команда] …».
  final bare = s.replaceFirst(RegExp(r'^\[[^\]]*\]\s*'), '');
  if (bare.isNotEmpty) s = bare;
  final v = _vol.firstMatch(s);
  final c = _chap.firstMatch(s) ?? _chapAfter.firstMatch(s);
  String title, name = '';
  String number;
  if (c != null) {
    number = c[1]!;
    final from = v != null && v.start < c.start ? v.start : c.start;
    // The mark before «глава» may be the digit of a volume: it stays there.
    title = s.substring(0, from);
    name = s.substring(c.end);
    // Only the site it is from: «glava-1_[Site.com]».
    if (_site.hasMatch(name)) name = '';
  } else {
    if (v == null && _years.hasMatch(s)) return null;
    final m = _last.firstMatch(s);
    if (m == null || v != null && m.start < v.end && m.end > v.start) {
      // Only a volume: it is what is read then.
      if (v == null) return null;
      // «Том 2 · Экстра»: an extra of the volume, not all of it.
      final rest = _tidy(s.substring(v.end));
      if (_extra.hasMatch(rest)) {
        return (
          title: _tidy(s.substring(0, v.start)),
          volume: _num(v[1]!),
          number: '',
          name: rest,
        );
      }
      return (
        title: _tidy(s.substring(0, v.start)),
        volume: '',
        number: _num(v[1]!),
        name: _tidy(s.substring(v.end)),
      );
    }
    number = m[1]!;
    title = s.substring(0, v != null && v.start < m.start ? v.start : m.start);
    name = m[2] ?? '';
  }
  return (
    title: _tidy(title),
    volume: v == null ? '' : _num(v[1]!),
    number: _num(number),
    name: _tidy(name),
  );
}

String _num(String s) {
  final d = double.parse(s.replaceAll(',', '.'));
  return d == d.roundToDouble() ? '${d.round()}' : '$d';
}

String _tidy(String s) => s
    .replaceAll(RegExp(r'^[\s\-–—,.:·•|#№(\[]+|[\s\-–—,.:·•|#№(\[]+$'), '')
    .trim();

/// Titles spelled a little differently are one.
String titleKey(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[^a-zа-я0-9぀-ヿ一-鿿가-힣]+'), '');

const _ordinals = [
  'перв', 'втор', 'трет', 'четв[её]рт', 'пят', 'шест', 'седьм', 'восьм', //
  'девят', 'десят', 'одиннадцат', 'двенадцат', 'тринадцат', 'четырнадцат',
  'пятнадцат', 'шестнадцат', 'семнадцат', 'восемнадцат', 'девятнадцат',
  'двадцат',
];
const _tens = {'двадцать': 20, 'тридцать': 30, 'сорок': 40, 'пятьдесят': 50};
const _units =
    'день|часть|том|глава|серия|эпизод|книга|арка|сезон|выпуск|урок|'
    'day|part|book|vol(?:ume)?|chapter|ch|episode|ep|season|issue';
final _series = RegExp(
  r'^(.*?[^\s\-–—.,:#№(\[])[\s\-–—.,:#№(\[]+'
  '(?:(?:$_units)[\\s.№#]*)?'
  r'(\d{1,4}(?:[.,]\d{1,2})?|(?:'
  '${_tens.keys.join('|')}'
  r')\s+[а-яё]+|[а-яё]+(?:ый|ой|ий|ая|ое|ья|ье))'
  r'(?![^\s\-–—.,:)\]])[)\]]?'
  '(?:\\s+(?:$_units)(?![а-яёa-z]))?'
  r'(?:[\s\-–—.,:]+(.+))?$',
  caseSensitive: false,
);

/// «первый» → 1, «двадцать третья» → 23; null: another word.
int? _ordinal(String s) {
  final w = s.toLowerCase().split(RegExp(r'\s+'));
  final base = w.length == 2 ? _tens[w.first] ?? 0 : 0;
  for (final (i, o) in _ordinals.indexed) {
    if (RegExp('^$o(?:ый|ой|ий|ая|ое|ья|ье)\$').hasMatch(w.last)) {
      return base + i + 1;
    }
  }
  return null;
}

/// «Ливень день первый», «Неудача 3 Название части»: the number stands in
/// the middle or is a word. A guess, good only when several names share the
/// title ([seriesOf]).
ChapterName? splitSeries(String file) {
  final s = file
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'^\[[^\]]*\]\s*'), '');
  if (_years.hasMatch(s)) return null;
  // A word like «большой» is no number: the next place is looked at.
  for (var from = 0; from < s.length;) {
    final m = _series.firstMatch(s.substring(from));
    if (m == null) return null;
    final word = m[2]!;
    final n = RegExp(r'^\d').hasMatch(word)
        ? _num(word)
        : _ordinal(word)?.toString();
    if (n == null) {
      from += m[0]!.indexOf(word, m[1]!.length) + word.length;
      continue;
    }
    final title = _tidy(s.substring(0, from) + m[1]!);
    if (titleKey(title).isEmpty) return null;
    return (title: title, volume: '', number: n, name: _tidy(m[3] ?? ''));
  }
  return null;
}

/// Names a phone or a messenger gives by itself tell nothing.
final _byMachine = RegExp(
  r'^(?:fb img|signal|received|mmexport|img|vid|dsc|pxl|mvi|aud|rec|image|photo|video|audio|file|document|'
  r'screenshot|screen ?recording|whatsapp|telegram|фото|видео|аудио|файл|'
  r'снимок|скриншот|запись|документ|изображение)(?![a-zа-яё]{3})',
  caseSensitive: false,
);

/// Files of one thing among [names] (without endings): the title → which of
/// them. Names that stand alone are in none.
Map<String, List<int>> seriesOf(List<String> names, {int least = 2}) {
  final by = <String, (String, List<int>)>{};
  final alone = <int>[];
  for (final (i, s) in names.indexed) {
    final n = parseChapterName(s);
    final t = splitSeries(s)?.title ?? n?.title ?? '';
    final key = titleKey(t);
    if (key.length < 2 ||
        // «20240101_120000»: a date is no name.
        !key.contains(RegExp(r'[^0-9]')) ||
        _byMachine.hasMatch(t.replaceAll('_', ' ').trim())) {
      alone.add(i);
      continue;
    }
    (by[key] ??= (t, [])).$2.add(i);
  }
  // «Ливень» itself beside «Ливень 2».
  for (final i in alone) {
    by[titleKey(names[i])]?.$2.add(i);
  }
  return {
    for (final (t, l) in by.values)
      if (l.length >= least) t: l..sort(),
  };
}

/// «Глава 3, перевод ru.json».
String wordsFileName(Chapter c, String lang) =>
    '${c.label}, перевод $lang.json';
