import 'package:material_ui/material_ui.dart';

import '../data/anilist.dart';
import '../data/char_facts.dart';
import '../data/models.dart';
import '../data/profile.dart';
import '../data/relations.dart';
import '../data/vault.dart';
import '../data/shikimori.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'shikimori_import.dart'
    show
        ShikiPoster,
        runBusy,
        shikiBigPictures,
        shikiErrorText,
        shikiFetch,
        shikiPhoto,
        shikiStopped;
import 'theme.dart';

const seyuKey = seyuProfileKey;
const originalNameKey = 'Имя в оригинале';

bool canUseShikimoriChar(Node n) =>
    n.type == NodeType.note && n.data['template'] == 'character';

/// What to take from Shikimori for one character.
class ShikiCharOptions {
  bool text;
  bool photo;
  bool names;
  bool seyu;
  bool relations;

  /// Gender and «Анкета» (age, birthday, height…) from AniList and the text.
  bool facts;
  ShikiCharOptions({
    this.text = true,
    this.photo = true,
    this.names = true,
    this.seyu = true,
    this.relations = true,
    this.facts = true,
  });
}

/// Characters already in the notes, by Shikimori id.
Map<int, Node> shikiCharNotes(Vault vault) => {
  for (final n in vault.allNotes())
    if (n.data['template'] == 'character' && n.data['shikiChar'] is int)
      n.data['shikiChar'] as int: n,
};

/// Adds the relations [ch]'s Shikimori description speaks of, to the
/// characters already in the notes. Pairs that are already related in any
/// way stay as they are. Returns how many were added.
Future<int> linkShikiMentions(
  Vault vault,
  Node ch,
  List<ShikiMention> mentions, {
  Map<int, Node>? known,
}) async {
  final by = known ?? shikiCharNotes(vault);
  var added = 0;
  for (final m in mentions) {
    if (m.type.isEmpty) continue;
    final other = by[m.id];
    if (other == null || other.id == ch.id) continue;
    final related =
        ch.relations.any((r) => r.targetId == other.id) ||
        other.relations.any((r) => r.targetId == ch.id);
    if (related) continue;
    final r = await vault.addRelation(ch, m.type, other, note: m.note);
    if (r == null) continue;
    if (m.former) {
      ch.relations = [
        for (final x in ch.relations)
          if (x.id == r.id) (x..former = true) else x,
      ];
      await vault.save(ch, touch: false);
    }
    added++;
  }
  return added;
}

/// Finds the character on Shikimori (or uses the one already linked) and
/// fills description, photo, other names and voice. True when filled.
Future<bool> fillCharacterFromShikimori(BuildContext context, Node ch) async {
  final services = context.services;
  final vault = context.vault;
  var id = ch.data['shikiChar'] is int ? ch.data['shikiChar'] as int : 0;
  if (id == 0) {
    final found = await showDialog<ShikiCharacter>(
      context: context,
      builder: (_) => _CharSearchDialog(query: ch.title.trim()),
    );
    if (found == null || !context.mounted) return false;
    id = found.id;
  }
  final d = await runBusy<ShikiCharDetails?>(
    context,
    'Загружаю с Shikimori…',
    (_) async =>
        ShikiCharDetails.fromJson(await shikiFetch(services, shikiCharUrl(id))),
  );
  if (!context.mounted) return false;
  if (d == null) {
    if (!shikiStopped) {
      showSnack(context, 'Не удалось загрузить — проверьте интернет');
    }
    return false;
  }
  final o = await showDialog<ShikiCharOptions>(
    context: context,
    builder: (_) => _CharOptionsDialog(node: ch, details: d),
  );
  if (o == null || !context.mounted) return false;
  var linked = 0;
  await runBusy<bool>(context, 'Заполняю…', (_) async {
    ch.data['shikiChar'] = d.character.id;
    if (ch.title.trim().isEmpty) ch.title = d.character.title;
    putShikiCharInfo(ch, d, o);
    if (o.facts) {
      // Gender, age, birthday… from AniList (by its names) and the text.
      var f = CharFacts();
      try {
        final found = parseAnilistSearch(
          await services.postJson(
            anilistUrl,
            anilistCharacterSearch(d.character.name),
          ),
        );
        f = matchAniChar(found, [d.character.name, d.japanese])?.facts ?? f;
      } catch (_) {}
      f.addFrom(factsFromText(ch.text));
      putCharFacts(ch, f);
    }
    if (o.text) splitIntoSections(ch);
    if (o.photo && d.character.image != null) {
      final big = await shikiBigPictures(services, [
        d.character.id,
      ], kind: 'characters');
      final a = await shikiPhoto(
        vault,
        services,
        ch,
        big[d.character.id] ?? d.character.image!,
        d.character.title,
      );
      if (a != null) ch.gallery = [a, ...ch.gallery];
    }
    await vault.save(ch);
    if (o.relations) linked = await linkShikiMentions(vault, ch, d.mentions);
    return true;
  });
  if (context.mounted) {
    showSnack(
      context,
      linked > 0
          ? 'Заполнено из Shikimori, связей: $linked'
          : 'Заполнено из Shikimori',
    );
  }
  return true;
}

