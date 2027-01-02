import 'dart:convert';

import 'package:archive/archive_io.dart' show Sha256;

import 'models.dart';
import 'pack_merge.dart';
import 'relations.dart';

/// Updating a note that came from a pack with the same note of a newer
/// pack. The pack leaves a trace of what it brought (`packBase`: short
/// hashes per field, section and relation, the ids of its files), so what
/// the user changed since is told from what the pack wrote: the first is
/// kept, the second becomes what the new pack says, gone parts included.
///
/// Packs older than that trace are helped by the new one: it carries the
/// trace of its predecessor (`base` in the body, see [packTrace] with
/// [loose]), made without file and note ids, which differ on every phone.
const packBaseKey = 'packBase';

/// Files taken out of a note only for the room they took: names and prints.
/// A pack given again may bring them back, if the user wants it.
const freedKey = 'freed';

void markFreed(Node n, Iterable<Attachment> files) => n.data[freedKey] = {
  ...?(n.data[freedKey] as List?),
  for (final a in files) ...{a.name, ?a.sha},
}.toList();

const _own = {
  packBaseKey,
  'packAt',
  'gallery',
  'photoId',
  'relations',
  'sections',
  'anchor',
  freedKey,
};
const _joined = {'aliases', 'traits', 'genres'};

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// [x] with its map keys in order, without empty parts; [loose] also drops
/// ids.
Object? _canon(Object? x, bool loose) => switch (x) {
  String s => s.trim().isEmpty || (loose && _uuid.hasMatch(s)) ? null : s,
  List l => switch ([for (final e in l) ?_canon(e, loose)]) {
    [] => null,
    final r => r,
  },
  Map m => () {
    final keys = [for (final k in m.keys) '$k']..sort();
    final r = {
      for (final k in keys)
        if (!(loose && _uuid.hasMatch(k))) k: ?_canon(m[k], loose),
    };
    return r.isEmpty ? null : r;
  }(),
  _ => x,
};

String? _hash(Object? x, bool loose) {
  final c = _canon(x, loose);
  if (c == null) return null;
  return base64Encode(Sha256.of(utf8.encode(jsonEncode(c)))).substring(0, 10);
}

/// Keeps repeated keys apart: «Итог», «Итог#2».
Map<String, T> _keyed<T>(Iterable<T> l, String Function(T) key) {
  final out = <String, T>{};
  for (final x in l) {
    final k = key(x);
    var kk = k;
    for (var i = 2; out.containsKey(kk); i++) {
      kk = '$k#$i';
    }
    out[kk] = x;
  }
  return out;
}

Map<String, Map> _sections(Node n) => _keyed(
  ((n.data['sections'] as List?) ?? const []).whereType<Map>(),
  (s) => packNorm('${s['title']}'),
);

typedef LidOf = String? Function(String id);

Map<String, Relation> _relations(Node n, bool loose, LidOf lidOf) => _keyed(
  n.relations,
  (r) => '${r.type}|${loose ? lidOf(r.targetId) ?? '?' : r.targetId}',
);

String? _sectionHash(Map s, bool loose) => _hash({...s}..remove('id'), loose);
String? _relationHash(Relation r, bool loose) => _hash(
  {...r.toJson()}
    ..remove('id')
    ..remove('targetId'),
  loose,
);

/// The trace of [n] as the pack brought it. [parent]: its folder's name.
Map<String, dynamic> packTrace(
  Node n, {
  required String parent,
  bool loose = false,
  required LidOf lidOf,
}) => {
  'n': n.title,
  'p': packNorm(parent),
  't': [...n.tags],
  'k': {
    for (final e in n.data.entries)
      if (!_own.contains(e.key)) e.key: ?_hash(e.value, loose),
  },
  's': {
    for (final e in _sections(n).entries) e.key: _sectionHash(e.value, loose),
  },
  'r': {
    for (final e in _relations(n, loose, lidOf).entries)
      e.key: _relationHash(e.value, loose),
  },
  if (!loose) ...{
    'a': [for (final a in n.attachments) a.id],
    'h': [for (final a in n.attachments) ?a.sha],
    'f': [for (final a in n.attachments) a.name],
    'c': ?n.gallery.firstOrNull,
  },
};

/// Three-way: the pack's parts in its order, the user's where they changed
/// them, theirs that the pack never had after; what they took out stays out.
List<T> _join<T>(
  Map<String, T> mine,
  Map<String, T> incoming,
  Map? base,
  String? Function(T) hash,
) {
  bool changed(String k) =>
      !mine.containsKey(k) || base![k] != hash(mine[k] as T);
  final out = <T>[];
  for (final e in incoming.entries) {
    if (base == null || !base.containsKey(e.key)) {
      // New in this pack; the user may have added the same one.
      out.add(
        mine.containsKey(e.key) && base != null ? mine[e.key] as T : e.value,
      );
    } else if (!changed(e.key)) {
      out.add(e.value);
    } else if (mine.containsKey(e.key)) {
      out.add(mine[e.key] as T);
    }
  }
  for (final e in mine.entries) {
    if (incoming.containsKey(e.key)) continue;
    if (base == null || !base.containsKey(e.key) || changed(e.key)) {
      out.add(e.value);
    }
  }
  return out;
}

