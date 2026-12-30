/// What was done and what was opened: moves, renames and mass changes with a
/// way back, the last things looked at, and «так и надо» of «Разобрать».
library;

import 'dart:async';
import 'dart:convert';

import 'manga.dart';
import 'models.dart';
import 'note_filter.dart' show NoteFilter;
import 'search_places.dart';
import 'vault.dart';

const _logDays = 7, _logMost = 200, recentMost = 20;

/// One field of a note: how it was and how it became.
class FieldChange {
  /// A field of the note, or one of its data.
  final String key;
  final bool inData;

  /// Null = there was none.
  final Object? was, now;
  const FieldChange(this.key, this.inData, this.was, this.now);

  Map<String, dynamic> toJson() => {
    'k': key,
    if (inData) 'd': 1,
    'b': ?was,
    'a': ?now,
  };
  FieldChange.fromJson(Map<String, dynamic> j)
    : key = j['k'] as String,
      inData = j['d'] == 1,
      was = j['b'],
      now = j['a'];
}

class DayEntry {
  final DateTime at;
  final String title;
  final Map<String, List<FieldChange>> notes;

  /// Notes that appeared with it: go to the trash when it is taken back.
  final List<String> made;
  bool undone;
  DayEntry(
    this.at,
    this.title,
    this.notes, {
    this.made = const [],
    this.undone = false,
  });

  Map<String, dynamic> toJson() => {
    't': at.millisecondsSinceEpoch,
    's': title,
    'n': {
      for (final e in notes.entries)
        e.key: [for (final c in e.value) c.toJson()],
    },
    if (made.isNotEmpty) 'm': made,
    if (undone) 'u': 1,
  };
  factory DayEntry.fromJson(Map<String, dynamic> j) => DayEntry(
    DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
    j['s'] as String,
    {
      for (final e in (j['n'] as Map).entries)
        '${e.key}': [
          for (final c in e.value as List)
            FieldChange.fromJson((c as Map).cast()),
        ],
    },
    made: [...(j['m'] as List? ?? const []).cast<String>()],
    undone: j['u'] == 1,
  );
}

/// [file] is an attachment, [chapter] a chapter of the note; neither = the
/// note itself.
class RecentItem {
  final String note;
  final String file, chapter;
  final DateTime at;
  const RecentItem(this.note, this.at, {this.file = '', this.chapter = ''});

  bool sameAs(RecentItem o) =>
      note == o.note &&
      file == o.file &&
      // One line for a comic, however many chapters were read.
      chapter.isEmpty == o.chapter.isEmpty;

  Map<String, dynamic> toJson() => {
    'n': note,
    't': at.millisecondsSinceEpoch,
    if (file.isNotEmpty) 'f': file,
    if (chapter.isNotEmpty) 'c': chapter,
  };
  RecentItem.fromJson(Map<String, dynamic> j)
    : note = j['n'] as String,
      at = DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
      file = j['f'] as String? ?? '',
      chapter = j['c'] as String? ?? '';
}

class DayLog {
  /// Newest first.
  List<DayEntry> entries;
  List<RecentItem> recent;

  /// Said to be right as it is: what is asked about → notes, each with what
  /// it was about.
  Map<String, Map<String, String>> fine;

  /// Day → note → seconds of reading (reading_log.dart).
  Map<String, Map<String, int>> read;

  /// What was searched for, newest first, and what was pinned there. Here
  /// and not among the settings: those are not sealed.
  List<String> searches, searchPins;

  /// Searches kept whole, under a name.
  List<SavedSearch> saved;

  /// The last filters of the search, newest first.
  List<NoteFilter> filters;

  /// Note → the minute it was opened last.
  Map<String, int> opened;

  /// Where photos and texts are searched: «photo», «text».
  Map<String, SearchPlaces> places;

  /// Folders chosen last to put something in, newest first.
  List<String> folders;