class _CharSearchDialog extends StatefulWidget {
  final String query;
  const _CharSearchDialog({required this.query});

  @override
  State<_CharSearchDialog> createState() => _CharSearchDialogState();
}

class _CharSearchDialogState extends State<_CharSearchDialog> {
  late final _q = TextEditingController(text: widget.query);
  List<ShikiCharacter>? _found;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_q.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _search();
      });
    }
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final services = context.services;
    try {
      _found = parseShikiCharList(
        await shikiFetch(services, shikiCharSearchUrl(q)),
      );
    } catch (e) {
      _found = null;
      _error = shikiErrorText(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return AlertDialog(
      title: const Text('Персонаж на Shikimori'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const Key('shikiCharQuery'),
              controller: _q,
              autofocus: _q.text.isEmpty,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Имя (можно по-английски)',
                suffixIcon: IconButton(
                  key: const Key('shikiCharSearch'),
                  icon: const Icon(Icons.search),
                  onPressed: _search,
                ),
              ),
              onSubmitted: (_) => _search(),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _busy
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Text(
                        _error!,
                        key: const Key('shikiError'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: NColors.textDim),
                      ),
                    )
                  : found == null
                  ? const SizedBox.shrink()
                  : found.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не нашлось',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final c in found)
                          ListTile(
                            key: Key('shikiChar_${c.id}'),
                            contentPadding: EdgeInsets.zero,
                            leading: ShikiPoster(url: c.image),
                            title: Text(c.title),
                            subtitle: c.russian.isNotEmpty && c.name.isNotEmpty
                                ? Text(c.name)
                                : null,
                            onTap: () => Navigator.pop(context, c),
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'В интернет уходит только текст поиска.',
                style: TextStyle(color: NColors.textDim, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
      ],
    );
  }
}

class _CharOptionsDialog extends StatefulWidget {
  final Node node;
  final ShikiCharDetails details;
  const _CharOptionsDialog({required this.node, required this.details});

  @override
  State<_CharOptionsDialog> createState() => _CharOptionsDialogState();
}

class _CharOptionsDialogState extends State<_CharOptionsDialog> {
  late final ShikiCharOptions _o = ShikiCharOptions(
    text: widget.node.text.trim().isEmpty,
    photo: widget.node.gallery.isEmpty,
    seyu:
        widget.node.profileValue(seyuKey).isEmpty ||
        widget.node.profileValue(seyuKey).contains(','),
  );

  late final Map<int, Node> _known = shikiCharNotes(context.vault);

  List<String> get _rels => [
    for (final m in widget.details.mentions)
      if (m.type.isNotEmpty &&
          _known[m.id] != null &&
          _known[m.id]!.id != widget.node.id)
        '${_known[m.id]!.displayTitle} — ${m.note.isEmpty ? relType(m.type).single : m.note}',
  ];

  List<String> get _missing => [
    for (final m in widget.details.mentions)
      if (_known[m.id] == null && m.name.isNotEmpty) m.name,
  ];

  List<String> get _others => [
    for (final n in widget.details.names)
      if (n.toLowerCase() != widget.node.title.trim().toLowerCase()) n,
  ];

