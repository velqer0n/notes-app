/// What many notes share: the author, the artists, the language… written to
/// all of them at once, and given to what comes into a folder later.
library;

import 'dart:convert';

import 'author_of.dart';
import 'comic_name.dart' show comicLanguages;
import 'manga.dart' show chaptersOf;
import 'models.dart';
import 'templates.dart';
import 'vault.dart';

class CommonField {
  final String key, label;

  /// Several values in one note.
  final bool list;

  /// Only these can be put; the words are what is shown for them.
  final Map<String, String>? choice;
  const CommonField(this.key, this.label, {this.list = false, this.choice});
}

const commonFieldsOfAll = [
  CommonField('author', 'Автор / студия'),
  CommonField('artists', 'Художник', list: true),
  CommonField('translators', 'Перевод', list: true),
  CommonField('langs', 'Язык', list: true),
  CommonField('kind', 'Тип'),
  CommonField('genres', 'Жанры', list: true),
  CommonField('tags', 'Теги', list: true),
  CommonField('franchise', 'Серия, группа'),
  CommonField('status', 'Статус'),
  CommonField('year', 'Год'),
  CommonField(
    'mangaMode',
    'Как читать',
    choice: {'pages': 'Страницами', 'strip': 'Лентой'},
  ),
  CommonField(
    'mangaWay',
    'Куда листать страницы',
    choice: {'rtl': 'Справа налево', 'ltr': 'Слева направо'},
  ),
];

/// The kinds a selection may be of, each can be left out.
enum CommonKind {
  comics('Комиксы и книги'),
  stories('Рассказы'),
  photos('Фото'),
  screen('Аниме, фильмы, игры'),
  other('Остальное');

  final String label;
  const CommonKind(this.label);

  static CommonKind of(Node n) => switch (authoredKind(n)) {
    AuthoredKind.comic => comics,
    AuthoredKind.story => stories,
    AuthoredKind.photos => photos,
    null => n.data['template'] == 'title' ? screen : other,
  };
}

bool fieldSuits(CommonField f, Node n) => switch (f.key) {
  'tags' => true,
  'author' => CommonKind.of(n) != CommonKind.other,
  'mangaMode' || 'mangaWay' => chaptersOf(n).isNotEmpty,
  'artists' ||
  'translators' ||
  'langs' => CommonKind.of(n) == CommonKind.comics,
  _ => n.data['template'] == 'title',
};

List<String> commonValues(Node n, String key) => key == 'tags'
    ? n.tags
    : switch (n.data[key]) {
        final List l => [for (final x in l) '$x'],
        final x => ['${x ?? ''}'.trim()]..removeWhere((s) => s.isEmpty),
      };

/// All notes among [ids] and in the folders of them, without what is behind
/// a lock.
List<Node> commonNotes(Vault v, Iterable<String> ids) {
  final out = <String, Node>{};
  for (final id in ids) {
    final n = v.get(id);
    if (n == null) continue;
    for (final x in n.isFolder ? v.notesUnder(id) : [n]) {
      if (!x.isFolder && !v.isHidden(x) && !v.isClosed(x)) out[x.id] = x;
    }
  }
  return out.values.toList();
}

/// What [notes] have in [f] now, the frequent first; how many have nothing.
({List<(String, int)> values, int empty, int all}) commonNow(
  Iterable<Node> notes,
  CommonField f,
) {
  final by = <String, int>{};
  var empty = 0, all = 0;
  for (final n in notes) {
    if (!fieldSuits(f, n)) continue;
    all++;
    final l = commonValues(n, f.key);
    if (l.isEmpty) empty++;
    for (final x in l.toSet()) {
      by[x] = (by[x] ?? 0) + 1;
    }
  }
  return (
    values: [for (final e in by.entries) (e.key, e.value)]
      ..sort((a, b) => b.$2 != a.$2 ? b.$2 - a.$2 : a.$1.compareTo(b.$1)),
    empty: empty,
    all: all,
  );
}

/// What can be offered for [f]: what notes here have, then the usual ones.
List<String> commonOffers(Vault v, CommonField f) {
  final now = commonNow(v.inSight.where((n) => !n.isFolder), f);
  final usual = switch (f.key) {
    'langs' => comicLanguages.keys,
    'kind' => titleKinds,
    'genres' => genreSuggestions,
    'status' => titleStatuses,
    _ => const <String>[],
  };
  final had = <String>{};
  return [
    for (final x in [for (final (s, _) in now.values) s, ...usual])
      if (had.add(x.toLowerCase())) x,
  ];
}

typedef CommonDone = ({
  /// As they were, for taking it back.
  Map<String, ({Map<String, dynamic> data, List<String> tags})> was,

  /// Notes that have something else there and were left so.
  int kept,
});

