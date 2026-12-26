// Builds the Bleach: Thousand-Year Blood War lore (characters, squads,
// techniques, battles) as a .notty folder file that adds itself to the
// user's own "Блич" title on import. Data: tool/lore/bleach/*.json,
// translated by hand from the Bleach Fandom wiki. Photos come from the
// wiki too; download them first (see tool/lore/bleach/README.md), then:
//   BLEACH_IMG=/path/to/img flutter test tool/bleach_pack_test.dart
// Checks of the data come first: tool/lore/check_data.py.
// Output: build/Блич_ТКВ.notty, password below.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/fights.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/relations.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

const packPassword = '1';

List<Map<String, dynamic>> _load(String name) {
  final list = (jsonDecode(
    File('tool/lore/bleach/$name.json').readAsStringSync(),
  ) as List).cast<Map<String, dynamic>>();
  final key = const {
    'characters': 'ch',
    'techniques': 'te',
    'events': 'ev',
  }[name];
  if (key == null) return list;
  for (final x in list) {
    _withMedia(x, _media['$key:${x['id']}']);
  }
  return list;
}

/// media.json (tool/lore/attach_media.py): frames and clips cut from the
/// episodes, per note.
final Map<String, dynamic> _media = () {
  final f = File('tool/lore/bleach/media.json');
  return f.existsSync()
      ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic>
      : <String, dynamic>{};
}();

/// Only the user's own episodes once they hold something for the note:
/// their frames and clips take the place of every picture, animation and
/// sound from the internet (wiki, Sakugabooru, Tenor, myinstants). A note
/// with nothing cut yet keeps those until its episodes are.
void _withMedia(Map<String, dynamic> x, Map<String, dynamic>? m) {
  if (m == null) return;
  final frames = _strs(m['imgs']);
  final clips = _strs(m['clips']);
  // The owner's own voice from the episodes; a sound from the internet
  // stays only while there is none.
  final voices = m['audio'] as List? ?? const [];
  if (voices.isNotEmpty) x['audio'] = voices;
  if (frames.isEmpty && clips.isEmpty) return;
  x['imgs'] = frames;
  x['clips'] = clips;
  if (x['phases'] == null && m['phases'] != null) x['phases'] = m['phases'];
}

/// The cour an episode is in: folders of battles follow the user's parts.
String _part(int ep) => switch (ep) {
  <= 13 => 'Часть 1 · серии 1–13',
  <= 26 => 'Часть 2 · серии 14–26',
  <= 40 => 'Часть 3 · серии 27–40',
  _ => 'Часть 4 · серии 41–50',
};

List<Map<String, dynamic>> _loadOr(String name) =>
    File('tool/lore/bleach/$name.json').existsSync() ? _load(name) : const [];

List<String> _strs(Object? x) => [
  for (final e in (x as List?) ?? const []) '$e',
];

final _frame = RegExp(r'^e(\d\d)@(\d+):(\d+(?:\.\d+)?)$');

/// "e07@12:31.5" -> "e07_12-31.5.jpg", as tool/lore/ep_media.py names it.
String _frameFile(String i) {
  final m = _frame.firstMatch(i)!;
  return 'e${m[1]}_${m[2]}-${m[3]}.jpg';
}