/// Whether the note itself was made by a pack, not a user's own one a pack
/// added to: a pack makes its notes in one go, right before its save time.
bool packMade(Node n) => switch (n.data['packAt']) {
  final int at => at - n.createdAt.millisecondsSinceEpoch < 2 * 3600 * 1000,
  _ => false,
};

/// A file edited in this note alone has an id of its own while the pack
/// speaks of the untouched one: in this note the edited one is meant.
void _standIns(Node into, Node incoming) {
  final mine = {for (final a in into.attachments) a.id};
  final to = <String, Attachment>{};
  for (final e in into.attachments) {
    if (!e.edited || incoming.attachments.any((a) => a.id == e.id)) continue;
    for (final a in incoming.attachments) {
      if (!mine.contains(a.id) &&
          (a.id == e.orig || (a.sha != null && a.sha == e.was))) {
        to[a.id] = e;
      }
    }
  }
  _swap(incoming, to);
}

/// The same picture twice in one note, under two names: whose id is whose
/// was told by the content alone. The user's own one is found by its name,
/// so that the other, thrown out, does not come back as this one.
void _twins(Node into, Node incoming) {
  final count = <String, int>{};
  for (final a in incoming.attachments) {
    if (a.sha case final s?) count[s] = (count[s] ?? 0) + 1;
  }
  final ids = {for (final a in incoming.attachments) a.id: a.id};
  for (final m in into.attachments) {
    if ((count[m.sha] ?? 0) < 2) continue;
    for (final a in incoming.attachments) {
      if (a.sha != m.sha || a.kind != m.kind || a.name != m.name) continue;
      final now = ids[a.id]!;
      if (now == m.id) break;
      for (final e in ids.entries.toList()) {
        if (e.value == m.id) ids[e.key] = now;
      }
      ids[a.id] = m.id;
      break;
    }
  }
  _swap(incoming, {
    for (final a in incoming.attachments)
      if (ids[a.id] != a.id)
        a.id: Attachment.fromJson({...a.toJson(), 'id': ids[a.id]}),
  });
}

/// Other files in the place of those of [incoming], wherever it names them.
void _swap(Node incoming, Map<String, Attachment> to) {
  if (to.isEmpty) return;
  Object? swap(Object? x) => switch (x) {
    String s => to[s]?.id ?? s,
    List l => [for (final e in l) swap(e)],
    Map m => {for (final e in m.entries) '${e.key}': swap(e.value)},
    _ => x,
  };
  final data = (swap(incoming.data) as Map).cast<String, dynamic>();
  incoming.data
    ..clear()
    ..addAll(data);
  incoming.attachments = [for (final a in incoming.attachments) to[a.id] ?? a];
}

/// Names of the files the user threw out of [into] since the pack brought
/// them: the same moment of an episode, cut anew, is another file under the
/// same name. A trace without names is helped by the new pack's list of what
/// its predecessor had (`f` of [before]).
Set<String> _lostNames(Node into, Map? exact, Map? before) {
  final brought = (exact?['a'] as List?) ?? const [];
  final here = {for (final a in into.attachments) a.id};
  if (brought.every(here.contains)) return const {};
  final own = exact?['f'] as List?;
  final names = {for (final a in into.attachments) a.name};
  final gone = own != null && own.length == brought.length
      ? {
          for (final (i, id) in brought.indexed)
            if (!here.contains(id)) '${own[i]}',
        }
      : {for (final f in (before?['f'] as List?) ?? const []) '$f'};
  return gone.difference(names);
}