  /// Taken off «Продолжить» → when it had been opened (left_off.dart).
  Map<String, int> left;

  /// Names said one way in everything by an author (name_book.dart).
  Map<String, List<Object?>> names;
  DayLog({
    List<DayEntry>? entries,
    List<RecentItem>? recent,
    this.fine = const {},
    Map<String, Map<String, int>>? read,
    this.searches = const [],
    this.searchPins = const [],
    this.saved = const [],
    this.filters = const [],
    Map<String, int>? opened,
    this.places = const {},
    this.folders = const [],
    this.left = const {},
    this.names = const {},
  }) : entries = entries ?? [],
       recent = recent ?? [],
       opened = opened ?? {},
       read = read ?? {} {
    if (fine.isEmpty) fine = {};
  }

  Map<String, dynamic> toJson() => {
    'log': [for (final e in entries) e.toJson()],
    'recent': [for (final r in recent) r.toJson()],
    'fine': fine,
    if (read.isNotEmpty) 'read': read,
    if (searches.isNotEmpty) 'searches': searches,
    if (searchPins.isNotEmpty) 'pins': searchPins,
    if (saved.isNotEmpty) 'saved': [for (final s in saved) s.toJson()],
    if (filters.isNotEmpty) 'filters': [for (final f in filters) f.toJson()],
    if (opened.isNotEmpty) 'opened': opened,
    if (folders.isNotEmpty) 'folders': folders,
    if (left.isNotEmpty) 'left': left,
    if (names.isNotEmpty) 'names': names,
    if (places.isNotEmpty)
      'places': {for (final e in places.entries) e.key: e.value.toJson()},
  };
  factory DayLog.fromJson(Map<String, dynamic> j) {
    try {
      return DayLog(
        entries: [
          for (final e in j['log'] as List? ?? const [])
            DayEntry.fromJson((e as Map).cast()),
        ],
        recent: [
          for (final e in j['recent'] as List? ?? const [])
            RecentItem.fromJson((e as Map).cast()),
        ],
        fine: {
          for (final e in (j['fine'] as Map? ?? const {}).entries)
            '${e.key}': (e.value as Map).cast<String, String>(),
        },
        read: {
          for (final e in (j['read'] as Map? ?? const {}).entries)
            '${e.key}': {...(e.value as Map).cast<String, int>()},
        },
        searches: [...(j['searches'] as List? ?? const []).cast<String>()],
        searchPins: [...(j['pins'] as List? ?? const []).cast<String>()],
        saved: [
          for (final e in j['saved'] as List? ?? const [])
            SavedSearch.fromJson((e as Map).cast()),
        ],
        filters: [
          for (final e in j['filters'] as List? ?? const [])
            NoteFilter.fromJson(e as Map),
        ],
        opened: {...(j['opened'] as Map? ?? const {}).cast<String, int>()},
        folders: [...(j['folders'] as List? ?? const []).cast<String>()],
        left: {...(j['left'] as Map? ?? const {}).cast<String, int>()},
        names: {
          for (final e in (j['names'] as Map? ?? const {}).entries)
            '${e.key}': [...e.value as List],
        },
        places: {
          for (final e in (j['places'] as Map? ?? const {}).entries)
            '${e.key}': SearchPlaces.fromJson(e.value),
        },
      );
    } catch (_) {
      return DayLog();
    }
  }
}

/// In a folder with a password, open now or not: such things are never in
/// the lists of what was done, opened or is to be sorted.
bool isSecret(Vault v, Node n) =>
    n.isLocked || v.path(n.parentId).any((a) => a.isLocked);

/// The last folders something was put in, for «Сюда же».
List<Node> lastFolders(Vault v, {int most = 3}) => [
  for (final id in v.log.folders)
    if (v.get(id) case final f?
        when f.isFolder && !v.isHidden(f) && !isSecret(v, f) && !v.isAgeOut(f))
      f,
].take(most).toList();

