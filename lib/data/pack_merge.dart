import 'models.dart';
import 'relations.dart';
import 'vault.dart';

/// Packs made to add to a title the user already has (the Bleach lore:
/// characters, battles, techniques). Their title note is marked
/// `anchor: true`; on import it is matched to the user's own title, the
/// pack's root folder to that title's folder, and every note with a
/// `lid` (stable id given by the pack) to the note that came from an
/// earlier import, so a second pack updates instead of doubling.
/// Characters the user made themselves are matched by name.
class PackMatch {
  /// Old (pack) id → note already in the vault.
  final Map<String, Node> existing = {};
  Node? anchor;
}

String _norm(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'[^a-zа-я0-9]+'), ' ')
    .trim();

Map<String, dynamic> _data(Map<String, dynamic> j) =>
    ((j['data'] as Map?) ?? const {}).cast<String, dynamic>();

Set<String> _names(String title, Map<String, dynamic> data) => {
  _norm(title),
  for (final a in (data['aliases'] as List?) ?? const [])
    if (a is String) _norm(a),
}..remove('');

/// Finds what the pack's notes ([raw], root [rootOld]) stand for in [v].
PackMatch matchPack(Vault v, List<Map<String, dynamic>> raw, String rootOld) {
  final m = PackMatch();
  // A deleted folder marks only itself: what lay inside must not be taken
  // for notes that are here, or the pack would fill them in the trash.
  final live = [
    for (final n in v.all)
      if (!v.isHidden(n)) n,
  ];
  final aj = raw.where((j) => _data(j)['anchor'] == true).firstOrNull;
  if (aj == null) return m;
  final ad = _data(aj);
  final shiki = ad['shiki'];
  final names = _names('${aj['title']}', ad);
  Node? title;
  for (final n in live) {
    if (n.data['template'] != 'title') continue;
    if (shiki is String && n.data['shiki'] == shiki) {
      title = n;
      break;
    }
    if (title == null &&
        names.intersection(_names(n.title, n.data)).isNotEmpty) {
      title = n;
    }
  }
  if (title == null) return m;
  m.anchor = title;
  m.existing['${aj['id']}'] = title;
  final home = v.get(title.parentId ?? '');
  if (home != null && home.isFolder) m.existing[rootOld] = home;

  final byLid = <String, Node>{
    for (final n in live)
      if (n.data['lid'] is String) n.data['lid'] as String: n,
  };
  // The title's own characters, by every name they go by.
  final people = <String, Node>{};
  for (final n in live) {
    if (n.data['template'] != 'character' || n.data['lid'] is String) continue;
    if (n.data['sourceId'] != title.id && n.parentId != home?.id) continue;
    for (final k in _names(n.title, n.data)) {
      people.putIfAbsent(k, () => n);
    }
  }
  final byId = {for (final j in raw) '${j['id']}': j};
  // Parents first, so a folder is matched inside an already matched one.
  final order = <Map<String, dynamic>>[];
  final seen = <String>{};
  void add(Map<String, dynamic> j) {
    if (!seen.add('${j['id']}')) return;
    final p = byId['${j['parentId']}'];
    if (p != null) add(p);
    order.add(j);
  }

  raw.forEach(add);
  for (final j in order) {
    final id = '${j['id']}';
    if (m.existing.containsKey(id)) continue;
    final d = _data(j);
    final lid = d['lid'];
    Node? hit = lid is String ? byLid[lid] : null;
    if (hit == null && d['template'] == 'character') {
      for (final k in _names('${j['title']}', d)) {
        hit = people[k];
        if (hit != null) break;
      }
    }
    if (hit == null && j['type'] == 'folder') {
      final parent = m.existing['${j['parentId']}'];
      if (parent != null) {
        hit = live
            .where(
              (n) =>
                  n.isFolder &&
                  n.parentId == parent.id &&
                  _norm(n.title) == _norm('${j['title']}'),
            )
            .firstOrNull;
      }
    }
    if (hit != null) m.existing[id] = hit;
  }
  return m;
}

/// Whether [n] came from a pack and was not changed since: then a newer
/// pack may replace it whole. The pack's save time is kept in `packAt`;
/// notes from packs older than that mark count as untouched while they
/// were last saved within minutes of being made (a pack builds its
/// notes in one go, a user edits them later).
bool packUntouched(Node n) {
  if (n.data['lid'] is! String) return false;
  final at = n.data['packAt'];
  if (at is int) return n.updatedAt.millisecondsSinceEpoch == at;
  return n.updatedAt.difference(n.createdAt).inMinutes < 10;
}

