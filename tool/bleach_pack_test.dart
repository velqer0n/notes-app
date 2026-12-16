// Builds the Bleach: Thousand-Year Blood War lore (characters, squads,
// techniques, battles) as a .notty folder file that adds itself to the
// user's own "Блич" title on import. Data: tool/lore/bleach/*.json,
// translated by hand from the Bleach Fandom wiki. Photos come from the
// wiki too; download them first (see tool/lore/bleach/README.md), then:
//   BLEACH_IMG=/path/to/img flutter test tool/bleach_pack_test.dart
// Output: build/Блич_ТКВ.notty, password below.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/folder_pack.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/data/vault_store.dart';

const packPassword = '1';

List<Map<String, dynamic>> _load(String name) =>
    (jsonDecode(File('tool/lore/bleach/$name.json').readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();

List<String> _strs(Object? x) => [
  for (final e in (x as List?) ?? const []) '$e',
];

Future<Node> buildBleach(Vault v, {String? images}) async {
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

  // "imgs" lists the gallery in order: wiki frames (files/<name>.jpg) and
  // animations ("anim:<name>" -> anim/<name>.webp), see tool/lore/media.py.
  // Without "imgs" the wiki page's own picture is used; [] means none.
  Future<void> photo(Node n, String? wiki, List<String>? imgs) async {
    if (images == null) return;
    final files = imgs == null
        ? [if (pics[wiki] != null) '$images/${pics[wiki]}']
        : [
            for (final i in imgs)
              i.startsWith('anim:')
                  ? '$images/anim/${i.substring(5)}.webp'
                  : '$images/files/${i.substring(0, i.lastIndexOf('.'))}.jpg',
          ];
    final ids = <String>[];
    for (final f in files) {
      final file = File(f);
      if (!file.existsSync()) throw StateError('no picture $f');
      final a = await v.addFileAttachment(n, file, kind: AttachmentKind.image);
      ids.add(a.id);
    }
    if (ids.isNotEmpty) n.gallery = ids;
  }

  // "audio": [{"name": file in audio/ (tool/lore/bleach/sounds.json), "title":
  // what is said}] -> audio attachments, played from the note.
  Future<void> sounds(Node n, Object? audio) async {
    if (images == null) return;
    for (final s in (audio as List?) ?? const []) {
      final m = s as Map;
      final file = File('$images/audio/${m['name']}');
      if (!file.existsSync()) throw StateError('no sound ${file.path}');
      await v.addFileAttachment(
        n,
        file,
        kind: AttachmentKind.audio,
        name: '${m['title']}.mp3',
      );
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
  }) async {
    final r = await v.addRelation(
      a,
      type,
      b,
      note: note,
      label: label,
      inverseLabel: inverseLabel,
    );
    if (r == null || (role.isEmpty && side == 0)) return;
    await v.updateRelation(a.id, r.id, (x) {
      x.role = role;
      x.side = side;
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
      {'kind': o['kind']},
      text: o['text'] ?? '',
      wiki: o['wiki'],
      imgs: o['imgs'],
      audio: o['audio'],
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
    for (final r in (c['rel'] as List?) ?? const []) {
      final other = people[r[1]];
      if (other == null) throw StateError('no ${r[1]} for ${c['id']}');
      await rel(me, r[0], other, note: r.length > 2 ? r[2] : '');
    }
  }

  // -------------------------------------------------------- techniques
  final techs = <String, Node>{};
  for (final t in _load('techniques')) {
    final owners = _strs(t['owner']);
    final first = chars.firstWhere((c) => c['id'] == owners.first);
    final quincy = t['kind'] == 'Техника квинси';
    final path = quincy
        ? ['Ванденрейх', 'Техники квинси']
        : [..._strs(first['path']), 'Техники'];
    final n = await note(
      path,
      t['name'],
      'technique',
      'tq:${t['id']}',
      {'kind': t['kind'], 'ep': t['ep']},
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

  // ------------------------------------------------------------ events
  final events = <String, Node>{};
  final evs = _load('events');
  for (final e in evs) {
    final ep = e['ep'] as int;
    final arc = e['kind'] == 'Арка' || e['kind'] == 'Война';
    // Battles sorted by episode in the folder; arcs one level up.
    final n = await note(
      arc ? ['Бои и события'] : ['Бои и события', 'Часть 1 · серии 1–13'],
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
    );
    events[e['id']] = n;
  }
  for (final e in evs) {
    final n = events[e['id']]!;
    if (e['arc'] != null) n.data['arcId'] = events[e['arc']]!.id;
    final mvp = people[e['mvp']];
    if (mvp != null) n.data['mvp'] = mvp.id;
    await v.save(n);
    final roles = ((e['roles'] as Map?) ?? const {}).cast<String, String>();
    for (final (side, key) in [(1, 's1'), (2, 's2')]) {
      for (final p in _strs(e[key])) {
        await rel(
          n,
          'participant',
          people[p]!,
          side: side,
          role: roles[p] ?? '',
        );
      }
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
  return root;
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
    await exportFolder(v, dir, packPassword, out, tmp, iterations: rounds);
    final notes = v.all.where((n) => !n.isFolder).length;
    // ignore: avoid_print
    print('${out.path}: $notes notes, ${out.lengthSync() ~/ 1024} KB');
    // Hundreds of full-size frames, animations and sounds to encrypt.
  }, timeout: const Timeout(Duration(minutes: 20)));
}