void keepFolder(Vault v, String? id) {
  final f = v.get(id);
  if (f == null || !f.isFolder || isSecret(v, f)) return;
  v.log.folders = [
    f.id,
    ...v.log.folders.where((x) => x != f.id),
  ].take(8).toList();
  unawaited(v.saveLog());
}

// ------------------------------------------------------------------- done

Object? _clean(Object? x) => x == null ? null : jsonDecode(jsonEncode(x));
bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

/// Fields that say nothing of what the user did.
const _own = {'updatedAt', 'data', 'id', 'type', 'createdAt'};

List<FieldChange> changesOf(
  Map<String, dynamic> was,
  Map<String, dynamic> now,
) {
  final out = <FieldChange>[];
  void look(Map a, Map b, bool data) {
    for (final k in {...a.keys, ...b.keys}.cast<String>()) {
      if (!data && _own.contains(k) || data && k == 'viewMode') continue;
      if (!_same(a[k], b[k])) {
        out.add(FieldChange(k, data, _clean(a[k]), _clean(b[k])));
      }
    }
  }

  look(was, now, false);
  look(was['data'] as Map? ?? const {}, now['data'] as Map? ?? const {}, true);
  return out;
}

/// Writes down what became of the notes [saved] holds as they were
/// ([Vault.remember]). Null = nothing changed, or it is not to be kept.
DayEntry? logChange(
  Vault v,
  String title,
  Map<String, Map<String, dynamic>> saved, {
  List<Node> made = const [],
}) {
  final notes = <String, List<FieldChange>>{};
  for (final e in saved.entries) {
    final n = v.get(e.key);
    if (n == null || v.isGuest(n)) continue;
    final from = v.get(e.value['parentId'] as String?);
    if (isSecret(v, n) || from != null && isSecret(v, from)) continue;
    final c = changesOf(e.value, n.toJson());
    if (c.isNotEmpty) notes[e.key] = c;
  }
  if (notes.isEmpty) return null;
  final now = v.clock();
  final entry = DayEntry(now, title, notes, made: [for (final n in made) n.id]);
  final old = now.subtract(const Duration(days: _logDays));
  v.log.entries = [
    entry,
    for (final x in v.log.entries.take(_logMost - 1))
      if (x.at.isAfter(old)) x,
  ];
  v.saveLog();
  return entry;
}

/// «Перенос в «Аниме»: Кит, Лис и ещё 3».
String movedWords(Vault v, List<String> ids, String? to) {
  final names = [
    for (final id in ids)
      if (v.get(id) != null) v.nameOf(id),
  ];
  return 'Перенос в «${v.get(to) == null ? 'Главная' : v.nameOf(to)}»: '
      '${names.take(3).join(', ')}'
      '${names.length > 3 ? ' и ещё ${names.length - 3}' : ''}';
}

/// What the log shows: nothing of folders with a password.
List<DayEntry> shownLog(Vault v) => [
  for (final e in v.log.entries)
    if (e.notes.keys.any((id) => v.get(id) != null) &&
        !e.notes.keys.any((id) {
          final n = v.get(id);
          return n != null && (isSecret(v, n) || v.isAgeOut(n));
        }))
      e,
];