Future<Node> buildBleach(Vault v, {String? images}) async {
  final clips = {for (final c in _loadOr('clips')) '${c['name']}': c};
  // "<note id>|<imgs entry or clip:name>" -> attachment id, for phases.
  final media = <String, String>{};
  final pics = images == null
      ? const <String, dynamic>{}
      : jsonDecode(File('$images/index.json').readAsStringSync())
            as Map<String, dynamic>;
  final root = await v.createFolder(null, 'Блич', color: 0xFFFF6F00);
  final title = await v.createNode(
    NodeType.note,
    root.id,
    title: 'Блич',
    template: 'title',
  );
  title.data.addAll({
    'anchor': true,
    'lid': 'bleach:title',
    'shiki': 'a269',
    'kind': 'Аниме',
    'aliases': ['Bleach'],
  });
  await v.save(title);

  final folders = <String, Node>{};
  Future<Node> folder(List<String> path) async {
    var parent = root;
    for (var i = 0; i < path.length; i++) {
      final key = path.take(i + 1).join('/');
      parent = folders[key] ??= await v.createFolder(parent.id, path[i]);
    }
    return parent;
  }

  // One file is one attachment, however many notes show it: a clip stands
  // in its battle, its technique and its people without a second copy.
  final shared = <String, Attachment>{};
  final names = <String>{};
  Future<Attachment> attach(
    Node n,
    File file,
    AttachmentKind kind, {
    String? name,
  }) async {
    final have = shared[file.path];
    if (have != null) {
      await v.shareAttachmentTo(n, have);
      return have;
    }
    // Names are unique in the whole pack: an update finds the new file of
    // an album or a heart by it.
    final full = name ?? file.uri.pathSegments.last;
    final dot = full.lastIndexOf('.');
    final (base, ext) = dot > 0 && kind != AttachmentKind.image
        ? (full.substring(0, dot), full.substring(dot))
        : (full, '');
    var unique = full;
    for (var i = 2; !names.add(unique); i++) {
      unique = '$base ($i)$ext';
    }
    return shared[file.path] = await v.addFileAttachment(
      n,
      file,
      kind: kind,
      name: unique,
    );
  }

  // "imgs" lists the gallery in order: wiki frames (files/<name>.jpg) and
  // animations ("anim:<name>" -> anim/<name>.webp), see tool/lore/media.py.
  // Without "imgs" the wiki page's own picture is used; [] means none.
  Future<void> photo(Node n, String? wiki, List<String>? imgs) async {
    if (images == null) return;
    imgs = imgs?.where((i) => i != 'wiki' || pics[wiki] != null).toList();
    final files = imgs == null
        ? [if (pics[wiki] != null) '$images/${pics[wiki]}']
        : [
            for (final i in imgs)
              if (i == 'wiki')
                '$images/${pics[wiki]}'
              else if (i.startsWith('anim:'))
                '$images/anim/${i.substring(5)}.webp'
              else if (_frame.hasMatch(i))
                '$images/files/${_frameFile(i)}'
              else
                '$images/files/${i.substring(0, i.lastIndexOf('.'))}.jpg',
          ];
    final ids = <String>[];
    for (var k = 0; k < files.length; k++) {
      final file = File(files[k]);
      if (!file.existsSync()) throw StateError('no picture ${files[k]}');
      // Frames of the episodes are named so the gallery groups them.
      final f = imgs == null ? null : _frame.firstMatch(imgs[k]);
      final a = await attach(
        n,
        file,
        AttachmentKind.image,
        name: f == null
            ? null
            : 'Серия ${int.parse(f[1]!)}${f[1] == '50' ? ' · 10 лет спустя' : ''} · ${f[2]}:${f[3]!.split('.').first}',
      );
      ids.add(a.id);
      if (imgs != null) media['${n.id}|${imgs[k]}'] = a.id;
    }
    if (ids.isNotEmpty) n.gallery = ids;
  }

  // "clips": names in clips.json -> videos with sound, cut from the
  // episodes (tool/lore/ep_media.py), titled as clips.json says.
  Future<void> videos(Node n, Object? names) async {
    if (images == null) return;
    for (final c in _strs(names)) {
      final spec = clips[c];
      if (spec == null) throw StateError('no clip $c in clips.json');
      final file = File('$images/video/$c.mp4');
      if (!file.existsSync()) throw StateError('no clip ${file.path}');
      final a = await attach(
        n,
        file,
        AttachmentKind.video,
        name: 'Серия ${spec['ep']} · ${spec['title']}.mp4',
      );
      media['${n.id}|clip:$c'] = a.id;
    }
  }

  // "audio": [{"name": file in audio/ (tool/lore/bleach/sounds.json), "title":
  // what is said}] -> audio attachments, played from the note.
  Future<void> sounds(Node n, Object? audio) async {
    if (images == null) return;
    for (final s in (audio as List?) ?? const []) {
      final m = s as Map;
      final file = File('$images/audio/${m['name']}');
      if (!file.existsSync()) throw StateError('no sound ${file.path}');
      await attach(n, file, AttachmentKind.audio, name: '${m['title']}.mp3');
    }
  }

  Future<Node> note(
    List<String> path,
    String name,
    String template,
    String lid,
    Map<String, Object> data, {
    String text = '',
    Map<String, String> sections = const {},
    Map<String, String> spoilers = const {},
    String? wiki,
    Object? imgs,
    Object? audio,
    Object? clipNames,
  }) async {
    final dir = await folder(path);
    final n = await v.createNode(
      NodeType.note,
      dir.id,
      title: name,
      template: template,
    );
    n.data.addAll({'lid': 'bleach:$lid', 'sourceId': title.id, ...data});
    n.text = text;
    final secs = [
      for (final s in n.sections)
        Section(title: s.title, text: sections[s.title] ?? ''),
      for (final e in sections.entries)
        if (!n.sections.any((s) => s.title == e.key))
          Section(title: e.key, text: e.value),
    ];
    if (spoilers.isNotEmpty) {
      final s = Section(title: 'Спойлеры');
      s.blocks = [
        for (final e in spoilers.entries)
          Block(kind: BlockKind.toggle, ref: e.key, text: e.value),
      ];
      secs.add(s);
    }
    n.sections = secs;
    await photo(n, wiki, imgs == null ? null : _strs(imgs));
    await videos(n, clipNames);
    await sounds(n, audio);
    await v.save(n);
    return n;
  }

  Future<void> rel(
    Node a,
    String type,
    Node b, {
    String note = '',
    String role = '',
    int side = 0,
    String label = '',
    String inverseLabel = '',
    String period = '',
    String loyalty = '',
    bool helped = false,
  }) async {
    final r = await v.addRelation(
      a,
      type,
      b,
      note: note,
      label: label,
      inverseLabel: inverseLabel,
    );
    if (r == null ||
        (role.isEmpty &&
            side == 0 &&
            period.isEmpty &&
            loyalty.isEmpty &&
            !helped)) {
      return;
    }
    await v.updateRelation(a.id, r.id, (x) {
      x.role = role;
      x.side = side;
      x.period = period;
      x.loyalty = loyalty;
      x.helped = helped;
    });
  }

  // ------------------------------------------------------------ groups
  final orgs = <String, Node>{};
  for (final o in _load('orgs')) {
    orgs[o['id']] = await note(
      _strs(o['path']),
      o['name'],
      'group',
      'org:${o['id']}',
      {'kind': o['kind'], if (o['firstEp'] != null) 'firstEp': o['firstEp']},
      text: o['text'] ?? '',
      wiki: o['wiki'],
      imgs: o['imgs'],
      audio: o['audio'],
      clipNames: o['clips'],
    );
  }
  for (final o in _load('orgs')) {
    if (o['parent'] != null) {
      await rel(orgs[o['id']]!, 'partOf', orgs[o['parent']]!);
    }
  }

  // ------------------------------------------------------------ people
  final people = <String, Node>{};
  final chars = _load('characters');
  for (final c in chars) {
    final profile = [
      if (c['race'] != null) {'k': 'Раса', 'v': c['race']},
      if (c['post'] != null) {'k': 'Должность', 'v': c['post']},
    ];
    people[c['id']] = await note(
      _strs(c['path']),
      c['name'],
      'character',
      'ch:${c['id']}',
      {
        if (c['role'] != null) 'role': c['role'],
        if (c['gender'] != null) 'gender': c['gender'],
        if (c['aliases'] != null) 'aliases': _strs(c['aliases']),
        if (profile.isNotEmpty) 'profile': profile,
        if (c['firstEp'] != null) 'firstEp': c['firstEp'],
      },
      text: c['text'] ?? '',
      sections: {
        for (final (k, t) in [
          ('story', 'История'),
          ('nature', 'Характер'),
          ('powers', 'Способности'),
          ('look', 'Внешность'),
        ])
          if (c[k] != null) t: c[k],
      },
      spoilers: {
        for (final e in ((c['spoiler'] as Map?) ?? const {}).entries)
          '${e.key}': '${e.value}',
      },
      wiki: c['wiki'],
      imgs: c['imgs'],
      audio: c['audio'],
      clipNames: c['clips'],
    );
  }
  for (final c in chars) {
    final me = people[c['id']]!;
    final org = c['org'] as List?;
    if (org != null) {
      final leads = org.length > 2 && org[2] == true;
      await rel(
        me,
        leads ? 'leads' : 'member',
        orgs[org[0]]!,
        role: '${org[1]}',
      );
      // Sternritter are in the empire too; squads are part of the Gotei.
      if (org[0] == 'sternritter') {
        await rel(me, 'member', orgs['wandenreich']!);
      }
    }
    // Other sides over time: [{org, role, period, loyalty: switched|feigned}]
    // (Урю у Яхве, Базз-Би против него).
    final later = <String, List<String>>{};
    for (final m in (c['orgs'] as List?) ?? const []) {
      // Another place in the squad they are in: one link names both.
      if (org != null && m['org'] == org[0]) {
        final when = '${m['period'] ?? ''}';
        later
            .putIfAbsent('${m['org']}', () => ['${org[1]}'])
            .add('${when.isEmpty ? '' : '$when — '}${m['role']}');
        continue;
      }
      await rel(
        me,
        'member',
        orgs[m['org']] ?? (throw StateError('no org ${m['org']}')),
        role: '${m['role'] ?? ''}',
        period: '${m['period'] ?? ''}',
        loyalty: '${m['loyalty'] ?? ''}',
      );
    }
    for (final e in later.entries) {
      final r = v
          .get(me.id)!
          .relations
          .firstWhere((r) => r.targetId == orgs[e.key]!.id);
      await v.updateRelation(me.id, r.id, (x) => x.role = e.value.join('; '));
    }
    for (final r in (c['rel'] as List?) ?? const []) {
      final other = people[r[1]];
      if (other == null) throw StateError('no ${r[1]} for ${c['id']}');
      // 'custom' says both sides: what the other one is here, and what this
      // one is on the other card. A note reads the same on both.
      if (r[0] == 'custom') {
        await rel(me, r[0], other, label: r[2], inverseLabel: r[3]);
      } else {
        await rel(me, r[0], other, note: r.length > 2 ? r[2] : '');
      }
    }
  }

  // -------------------------------------------------------- techniques
  final techs = <String, Node>{};
  // Whose techniques each folder holds: with several people there, each
  // gets a folder of their own (Aizen's are not taken for Yoruichi's).
  final holders = <String, Set<String>>{};
  for (final t in _load('techniques')) {
    final o = _strs(t['owner']).first;
    final c = chars.firstWhere((c) => c['id'] == o);
    holders.putIfAbsent(_strs(c['path']).join('/'), () => {}).add(o);
  }
  for (final t in _load('techniques')) {
    final owners = _strs(t['owner']);
    final first = chars.firstWhere((c) => c['id'] == owners.first);
    final quincy = t['kind'] == 'Техника квинси';
    final path = quincy
        ? ['Ванденрейх', 'Техники квинси']
        : [
            ..._strs(first['path']),
            'Техники',
            if (holders[_strs(first['path']).join('/')]!.length > 1)
              '${first['name']}',
          ];
    final n = await note(
      path,
      t['name'],
      'technique',
      'tq:${t['id']}',
      {'kind': t['kind'], 'ep': t['ep'], 'firstEp': t['firstEp'] ?? t['ep']},
      text: t['text'],
      sections: {
        for (final (k, s) in [
          ('look', 'Описание'),
          ('weak', 'Слабости'),
          ('uses', 'Где применялось'),
        ])
          if (t[k] != null) s: t[k],
      },
      spoilers: {if (t['spoiler'] != null) 'Что с ним станет': t['spoiler']},
      wiki: t['wiki'],
      imgs: t['imgs'],
      audio: t['audio'],
      clipNames: t['clips'],
    );
    techs[t['id']] = n;
    for (var i = 0; i < owners.length; i++) {
      final stolen = t['kind'] == 'Банкай' && i > 0;
      await rel(
        people[owners[i]]!,
        'technique',
        n,
        note: stolen ? 'украденный банкай' : '',
      );
    }
  }

  // "counters": [[character or technique id, why]] -> «его контрит».
  for (final (list, nodes) in [(chars, people), (_load('techniques'), techs)]) {
    for (final x in list) {
      for (final c in (x['counters'] as List?) ?? const []) {
        final target = people[c[0]] ?? techs[c[0]];
        if (target == null) throw StateError('no ${c[0]} for ${x['id']}');
        await rel(nodes[x['id']]!, 'counters', target, note: '${c[1]}');
      }
    }
  }

  // ------------------------------------------------------------ events
  final events = <String, Node>{};
  final evs = _load('events');
  for (final e in evs) {
    final ep = e['ep'] as int;
    final arc = e['kind'] == 'Арка' || e['kind'] == 'Война';
    // Battles sorted by episode in the folder; arcs one level up.
    final n = await note(
      arc ? ['Бои и события'] : ['Бои и события', _part(ep)],
      arc ? e['title'] : '${'$ep'.padLeft(2, '0')} · ${e['title']}',
      'event',
      'ev:${e['id']}',
      {
        'kind': e['kind'],
        'ep': ep,
        'when': arc ? 'серии ${e['episodes']}' : '$ep серия',
        'order': '$ep',
        if (e['episodes'] != null) 'episodes': e['episodes'],
        if (e['outcome'] != null) 'outcome': e['outcome'],
        if (e['tags'] != null) 'fightTags': _strs(e['tags']),
        if (e['why'] != null) 'fightWhy': e['why'],
        if (e['rating'] != null) 'rating': e['rating'],
      },
      text: [
        if (e['format'] != null) 'Формат: ${e['format']}',
        if (e['how'] != null) 'Как прошёл: ${e['how']}',
      ].join('\n'),
      sections: {
        'Ход событий': e['text'] ?? '',
        if (e['result'] != null) 'Итог': e['result'],
      },
      imgs: e['imgs'] ?? const [],
      audio: e['audio'],
      clipNames: e['clips'],
    );
    events[e['id']] = n;
  }
  for (final e in evs) {
    final n = events[e['id']]!;
    if (e['arc'] != null) n.data['arcId'] = events[e['arc']]!.id;
    // "phases": [{title, when, lead, text, media: [imgs entry | clip:name]}];
    // the media must be in the event's own imgs / clips.
    n.phases = [
      for (final ph in (e['phases'] as List?) ?? const [])
        FightPhase(
          title: '${ph['title'] ?? ''}',
          when: '${ph['when'] ?? ''}',
          lead: (ph['lead'] as num?)?.toInt() ?? 0,
          text: '${ph['text'] ?? ''}',
          media: [
            for (final m in _strs(ph['media']))
              if (images != null)
                media['${n.id}|$m'] ??
                    (throw StateError('${e['id']}: $m not in imgs/clips')),
          ],
        ),
    ];
    final mvp = people[e['mvp']];
    if (mvp != null) n.data['mvp'] = mvp.id;
    await v.save(n);
    final roles = ((e['roles'] as Map?) ?? const {}).cast<String, String>();
    // "help": who only helped or was out at once; "notes": {id: what this
    // one did}; "part_of": the big battle this one is a piece of.
    final notes = ((e['notes'] as Map?) ?? const {}).cast<String, String>();
    final help = _strs(e['help']);
    for (final (side, key) in [(1, 's1'), (2, 's2')]) {
      for (final p in _strs(e[key])) {
        await rel(
          n,
          'participant',
          people[p]!,
          side: side,
          role: roles[p] ?? '',
          note: notes[p] ?? '',
          helped: help.contains(p),
        );
      }
    }
    if (e['part_of'] != null) {
      await rel(
        n,
        'custom',
        events[e['part_of']]!,
        label: 'часть большого боя',
        inverseLabel: 'бои внутри',
      );
    }
    for (final t in _strs(e['tech'])) {
      await rel(
        n,
        'custom',
        techs[t]!,
        label: 'техника',
        inverseLabel: 'применялась в',
      );
    }
  }
  // ---------------------------------------------------------- tier lists
  // tiers.json: [{id, title, category, text, rows: {"S": [[id, why]], …}}];
  // ids of characters, techniques, battles or squads. Pinned: placed by
  // judgment, not by a score.
  final any = <String, Node>{...orgs, ...people, ...techs, ...events};
  for (final t in _loadOr('tiers')) {
    final n = await note(
      ['Тир-листы'],
      t['title'],
      'tier',
      'tier:${t['id']}',
      {'category': t['category'] ?? 'Персонажи', 'sourceId': title.id},
      text: t['text'] ?? '',
    );
    final rows = (t['rows'] as Map).cast<String, dynamic>();
    setTiers(n, [
      for (final r in defaultTiers())
        TierRow(
          name: r.name,
          color: r.color,
          items: [
            for (final x in (rows[r.name] as List?) ?? const [])
              RankEntry(
                text:
                    any[x[0]]?.title ??
                    (throw StateError('tier ${t['id']}: no ${x[0]}')),
                targetId: any[x[0]]!.id,
                comment: x.length > 1 ? '${x[1]}' : '',
                pinned: true,
              ),
          ],
        ),
    ], const []);
    await v.save(n);
  }
  return root;
}