/// Writes [values] (field → its values) to [notes]. Not [replace]: lists
/// grow, the rest is written only where nothing is.
Future<CommonDone> giveCommon(
  Vault v,
  Iterable<Node> notes,
  Map<String, List<String>> values, {
  bool replace = false,
}) async {
  final was = <String, ({Map<String, dynamic> data, List<String> tags})>{};
  final kept = <String>{};
  for (final n in notes) {
    final before = (
      data: jsonDecode(jsonEncode(n.data)) as Map<String, dynamic>,
      tags: [...n.tags],
    );
    var changed = false;
    for (final f in commonFieldsOfAll) {
      final to = values[f.key];
      if (to == null || to.isEmpty || !fieldSuits(f, n)) continue;
      final now = commonValues(n, f.key);
      final List<String> next;
      if (replace) {
        next = f.list ? to : [to.first];
      } else if (f.list) {
        final had = {for (final x in now) x.toLowerCase()};
        next = [
          ...now,
          for (final x in to)
            if (had.add(x.toLowerCase())) x,
        ];
      } else {
        if (now.isNotEmpty && now.first != to.first) kept.add(n.id);
        next = now.isEmpty ? [to.first] : now;
      }
      if (next.length == now.length &&
          Iterable.generate(next.length).every((i) => next[i] == now[i])) {
        continue;
      }
      changed = true;
      if (f.key == 'tags') {
        n.tags = next;
      } else {
        n.data[f.key] = f.list ? next : next.first;
      }
    }
    if (!changed) continue;
    was[n.id] = before;
    await v.save(n, touch: false);
  }
  return (was: was, kept: kept.length);
}

Future<void> takeCommonBack(Vault v, CommonDone done) async {
  for (final MapEntry(:key, :value) in done.was.entries) {
    final n = v.get(key);
    if (n == null) continue;
    // Only what was written: something else may have changed since.
    for (final f in commonFieldsOfAll) {
      if (f.key == 'tags') continue;
      final x = value.data[f.key];
      x == null ? n.data.remove(f.key) : n.data[f.key] = x;
    }
    n.tags = value.tags;
    await v.save(n, touch: false);
  }
}

/// What [folder] gives to comics that come into it.
Map<String, List<String>> givenBy(Node folder) => {
  if (folder.str('author').trim() case final a when a.isNotEmpty) 'author': [a],
  if (folder.data['give'] case final Map m)
    for (final e in m.entries)
      '${e.key}': [for (final x in e.value as List) '$x'],
};

/// [folder] leaves its place: what it has from the folders over it becomes
/// its own. Not saved here.
void giveFromAbove(Vault v, Node folder) {
  final all = givenBy(folder);
  final had = all.length;
  for (final f in v.path(folder.parentId).reversed) {
    if (!f.isFolder) continue;
    for (final e in givenBy(f).entries) {
      if (e.value.isNotEmpty) all.putIfAbsent(e.key, () => e.value);
    }
  }
  if (all.length == had) return;
  if (all.remove('author') case final a? when a.isNotEmpty) {
    folder.data['author'] = a.first;
  }
  if (all.isNotEmpty) folder.data['give'] = all;
}

Future<void> setGiven(
  Vault v,
  Node folder,
  Map<String, List<String>> values,
) async {
  final author = values['author']?.firstOrNull ?? '';
  final rest = {...values}
    ..remove('author')
    ..removeWhere((_, l) => l.isEmpty);
  author.isEmpty
      ? folder.data.remove('author')
      : folder.data['author'] = author;
  rest.isEmpty ? folder.data.remove('give') : folder.data['give'] = rest;
  await v.save(folder, touch: false);
}

/// Fills what is empty in [n], new in a folder that gives something; the
/// nearest folder goes first. [suited]: only what its kind has, for a note
/// that is no comic just made. Not saved here; whether anything changed.
bool fillFromFolders(Vault v, Node n, {bool suited = false}) {
  var changed = false;
  for (final f in v.path(n.parentId).reversed) {
    if (!f.isFolder) continue;
    for (final MapEntry(:key, :value) in givenBy(f).entries) {
      final field = commonFieldsOfAll.where((x) => x.key == key).firstOrNull;
      if (field == null ||
          value.isEmpty ||
          commonValues(n, key).isNotEmpty ||
          suited && !fieldSuits(field, n)) {
        continue;
      }
      changed = true;
      if (key == 'tags') {
        n.tags = [...value];
      } else {
        n.data[key] = field.list ? [...value] : value.first;
      }
    }
  }
  return changed;
}

/// The same for a note that is there, and saved.
Future<void> takeGiven(Vault v, Node n) async {
  if (v.get(n.id) != null && fillFromFolders(v, n, suited: true)) {
    await v.save(n, touch: false);
  }
}

/// [ids] were moved into a folder: what it gives goes to those of them, and
/// in them, that have nothing there. How many; as they were is added to
/// [saved], for taking it back.
Future<int> giveMoved(
  Vault v,
  Iterable<String> ids,
  Map<String, Map<String, dynamic>> saved,
) async {
  final at = ids.map(v.get).nonNulls.firstOrNull;
  if (at == null || !v.path(at.parentId).any((f) => givenBy(f).isNotEmpty)) {
    return 0;
  }
  var count = 0;
  for (final n in commonNotes(v, ids)) {
    final c = n.clone();
    if (!fillFromFolders(v, c, suited: true)) continue;
    saved.putIfAbsent(n.id, () => jsonClone(n.toJson()));
    n
      ..data = c.data
      ..tags = c.tags;
    await v.save(n, touch: false);
    count++;
  }
  return count;
}
