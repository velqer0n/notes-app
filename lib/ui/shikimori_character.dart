import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/profile.dart';
import '../data/shikimori.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'shikimori_import.dart'
    show ShikiPoster, runBusy, shikiBigPictures, shikiPhoto, shikiStopped;
import 'theme.dart';

const seyuKey = 'Озвучка (сэйю)';
const originalNameKey = 'Имя в оригинале';

bool canUseShikimoriChar(Node n) =>
    n.type == NodeType.note && n.data['template'] == 'character';

/// What to take from Shikimori for one character.
class ShikiCharOptions {
  bool text;
  bool photo;
  bool names;
  bool seyu;
  ShikiCharOptions({
    this.text = true,
    this.photo = true,
    this.names = true,
    this.seyu = true,
  });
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
        ShikiCharDetails.fromJson(await services.fetchJson(shikiCharUrl(id))),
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
  await runBusy<bool>(context, 'Заполняю…', (_) async {
    ch.data['shikiChar'] = d.character.id;
    if (ch.title.trim().isEmpty) ch.title = d.character.title;
    putShikiCharInfo(ch, d, o);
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
    return true;
  });
  if (context.mounted) showSnack(context, 'Заполнено из Shikimori');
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
        await services.fetchJson(shikiCharSearchUrl(q)),
      );
    } catch (_) {
      _found = null;
      _error = 'Не удалось связаться с Shikimori — проверьте интернет';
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
    seyu: widget.node.profileValue(seyuKey).isEmpty,
  );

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

  if (o.seyu) put(seyuKey, d.seyu.join(', '));
  if (o.names) put(originalNameKey, d.japanese);
  ch.profile = profile;
}