/// Traces of all the files a pack brought.
Future<Set<String>> _hashes(File pack) async {
  final input = InputFileStream(pack.path);
  final zip = ZipDecoder().decodeStream(input);
  List<int> entry(String name) =>
      zip.files.firstWhere((f) => f.name == name).readBytes()!;
  final m = jsonDecode(utf8.decode(entry('pack.json'))) as Map;
  final cipher = await Cipher.fromBytes(
    await Cipher.deriveKey(
      Platform.environment['OLD_PASSWORD'] ?? packPassword,
      base64Decode('${m['salt']}'),
      (m['iterations'] as num).toInt(),
    ),
  );
  final body = jsonDecode(
    await cipher.decryptString(Uint8List.fromList(entry('nodes.bin'))),
  ) as Map;
  await input.close();
  return {for (final h in (body['sha'] as Map).values) '$h'};
}

void main() {
  test('build the Bleach pack', () async {
    final tmp = await Directory.systemTemp.createTemp('bleach_');
    final store = VaultStore(Directory('${tmp.path}/vault'));
    final key = await store.create('master', iterations: 1000);
    final v = await Vault.open(store, key);
    final images = Platform.environment['BLEACH_IMG'];
    final dir = await buildBleach(v, images: images);
    final out = File(
      Platform.environment['PACK_OUT'] ?? 'build/Блич_ТКВ.notty',
    );
    await out.parent.create(recursive: true);
    // PACK_ITER lowers the key rounds for local previews only.
    final rounds = int.tryParse(Platform.environment['PACK_ITER'] ?? '');
    // What the pack before it brought: the traces of its texts, and the
    // names of its files (tool/bleach_names_test.dart).
    Map<String, dynamic> data(String name) => (jsonDecode(
      File('tool/lore/bleach/$name.json').readAsStringSync(),
    ) as Map).cast<String, dynamic>();
    final base = data('base');
    if (File('tool/lore/bleach/base_files.json').existsSync()) {
      for (final e in data('base_files').entries) {
        base[e.key] = {...?(base[e.key] as Map?), 'f': e.value};
      }
    }
    await exportFolder(
      v,
      dir,
      packPassword,
      out,
      tmp,
      iterations: rounds,
      // The whole pack: notes it no longer has leave the phone too. base:
      // what the pack before it brought, so the user's changes are told
      // from its own old texts.
      complete: true,
      base: base,
    );
    // FIX_OUT: beside the whole pack a small one for those who have OLD_PACK:
    // the same notes, and only the files that one did not have.
    final fix = Platform.environment['FIX_OUT'];
    if (fix != null) {
      final had = await _hashes(File(Platform.environment['OLD_PACK']!));
      final f = await exportFolder(
        v,
        dir,
        packPassword,
        File(fix),
        tmp,
        iterations: rounds,
        complete: true,
        base: base,
        known: had,
      );
      final info = await readPackInfo(f, tmp);
      expect(info.fix, isTrue, reason: 'nothing in common with OLD_PACK');
      // ignore: avoid_print
      print('$fix: ${info.files} files, ${f.lengthSync() ~/ 1024} KB');
    }
    await tmp.delete(recursive: true);
    final notes = v.all.where((n) => !n.isFolder).length;
    // ignore: avoid_print
    print('${out.path}: $notes notes, ${out.lengthSync() ~/ 1024} KB');
    // Hundreds of full-size frames, animations and sounds to encrypt.
  }, timeout: const Timeout(Duration(hours: 6)));
}