/// Puts back what [e] changed, only where nothing was changed after it.
/// Returns how many notes were left as they are now.
Future<int> undoChange(Vault v, DayEntry e) async {
  var left = 0;
  // Files moved from note to note: all or nothing, or one would stay
  // without its owner.
  final files = e.notes.values.any((l) => l.any((c) => c.key == 'attachments'));
  bool stands(Node n, List<FieldChange> l) {
    final j = n.toJson();
    final d = j['data'] as Map? ?? const {};
    return l.every((c) => _same(_clean((c.inData ? d : j)[c.key]), c.now));
  }

  if (files) {
    final ok = e.notes.entries.every((x) {
      final n = v.get(x.key);
      return n != null && stands(n, x.value);
    });
    if (!ok) return e.notes.length;
  }
  for (final x in e.notes.entries) {
    final n = v.get(x.key);
    if (n == null) {
      left++;
      continue;
    }
    final j = jsonDecode(jsonEncode(n.toJson())) as Map<String, dynamic>;
    final d = (j['data'] as Map?)?.cast<String, dynamic>() ?? {};
    j['data'] = d;
    var skipped = false;
    for (final c in x.value) {
      final at = c.inData ? d : j;
      if (!_same(at[c.key], c.now)) {
        skipped = true;
      } else if (c.was == null) {
        at.remove(c.key);
      } else {
        at[c.key] = _clean(c.was);
      }
    }
    final old = Node.fromJson(j);
    final p = v.get(old.parentId);
    if (old.parentId != n.parentId &&
        old.parentId != null &&
        (p == null || v.isHidden(p) || !v.canMove(n.id, old.parentId))) {
      skipped = true;
      old.parentId = n.parentId;
    }
    if (skipped) left++;
    n
      ..parentId = old.parentId
      ..title = old.title
      ..tags = old.tags
      ..data = old.data
      ..text = old.text
      ..starred = old.starred
      ..pinned = old.pinned
      ..attachments = old.attachments;
    await v.save(n, touch: false);
  }
  if (left < e.notes.length) {
    for (final id in e.made) {
      final n = v.get(id);
      if (n != null && n.attachments.isEmpty && n.text.trim().isEmpty) {
        await v.trash(id);
      }
    }
    e.undone = true;
    v.notifyListeners();
    await v.saveLog();
  }
  return left;
}

/// Taken back another way («ОТМЕНИТЬ» at once): nothing to show.
void forgetChange(Vault v, DayEntry? e) {
  if (e != null && v.log.entries.remove(e)) v.saveLog();
}

// ----------------------------------------------------------------- recent

void addRecent(Vault v, Node n, {String file = '', String chapter = ''}) {
  if (n.isFolder || v.isGuest(n) || isSecret(v, n)) return;
  final r = RecentItem(n.id, v.clock(), file: file, chapter: chapter);
  v.log.opened[n.id] = v.clock().millisecondsSinceEpoch ~/ 60000;
  if (v.log.opened.length > 5000) {
    v.log.opened.removeWhere((id, _) => v.get(id) == null);
  }
  final top = v.log.recent.firstOrNull;
  // Opened again: back in «Продолжить».
  final back = v.log.left.containsKey(file.isEmpty ? n.id : file);
  if (back) v.log.left = {...v.log.left}..remove(file.isEmpty ? n.id : file);
  if (!back && top != null && top.sameAs(r) && top.chapter == r.chapter) return;
  v.log.recent = [
    r,
    for (final o in v.log.recent)
      if (!o.sameAs(r)) o,
  ].take(recentMost * 3).toList();
  v.saveLog();
}

typedef RecentShown = ({
  RecentItem item,
  Node note,
  Attachment? file,
  Chapter? chapter,
});

/// The last things opened that are still there to open.
List<RecentShown> recentOf(Vault v) {
  final out = <RecentShown>[];
  final off = v.hiddenMedia;
  for (final r in v.log.recent) {
    if (out.length == recentMost) break;
    final n = v.get(r.note);
    if (n == null || v.isHidden(n) || isSecret(v, n) || v.isAgeOut(n)) {
      continue;
    }
    final f = n.attachments.where((a) => a.id == r.file).firstOrNull;
    if (r.file.isNotEmpty &&
        (f == null || v.media.hidden.contains(f.id) || off.contains(f.id))) {
      continue;
    }
    final c = r.chapter.isEmpty
        ? null
        : chaptersOf(n).where((c) => c.id == r.chapter).firstOrNull;
    if (r.chapter.isNotEmpty && c == null) continue;
    out.add((item: r, note: n, file: f, chapter: c));
  }
  return out;
}
