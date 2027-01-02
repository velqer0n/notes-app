/// What the user said of the photos and notes of a pack, kept beside the
/// notes and not in them: hearts, albums, who is where, age marks, places in
/// videos. Goes along when the user wants it so.
library;

import 'ages.dart';
import 'media_library.dart';
import 'models.dart';
import 'vault.dart';

/// The marks of [nodes] and their files, null when there are none. Nothing
/// is told of what is behind a password elsewhere.
Map<String, dynamic>? marksToSend(Vault v, Iterable<Node> nodes) {
  final m = v.media;
  final inside = {for (final n in nodes) n.id};
  final files = {
    for (final n in nodes)
      for (final a in n.attachments) a.id,
  };
  bool open(String id) {
    final n = v.get(id);
    return n == null || inside.contains(id) || !v.isInLocked(n);
  }

  Map<String, List<String>> people(Map<String, Set<String>> from) => {
    for (final e in from.entries)
      if (files.contains(e.key))
        if (e.value.where(open).toList() case final l when l.isNotEmpty)
          e.key: l,
  };
  final albums = [
    for (final a in m.albums)
      if (!a.isLocked)
        if ([
              for (final r in a.items)
                if (files.contains(r.att) && inside.contains(r.node))
                  r.toJson(),
            ]
            case final l when l.isNotEmpty || m.filesOf(a).any(files.contains))
          {
            'name': a.name,
            'kind': a.kind,
            'items': l,
            if (files.contains(a.cover)) 'cover': a.cover,
            if (a.pinned) 'pinned': true,
            if (a.gathers) ...{
              'who': a.who.where(open).toList(),
              'whoAll': a.whoAll,
              'out': a.out.where(files.contains).toList(),
              'own': a.own.where(files.contains).toList(),
            },
          },
  ];
  final who = people(m.who), not = people(m.whoNot);
  final said = {
    for (final l in [...who.values, ...not.values]) ...l,
    for (final a in albums) ...?(a['who'] as List<String>?),
  };
  final out = <String, dynamic>{
    'fav': m.favorites.where(files.contains).toList(),
    'hide': m.hidden.where(files.contains).toList(),
    'albums': albums,
    'who': who,
    'whoNot': not,
    'whoNames': {
      for (final id in said) id: m.whoNames[id] ?? v.get(id)?.title ?? '',
    },
    'resume': {
      for (final e in m.resume.entries)
        if (files.contains(e.key)) e.key: e.value,
    },
    'marks': {
      for (final e in m.marks.entries)
        if (files.contains(e.key)) e.key: e.value,
    },
    'ages': {
      for (final e in m.ages.entries)
        if (files.contains(e.key)) e.key: e.value.toJson(),
    },
    'ageNotes': {
      for (final e in m.ageNotes.entries)
        if (inside.contains(e.key)) e.key: e.value.index,
    },
  }..removeWhere((_, x) => x is Map && x.isEmpty || x is List && x.isEmpty);
  return out.isEmpty ? null : out;
}

/// Puts [sent] on what has come in; [file] and [note]: what an id of the
/// pack is called here, null when it did not come. What is said here already
/// stays. Not saved here; whether anything changed.
bool takeMarks(
  Vault v,
  Object? sent,
  String? Function(String id) file,
  String? Function(String id) note,
) {
  if (sent is! Map) return false;
  final m = v.media;
  Map<Object?, Object?> map(String k) => switch (sent[k]) {
    final Map x => x,
    _ => const {},
  };
  List<String> words(Object? x) =>
      x is List ? [...x.whereType<String>()] : const [];

  m.favorites.addAll([for (final x in words(sent['fav'])) ?file(x)]);
  m.hidden.addAll([for (final x in words(sent['hide'])) ?file(x)]);

  // One known here only by name is the one of that name here.
  final names = map('whoNames');
  final met = <String, String?>{};
  String? person(String id) => met.putIfAbsent(id, () {
    if (note(id) case final n?) return n;
    final name = '${names[id] ?? ''}';
    if (v.get(id) != null || m.whoNames.containsKey(id)) return id;
    if (name.isEmpty) return null;
    for (final e in m.whoNames.entries) {
      if (e.value == name) return e.key;
    }
    return id;
  });
  void people(String key, Map<String, Set<String>> to) {
    for (final e in map(key).entries) {
      final f = file('${e.key}');
      if (f == null) continue;
      for (final x in words(e.value)) {
        final w = person(x);
        if (w == null) continue;
        (to[f] ??= {}).add(w);
        m.whoNames.putIfAbsent(w, () => '${names[x] ?? ''}');
      }
    }
  }

  people('who', m.who);
  people('whoNot', m.whoNot);

  for (final e in map('resume').entries) {
    if (e.value case final int at) {
      if (file('${e.key}') case final f?) m.resume.putIfAbsent(f, () => at);
    }
  }
  for (final e in map('marks').entries) {
    if (e.value case final List l) {
      if (file('${e.key}') case final f?) {
        m.marks.putIfAbsent(f, () => [...l.whereType<int>()]);
      }
    }
  }
  for (final e in map('ages').entries) {
    final f = file('${e.key}'), a = AgeMark.fromJson(e.value);
    if (f == null || a == null) continue;
    final had = m.ages[f];
    if (had == null || had.by != AgeBy.own && a.by == AgeBy.own) m.ages[f] = a;
  }
  for (final e in map('ageNotes').entries) {
    final n = note('${e.key}'), i = e.value;
    if (n == null || i is! int || i < 0 || i >= Age.values.length) continue;
    m.ageNotes.putIfAbsent(n, () => Age.values[i]);
  }

  for (final j in sent['albums'] is List ? sent['albums'] as List : const []) {
    if (j is! Map) continue;
    final name = '${j['name'] ?? ''}', kind = '${j['kind'] ?? 'album'}';
    final items = [
      for (final r in j['items'] is List ? j['items'] as List : const [])
        if (r is List && r.length == 2)
          if ((note('${r[0]}'), file('${r[1]}')) case (final n?, final f?))
            MediaRef(n, f),
    ];
    final who = [for (final x in words(j['who'])) ?person(x)];
    if (items.isEmpty && who.isEmpty) continue;
    var a = m.albums
        .where((a) => !a.isLocked && a.name == name && a.kind == kind)
        .firstOrNull;
    if (a == null) {
      a = MediaAlbum(
        id: newId(),
        name: name,
        kind: kind,
        who: who,
        whoAll: j['whoAll'] == true,
        pinned: j['pinned'] == true,
        cover: j['cover'] is String ? file(j['cover'] as String) : null,
      );
      m.albums.add(a);
    }
    final had = {for (final r in a.items) r.att};
    a.items.addAll([
      for (final r in items)
        if (had.add(r.att)) r,
    ]);
    a.out.addAll([for (final x in words(j['out'])) ?file(x)]);
    a.own.addAll([for (final x in words(j['own'])) ?file(x)]);
  }
  return true;
}