/// Brings [into] to what [incoming] (the same note of a newer pack) says,
/// keeping what the user changed. [before]: the trace of the previous pack
/// when [into] has none. [liked]: files the user put in albums or hearts;
/// they stay. [parentOf] names a note's folder. Returns whether the user
/// had changed the note (its old text is then worth a version).
bool updateFromPack(
  Node into,
  Node incoming, {
  Map? before,
  Set<String> liked = const {},
  bool freed = false,
  required String Function(Node) parentOf,
  required LidOf lidOf,
}) {
  _standIns(into, incoming);
  _twins(into, incoming);
  final touched = !packUntouched(into);
  final exact = into.data[packBaseKey] as Map?;
  // One with the names of files alone says nothing of the texts.
  final base = exact ?? (before?['n'] == null ? null : before);
  final loose = exact == null;
  final packAt = into.data['packAt'];
  Map? part(String k) => base?[k] as Map?;

  // Fields.
  final data = <String, dynamic>{};
  final mineKept = <Object?>[];
  final keys = part('k');
  for (final k in {...incoming.data.keys, ...into.data.keys}) {
    if (_own.contains(k)) continue;
    final mine = into.data[k];
    final fresh = incoming.data[k];
    final changed = base != null
        ? _hash(mine, loose) != (keys == null ? null : keys[k])
        : !incoming.data.containsKey(k) && touched;
    if (!changed || k == 'lid' || k == 'sourceId') {
      if (fresh != null) data[k] = fresh;
    } else if (_joined.contains(k) && mine is List && fresh is List) {
      data[k] = [
        ...mine,
        for (final x in fresh)
          if (!mine.contains(x)) x,
      ];
    } else if (into.data.containsKey(k)) {
      data[k] = mine;
      mineKept.add(mine);
    }
  }
  data['template'] ??= into.data['template'];
  if (incoming.data['anchor'] == true) data['anchor'] = true;

  final mySections = _sections(into);
  final sections = _join<Map>(
    mySections,
    _sections(incoming),
    part('s'),
    (s) => _sectionHash(s, loose),
  );
  if (sections.isNotEmpty) data['sections'] = sections;
  mineKept.addAll(sections.where((s) => mySections.values.any((m) => m == s)));
  final relations = _join<Relation>(
    _relations(into, loose, lidOf),
    _relations(incoming, loose, lidOf),
    part('r'),
    (r) => _relationHash(r, loose),
  );

  // Files. One the user edited only here stands for the one it was.
  final edited = {
    for (final a in into.attachments)
      if (a.edited) a.id: a,
  };
  final baseIds = (exact?['a'] as List?)?.toSet();
  final baseSha = ((exact?['h'] as List?) ?? const []).toSet();
  bool fromPack(Attachment a) => baseIds != null
      ? baseIds.contains(a.id)
      : packMade(into)
      ? a.createdAt.millisecondsSinceEpoch <= (packAt as int)
      : !touched;
  final myIds = {for (final a in into.attachments) a.id};
  final mySha = {for (final a in into.attachments) ?a.sha};
  final back = freed ? {...?(into.data[freedKey] as List?)} : const <Object?>{};
  final lost = _lostNames(into, exact, before);
  final bring = [
    for (final a in incoming.attachments)
      // One the user threw out of the note does not come back, cut anew
      // or not.
      if (myIds.contains(a.id) ||
          back.contains(a.name) ||
          back.contains(a.sha) ||
          !lost.contains(a.name) &&
              (a.sha == null ||
                  !baseSha.contains(a.sha) ||
                  mySha.contains(a.sha)))
        edited[a.id] ?? a,
  ];
  final brought = {for (final a in bring) a.id};
  final names = {for (final a in bring) '${a.kind.name}|${a.name}'};
  final used = jsonEncode(mineKept);
  final own = [
    for (final a in into.attachments)
      if (!brought.contains(a.id) &&
          (a.edited ||
              !fromPack(a) ||
              used.contains(a.id) ||
              (liked.contains(a.id) &&
                  !names.contains('${a.kind.name}|${a.name}'))))
        a,
  ];
  final ownIds = {for (final a in own) a.id};
  final myGallery = into.gallery;
  final cover = myGallery.firstOrNull;
  final ownPhotos = [
    for (final id in myGallery)
      if (ownIds.contains(id)) id,
  ];
  final packPhotos = [
    for (final id in incoming.gallery)
      if (brought.contains(id)) id,
  ];
  final gallery = cover != null && ownIds.contains(cover)
      ? [...ownPhotos, ...packPhotos]
      : [...packPhotos, ...ownPhotos];
  if (cover != null && exact?['c'] != cover && exact != null) {
    if (gallery.remove(cover)) gallery.insert(0, cover);
  }

  // Name, marks, place.
  if (base == null || into.title == base['n']) into.title = incoming.title;
  final baseTags = ((base?['t'] as List?) ?? const []).toSet();
  into.tags = {
    ...incoming.tags,
    for (final t in into.tags)
      if (!baseTags.contains(t)) t,
  }.toList();
  if (base != null && packNorm(parentOf(into)) == base['p']) {
    into.parentId = incoming.parentId;
  }

  final away = into.data[freedKey];
  into.data
    ..clear()
    ..addAll(data)
    ..addAll({if (!freed && away != null) freedKey: away})
    ..[packBaseKey] = incoming.data[packBaseKey]
    ..['packAt'] = incoming.data['packAt'];
  into.attachments = [...bring, ...own];
  if (relations.isNotEmpty) into.relations = relations;
  into.gallery = gallery;
  if (!touched) into.updatedAt = incoming.updatedAt;
  return touched;
}