/// Marks a note as it came from a pack, for [packUntouched].
void markFromPack(Node n) {
  if (n.data['lid'] is String) {
    n.data['packAt'] = n.updatedAt.millisecondsSinceEpoch;
  }
}

/// Adds what [incoming] brings to [into] without overwriting what the
/// user wrote: empty fields are filled, sections and relations that are
/// not there yet are added, lists of names and marks are joined. Photos
/// and clips it lacks are added after its own. A pack note the user never
/// touched ([packUntouched]) is replaced by the newer one instead.
/// Returns whether anything changed.
bool mergeInto(Node into, Node incoming) {
  if (packUntouched(into) && incoming.data['lid'] == into.data['lid']) {
    final keep = into.data['template'];
    into.data
      ..clear()
      ..addAll(incoming.data);
    into.data['template'] ??= keep;
    into.title = incoming.title;
    into.attachments = incoming.attachments;
    into.tags = {...into.tags, ...incoming.tags}.toList();
    into.updatedAt = incoming.updatedAt;
    markFromPack(into);
    return true;
  }
  var changed = false;
  final d = into.data;
  bool empty(Object? x) =>
      x == null ||
      (x is String && x.trim().isEmpty) ||
      (x is List && x.isEmpty) ||
      (x is Map && x.isEmpty);
  final hasPhoto = into.gallery.isNotEmpty;
  for (final e in incoming.data.entries) {
    final k = e.key;
    final x = e.value;
    if (k == 'anchor') continue;
    if (k == 'gallery' || k == 'photoId') {
      if (!hasPhoto) {
        d[k] = x;
        changed = true;
      }
      continue;
    }
    if (k == 'relations' && x is List) {
      final have = into.relations;
      final key = {for (final r in have) '${r.type}|${r.targetId}'};
      final add = [
        for (final r in x)
          if (r is Map && !key.contains('${r['type']}|${r['targetId']}')) r,
      ];
      if (add.isNotEmpty) {
        d['relations'] = [...?(d['relations'] as List?), ...add];
        changed = true;
      }
      continue;
    }
    if (k == 'sections' && x is List) {
      final have = ((d['sections'] as List?) ?? const [])
          .whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s))
          .toList();
      var touched = false;
      for (final s in x.whereType<Map>()) {
        final i = have.indexWhere(
          (h) => _norm('${h['title']}') == _norm('${s['title']}'),
        );
        if (i < 0) {
          have.add(Map<String, dynamic>.from(s));
          touched = true;
        } else if (empty(have[i]['text']) &&
            empty(have[i]['blocks']) &&
            !(empty(s['text']) && empty(s['blocks']))) {
          have[i] = Map<String, dynamic>.from(s);
          touched = true;
        }
      }
      if (touched) {
        d['sections'] = have;
        changed = true;
      }
      continue;
    }
    if ((k == 'aliases' || k == 'traits' || k == 'genres') &&
        x is List &&
        d[k] is List) {
      final cur = List.of(d[k] as List);
      for (final a in x) {
        if (!cur.contains(a)) {
          cur.add(a);
          changed = true;
        }
      }
      d[k] = cur;
      continue;
    }
    if (empty(d[k]) && !empty(x)) {
      d[k] = x;
      changed = true;
    }
  }
  // Photos, clips and sounds the note does not have yet are added after
  // the user's own (the same file by name and size is not doubled); the
  // user's photos stay first.
  String same(Attachment a) => '${a.kind.name}|${a.name}|${a.size}';
  final ids = {for (final a in into.attachments) a.id};
  final have = {for (final a in into.attachments) same(a)};
  final add = [
    for (final a in incoming.attachments)
      if (!ids.contains(a.id) && have.add(same(a))) a,
  ];
  if (add.isNotEmpty) {
    final added = {for (final a in add) a.id};
    into.attachments = [...into.attachments, ...add];
    if (hasPhoto) {
      into.gallery = [
        ...into.gallery,
        for (final id in incoming.gallery)
          if (added.contains(id)) id,
      ];
    }
    changed = true;
  }
  for (final t in incoming.tags) {
    if (!into.tags.contains(t)) {
      into.tags = [...into.tags, t];
      changed = true;
    }
  }
  return changed;
}