  @override
  Widget build(BuildContext context) {
    final d = widget.details;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    Widget opt(
      String key,
      String title,
      String sub,
      bool v,
      void Function(bool) set,
    ) => CheckboxListTile(
      key: Key(key),
      contentPadding: EdgeInsets.zero,
      value: v,
      title: Text(title),
      subtitle: sub.isEmpty
          ? null
          : Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: dim),
      onChanged: (x) => setState(() => set(x ?? false)),
    );
    return AlertDialog(
      title: Text(d.character.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShikiPoster(url: d.character.image),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    [
                      if (d.japanese.isNotEmpty) d.japanese,
                      if (d.seyu.isNotEmpty) 'сэйю: ${d.seyu.first}',
                    ].join('\n'),
                    style: dim,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (d.description.isNotEmpty)
              opt(
                'shikiCharText',
                'Описание',
                d.description,
                _o.text,
                (x) => _o.text = x,
              ),
            if (d.character.image != null)
              opt(
                'shikiCharPhoto',
                'Фото',
                widget.node.gallery.isEmpty ? '' : 'добавится к остальным',
                _o.photo,
                (x) => _o.photo = x,
              ),
            if (_others.isNotEmpty)
              opt(
                'shikiCharNames',
                'Другие имена',
                _others.join(', '),
                _o.names,
                (x) => _o.names = x,
              ),
            if (d.seyu.isNotEmpty)
              opt(
                'shikiCharSeyu',
                'Сэйю',
                d.seyu.join(', '),
                _o.seyu,
                (x) => _o.seyu = x,
              ),
            if (_rels.isNotEmpty)
              opt(
                'shikiCharRels',
                'Связи',
                _rels.join(', '),
                _o.relations,
                (x) => _o.relations = x,
              ),
            opt(
              'shikiCharFacts',
              'Анкета',
              'пол, возраст, день рождения, рост — из AniList и описания',
              _o.facts,
              (x) => _o.facts = x,
            ),
            if (_missing.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Упомянуты, но их нет в заметках: '
                  '${_missing.take(4).join(', ')}'
                  '${_missing.length > 4 ? '…' : ''}. Добавьте их '
                  '(например, загрузив персонажей тайтла) — и связи '
                  'подтянутся при следующем заполнении.',
                  style: dim,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        FilledButton(
          key: const Key('shikiCharApply'),
          onPressed: () => Navigator.pop(context, _o),
          child: const Text('Заполнить'),
        ),
      ],
    );
  }
}

/// Description, other names and voice from Shikimori into [ch]; what is
/// already written stays (only what is missing is added).
void putShikiCharInfo(Node ch, ShikiCharDetails d, ShikiCharOptions o) {
  if (o.text && d.description.isNotEmpty) {
    final now = ch.text.trim();
    if (!now.contains(d.description)) {
      ch.text = now.isEmpty ? d.description : '$now\n\n${d.description}';
    }
  }
  if (o.names) {
    final have = [
      for (final a in (ch.data['aliases'] as List?) ?? const []) '$a',
    ];
    for (final n in d.names) {
      if (n.toLowerCase() == ch.title.trim().toLowerCase()) continue;
      if (!have.any((x) => x.toLowerCase() == n.toLowerCase())) have.add(n);
    }
    if (have.isNotEmpty) ch.data['aliases'] = have;
  }
  final profile = ch.profile;
  void put(String key, String value) {
    if (value.isEmpty || profile.any((p) => p.key == key)) return;
    profile.add(ProfileItem(key, value));
  }

  if (o.seyu) {
    // An earlier fill listed every dub: the Japanese voices replace it.
    final i = profile.indexWhere((p) => p.key == seyuKey);
    final had = i < 0 ? '' : profile[i].value;
    if (i >= 0 && d.seyu.isNotEmpty && had.contains(',')) {
      final old = {for (final n in had.split(',')) n.trim().toLowerCase()};
      if (d.seyu.every((n) => old.contains(n.toLowerCase()))) {
        profile[i].value = d.seyu.join(', ');
      }
    }
    put(seyuKey, d.seyu.join(', '));
  }
  if (o.names) put(originalNameKey, d.japanese);
  ch.profile = profile;
}
