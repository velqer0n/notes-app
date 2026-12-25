/// Chapters of a manga or manhwa kept in its title: what they are called,
/// what was read and where it was left.
library;

import '../core/natural_sort.dart';
import 'episodes.dart';
import 'models.dart';
import 'title_parts.dart' show isRead;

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
  });

  /// The pages are not on the phone.
  bool get away => att.isEmpty;

  String get label => number.isEmpty
      ? (name.isEmpty ? 'Без номера' : name)
      : [
          if (volume.isNotEmpty) 'Том $volume,',
          volume.isEmpty ? 'Глава $number' : 'глава $number',
          if (name.isNotEmpty) '· $name',
        ].join(' ');

  /// What is the same chapter, wherever it came from.
  String get key => number.isEmpty
      ? 'n:${name.toLowerCase()}'
      : '${volume.isEmpty ? '' : '$volume:'}$number';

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
  };

  factory Chapter.fromJson(Map j) => Chapter(
    id: '${j['id'] ?? ''}',
    att: '${j['att'] ?? ''}',
    volume: '${j['vol'] ?? ''}',
    number: '${j['no'] ?? ''}',
    name: '${j['name'] ?? ''}',
    pages: (j['pages'] as num?)?.toInt() ?? 0,
    size: (j['size'] as num?)?.toInt() ?? 0,
    strip: j['strip'] == true,
    read: j['read'] == true,
    sent: (j['sent'] as num?)?.toInt() ?? 0,
  );
}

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
  if (list.isEmpty) {
    n.data.remove('chapters');
    n.data.remove('mangaAt');
    return;
  }
  n.data['chapters'] = [
    for (final c in [...list]..sort(compareChapters)) c.toJson(),
  ];
}

/// Files of [n] that are its chapters, not to be listed among the others.
Set<String> chapterFiles(Node n) => {
  for (final c in chaptersOf(n))
    if (c.att.isNotEmpty) c.att,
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
  final i = at == null ? -1 : list.indexWhere((c) => c.id == at.chapter);
  if (i >= 0 && !list[i].read) return list[i];
  for (final c in list.skip(i + 1)) {
    if (!c.read) return c;
  }
  for (final c in list) {
    if (!c.read) return c;
  }
  return null;
}

/// Marks the chapters [ids] read or not; whole numbers go into the title's
/// own count too («прочитано 80 из 201»), as if ticked there.
void markChapters(Node n, Set<String> ids, bool read) {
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
    read ? markWatched(n, no, no) : unmarkWatched(n, no, no);
  }
  setChapters(n, list);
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

/// The answer to it.
void setChaptersBefore(Node n, int before, bool read) {
  n.data['mangaBefore'] = read;
  if (read) markWatched(n, 1, before);
}

/// Every volume beginning with chapter 1 again says nothing of the whole.
bool _plainNumbers(List<Chapter> list) {
  final seen = <String>{};
  return list.every((c) => c.number.isEmpty || seen.add(c.number));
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
  r'(?:^|[\s_\-,\[(])(?:том|т|vol(?:ume)?|v)[\s._]*' + _no + r'(?=$|[^\d])',
  caseSensitive: false,
);
final _chap = RegExp(
  '(?:^|[\\s_\\-,\\[(\\d])'
  '(?:глава|гл|chapter|chap|ch|ep(?:isode)?|эпизод|серия|c)'
  '[\\s._#№]*$_no(?=\$|[^\\d])',
  caseSensitive: false,
);
final _chapAfter = RegExp(
  '(?:^|[\\s_\\-])$_no[\\s_]*(?:глава|гл\\b|화)',
  caseSensitive: false,
);
final _last = RegExp(
  '(?:^|[\\s_\\-#№(\\[])$_no[)\\]]?(?:\\s*[-–—:]\\s*(.+))?\$',
);

/// «Название 79», «Название - Том 3 Глава 12.5 - Имя», «79» → the title, the
/// volume and the chapter; null when no number of a chapter is there.
ChapterName? parseChapterName(String file) {
  // A copy the phone made: «… (1)».
  final bare = file.replaceFirst(RegExp(r'(?<=\S)\s*\(\d\)$'), '');
  return _parse(bare) ?? (bare == file ? null : _parse(file));
}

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
  } else {
    final m = _last.firstMatch(s);
    if (m == null || v != null && m.start < v.end && m.end > v.start) {
      // Only a volume: it is what is read then.
      if (v == null) return null;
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

String _tidy(String s) =>
    s.replaceAll(RegExp(r'^[\s\-–—,.:#№(\[]+|[\s\-–—,.:#№(\[]+$'), '').trim();

/// Titles spelled a little differently are one.
String titleKey(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[^a-zа-я0-9぀-ヿ一-鿿가-힣]+'), '');
