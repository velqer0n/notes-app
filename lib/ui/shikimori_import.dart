import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/shikimori.dart';
import '../data/templates.dart';
import '../data/title_parts.dart';
import '../data/vault.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart' show showSnack;
import 'theme.dart';

/// Pause between requests: Shikimori allows about 5 a second.
Duration shikiPause = const Duration(milliseconds: 250);

/// Whether a title can be looked up on Shikimori (anime, manga, ranobe).
bool canUseShikimori(Node n) =>
    n.data['template'] == 'title' && n.str('kind') != 'Игра';

bool _mangaKind(String kind) =>
    const {'Манга', 'Манхва', 'Ранобэ', 'Книга'}.contains(kind);

/// Search Shikimori and fill [title] with what was chosen. When the same
/// title is already in the notebook, it can be filled instead.
/// Returns the title that was filled, or null.
Future<Node?> fillFromShikimori(BuildContext context, Node title) async {
  final services = context.services;
  final vault = context.vault;
  final item = await showDialog<ShikiItem>(
    context: context,
    builder: (_) => ShikiSearchDialog(title: title),
  );
  if (item == null || !context.mounted) return null;
  var target = title;
  final twins = {
    ...vault.sameTitles(title, names: [item.title, item.name]),
    ...vault.allNotes().where(
      (n) => n.id != title.id && n.data['shiki'] == item.ref.key,
    ),
  }.toList();
  if (twins.isNotEmpty) {
    final pick = await showDialog<Node>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Такой тайтл уже есть'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Персонажи и оценки уже привязаны к нему. Лучше дополнить его, '
              'а этот, пустой, не создавать.',
            ),
            for (final t in twins)
              ListTile(
                key: Key('shikiTwin_${t.id}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.movie_outlined),
                title: Text(t.displayTitle),
                subtitle: Text(
                  '${vault.get(t.parentId ?? '')?.displayTitle ?? 'Главная'}'
                  ' · персонажей: ${vault.charactersOf(t.id).length}',
                ),
                onTap: () => Navigator.pop(c, t),
              ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('shikiKeepThis'),
            onPressed: () => Navigator.pop(c, title),
            child: const Text('ЗАПОЛНИТЬ ЭТОТ'),
          ),
        ],
      ),
    );
    if (pick == null || !context.mounted) return null;
    target = pick;
  }
  final bundle = await runBusy<ShikiBundle?>(
    context,
    'Загружаю с Shikimori…',
    (_) => loadShiki(services, item),
  );
  if (!context.mounted) return null;
  if (bundle == null) {
    showSnack(context, 'Не удалось загрузить — проверьте интернет');
    return null;
  }
  final opts = await showDialog<ShikiOptions>(
    context: context,
    builder: (_) => ShikiOptionsDialog(title: target, bundle: bundle),
  );
  if (opts == null || !context.mounted) return null;
  final report = await runBusy<ShikiReport?>(
    context,
    'Заполняю…',
    (step) => applyShiki(vault, services, target, bundle, opts, onStep: step),
  );
  if (!context.mounted) return report == null ? null : target;
  showSnack(
    context,
    report == null
        ? 'Заполнено не до конца — проверьте интернет'
        : report.summary,
  );
  return target;
}

/// Shows a spinner with a line of text while [task] runs.
Future<T?> runBusy<T>(
  BuildContext context,
  String text,
  Future<T> Function(void Function(String) step) task,
) => showDialog<T>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _Busy<T>(text: text, task: task),
);

class _Busy<T> extends StatefulWidget {
  final String text;
  final Future<T> Function(void Function(String) step) task;
  const _Busy({super.key, required this.text, required this.task});

  @override
  State<_Busy<T>> createState() => _BusyState<T>();
}

class _BusyState<T> extends State<_Busy<T>> {
  late String _text = widget.text;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    T? r;
    try {
      r = await widget.task((s) {
        if (mounted) setState(() => _text = s);
      });
    } catch (_) {
      r = null;
    }
    if (mounted) Navigator.pop(context, r);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: AlertDialog(
      key: const Key('shikiBusy'),
      content: Row(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(_text)),
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------------ search

class ShikiSearchDialog extends StatefulWidget {
  final Node title;
  const ShikiSearchDialog({super.key, required this.title});

  @override
  State<ShikiSearchDialog> createState() => _ShikiSearchDialogState();
}

class _ShikiSearchDialogState extends State<ShikiSearchDialog> {
  late final _q = TextEditingController(text: widget.title.title.trim());
  late bool _manga = _mangaKind(widget.title.str('kind'));
  List<ShikiItem>? _found;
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
      final json = await services.fetchJson(shikiSearchUrl(q, manga: _manga));
      _found = parseShikiList(json, manga: _manga);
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
      title: const Text('Найти на Shikimori'),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  key: const Key('shikiAnime'),
                  label: const Text('Аниме'),
                  selected: !_manga,
                  onSelected: (_) {
                    setState(() => _manga = false);
                    _search();
                  },
                ),
                ChoiceChip(
                  key: const Key('shikiManga'),
                  label: const Text('Манга, ранобэ'),
                  selected: _manga,
                  onSelected: (_) {
                    setState(() => _manga = true);
                    _search();
                  },
                ),
              ],
            ),
            TextField(
              key: const Key('shikiQuery'),
              controller: _q,
              autofocus: _q.text.isEmpty,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Название (можно по-английски или по-японски)',
                suffixIcon: IconButton(
                  key: const Key('shikiSearch'),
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
                  : ListView(children: [for (final i in found) _tile(i)]),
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

  Widget _tile(ShikiItem i) {
    final sub = [
      shikiKindLabel(i),
      if (i.year > 0) '${i.year}',
      if (i.count > 0) '${i.count} ${i.ref.manga ? 'гл.' : 'эп.'}',
      if (i.russian.isNotEmpty && i.name.isNotEmpty) i.name,
    ].join(' · ');
    return ListTile(
      key: Key('shikiResult_${i.ref.id}'),
      contentPadding: EdgeInsets.zero,
      leading: ShikiPoster(url: i.image),
      title: Text(i.title),
      subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: () => Navigator.pop(context, i),
    );
  }
}

class ShikiPoster extends StatelessWidget {
  final String? url;
  const ShikiPoster({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    const box = SizedBox(
      width: 40,
      height: 56,
      child: Icon(Icons.movie_outlined),
    );
    final u = url;
    if (u == null) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image.network(
        u,
        width: 40,
        height: 56,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => box,
      ),
    );
  }
}

// --------------------------------------------------------------- loading

/// What was loaded about the chosen title.
class ShikiBundle {
  final ShikiDetails details;

  /// Anime of the franchise in order; empty when it is a single title.
  final List<ShikiItem> franchise;
  final List<ShikiCharacter> characters;
  const ShikiBundle(this.details, this.franchise, this.characters);
}

Future<ShikiBundle?> loadShiki(PlatformServices s, ShikiItem item) async {
  final details = ShikiDetails.fromJson(
    await s.fetchJson(shikiItemUrl(item.ref)),
    manga: item.ref.manga,
  );
  if (details == null) return null;
  var franchise = <ShikiItem>[];
  if (!item.ref.manga) {
    try {
      await Future.delayed(shikiPause);
      franchise = parseShikiFranchise(
        await s.fetchJson(shikiFranchiseUrl(item.ref)),
      ).where((f) => f.kind != 'music').toList();
    } catch (_) {}
  }
  var chars = <ShikiCharacter>[];
  try {
    await Future.delayed(shikiPause);
    chars = parseShikiRoles(await s.fetchJson(shikiRolesUrl(item.ref)));
  } catch (_) {}
  return ShikiBundle(
    details,
    franchise.length > 1 ? franchise : const [],
    chars,
  );
}

// --------------------------------------------------------------- options

class ShikiOptions {
  bool info = true;
  bool name = false;
  bool text = false;
  bool poster = false;

  /// Found, but they belong to another title (shown via its franchise).
  final elsewhere = <String>[];
  bool main = true;
  bool supporting = false;
  bool charPhotos = true;

  /// Franchise entries to make parts of (ids); empty = no parts.
  Set<int> parts = {};
}

class ShikiOptionsDialog extends StatefulWidget {
  final Node title;
  final ShikiBundle bundle;
  const ShikiOptionsDialog({
    super.key,
    required this.title,
    required this.bundle,
  });

  @override
  State<ShikiOptionsDialog> createState() => _ShikiOptionsDialogState();
}

class _ShikiOptionsDialogState extends State<ShikiOptionsDialog> {
  final _o = ShikiOptions();

  @override
  void initState() {
    super.initState();
    final t = widget.title;
    _o.name = t.title.trim().isEmpty;
    _o.text = t.text.trim().isEmpty;
    _o.poster = !t.attachments.any((a) => a.kind == AttachmentKind.image);
    final own = {
      for (final p in t.titleParts)
        if (p.src.isNotEmpty) ShikiRef.parse(p.src)?.id,
    };
    // Seasons and films; OVA, specials and collabs only when asked.
    _o.parts = {
      for (final f in widget.bundle.franchise)
        if (own.isEmpty
            ? const {'tv', 'movie'}.contains(f.kind)
            : own.contains(f.ref.id))
          f.ref.id,
    };
  }

  Widget _check(
    String key,
    String label,
    bool v,
    void Function(bool) set, {
    String? sub,
  }) => CheckboxListTile(
    key: Key(key),
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    value: v,
    title: Text(label),
    subtitle: sub == null ? null : Text(sub),
    onChanged: (x) => setState(() => set(x ?? false)),
  );

  @override
  Widget build(BuildContext context) {
    final b = widget.bundle;
    final d = b.details;
    final main = b.characters.where((c) => c.main).length;
    final rest = b.characters.length - main;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return AlertDialog(
      title: Text(d.item.title),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _check(
                'shikiOptInfo',
                'Тип, год, жанры, студия, серии',
                _o.info,
                (v) => _o.info = v,
                sub: [
                  shikiTitleKind(d.item),
                  if (d.item.year > 0) '${d.item.year}',
                  ...d.genres.take(4),
                ].join(' · '),
              ),
              _check(
                'shikiOptName',
                'Название: «${d.item.title}»',
                _o.name,
                (v) => _o.name = v,
              ),
              if (d.description.isNotEmpty)
                _check(
                  'shikiOptText',
                  'Описание',
                  _o.text,
                  (v) => _o.text = v,
                  sub: widget.title.text.trim().isEmpty
                      ? null
                      : 'добавится в конец текста',
                ),
              if (d.item.image != null)
                _check(
                  'shikiOptPoster',
                  'Постер в фото',
                  _o.poster,
                  (v) => _o.poster = v,
                ),
              if (b.franchise.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Части (сезоны, фильмы…)', style: dim),
                for (final f in b.franchise)
                  _check(
                    'shikiPart_${f.ref.id}',
                    [
                      shikiKindLabel(f),
                      if (f.year > 0) '${f.year}',
                    ].join(' · '),
                    _o.parts.contains(f.ref.id),
                    (v) =>
                        v ? _o.parts.add(f.ref.id) : _o.parts.remove(f.ref.id),
                    sub: f.title,
                  ),
                Text(
                  'Оценки серий и сколько просмотрено сохранятся.',
                  style: dim,
                ),
              ],
              if (b.characters.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Персонажи', style: dim),
                if (main > 0)
                  _check(
                    'shikiOptMain',
                    'Главные ($main)',
                    _o.main,
                    (v) => _o.main = v,
                  ),
                if (rest > 0)
                  _check(
                    'shikiOptSupporting',
                    'Второстепенные (${rest > _maxSupporting ? '$_maxSupporting из $rest' : rest})',
                    _o.supporting,
                    (v) => _o.supporting = v,
                  ),
                _check(
                  'shikiOptCharPhotos',
                  'С фото',
                  _o.charPhotos,
                  (v) => _o.charPhotos = v,
                  sub: 'кто уже есть в блокноте — не дублируется',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        FilledButton(
          key: const Key('shikiApply'),
          onPressed: () => Navigator.pop(context, _o),
          child: const Text('ЗАПОЛНИТЬ'),
        ),
      ],
    );
  }
}

const _maxSupporting = 40;

// ----------------------------------------------------------------- apply

class ShikiReport {
  int parts = 0;
  int created = 0;
  int linked = 0;
  bool poster = false;

  /// Found, but they belong to another title (shown via its franchise).
  final elsewhere = <String>[];

  String get summary {
    final bits = [
      if (parts > 0) 'частей: $parts',
      if (created > 0) 'новых персонажей: $created',
      if (linked > 0) 'привязано существующих: $linked',
      if (elsewhere.isNotEmpty)
        'уже у другого тайтла: ${elsewhere.take(3).join(', ')}'
            '${elsewhere.length > 3 ? '…' : ''}',
    ];
    return bits.isEmpty
        ? 'Заполнено из Shikimori'
        : 'Заполнено из Shikimori — ${bits.join(', ')}';
  }
}

/// Puts what was chosen into [t]. Fields the user already filled stay
/// unless they are lists (genres are merged).
Future<ShikiReport> applyShiki(
  Vault vault,
  PlatformServices s,
  Node t,
  ShikiBundle b,
  ShikiOptions o, {
  void Function(String)? onStep,
}) async {
  final r = ShikiReport();
  final d = b.details;
  final item = d.item;
  t.data['shiki'] = item.ref.key;
  if (o.name && item.title.isNotEmpty) t.title = item.title;
  if (o.info) {
    t.data['kind'] = shikiTitleKind(item);
    if (item.year > 0) t.data['year'] = '${item.year}';
    if (d.studios.isNotEmpty) t.data['author'] = d.studios.join(', ');
    final genres = [
      for (final g in (t.data['genres'] as List?) ?? const []) '$g',
    ];
    for (final g in d.genres) {
      if (!genres.any((x) => x.toLowerCase() == g.toLowerCase())) {
        genres.add(g);
      }
    }
    if (genres.isNotEmpty) t.data['genres'] = genres;
    final aliases = [
      for (final a in (t.data['aliases'] as List?) ?? const []) '$a',
    ];
    if (item.name.isNotEmpty &&
        item.name != t.title &&
        !aliases.contains(item.name)) {
      aliases.add(item.name);
      t.data['aliases'] = aliases;
    }
  }
  if (o.text && d.description.isNotEmpty) {
    final now = t.text.trimRight();
    if (!now.contains(d.description)) {
      t.text = now.isEmpty ? d.description : '$now\n\n${d.description}';
    }
  }

  // Parts from the franchise, else just the episode count.
  final chosen = [
    for (final f in b.franchise)
      if (o.parts.contains(f.ref.id)) f,
  ];
  if (chosen.isNotEmpty) {
    final parts = <TitlePart>[];
    final old = t.titleParts;
    final used = <String>{};
    for (final f in chosen) {
      onStep?.call('Части: ${parts.length + 1} из ${chosen.length}…');
      var info = f.ref == item.ref ? item : null;
      if (info == null) {
        try {
          await Future.delayed(shikiPause);
          info = ShikiItem.fromJson(await s.fetchJson(shikiItemUrl(f.ref)));
        } catch (_) {}
      }
      final kind = shikiPartKind(f.kind);
      final key = f.ref.key;
      final mine =
          old.where((p) => p.src == key && used.add(p.id)).firstOrNull ??
          old
              .where((p) => p.src.isEmpty && p.kind == kind)
              .where((p) => used.add(p.id))
              .firstOrNull;
      final part = mine ?? TitlePart(kind: kind);
      part
        ..src = key
        ..kind = mine?.kind ?? kind;
      final count = info?.count ?? 0;
      if (count > 0) part.count = count;
      final year = (info?.year ?? 0) > 0 ? info!.year : f.year;
      if (year > 0) part.year = '$year';
      if (part.name.isEmpty && kind != 'Сезон') {
        part.name = shortPartName(info?.title ?? f.title, [
          d.item.title,
          d.item.russian,
          t.title,
        ]);
      }
      parts.add(part);
    }
    for (final p in old) {
      if (!used.contains(p.id)) parts.add(p);
    }
    applyParts(t, parts);
    r.parts = chosen.length;
  } else if (o.info && !t.hasParts && item.count > 0) {
    setProgressTotal(t, item.count);
  }

  if (o.poster && item.image != null) {
    onStep?.call('Постер…');
    final id = await _photo(vault, s, t, item.image!, 'Постер');
    if (id != null) {
      t.data['photoId'] ??= id;
      r.poster = true;
    }
  }
  await vault.save(t);

  final want = [
    ...b.characters.where((c) => c.main && o.main),
    ...b.characters.where((c) => !c.main && o.supporting).take(_maxSupporting),
  ];
  final everyone = vault.allNotes().where(
    (n) => n.data['template'] == 'character',
  );
  // The same title saved twice: its characters move here.
  final twins = {
    for (final x in vault.sameTitles(t, names: [item.title, item.name])) x.id,
  };
  var i = 0;
  for (final c in want) {
    i++;
    onStep?.call('Персонажи: $i из ${want.length}…');
    final names = {
      for (final x in [c.russian, c.name])
        if (x.isNotEmpty) x.toLowerCase(),
    };
    Node? same(bool sameTitle) => everyone
        .where(
          (n) =>
              (!sameTitle || n.data['sourceId'] == t.id) &&
              (n.data['shikiChar'] == c.id ||
                  names.contains(n.title.trim().toLowerCase()) ||
                  [
                    for (final a in (n.data['aliases'] as List?) ?? const [])
                      '$a'.toLowerCase(),
                  ].any(names.contains)),
        )
        .firstOrNull;
    final found = same(true) ?? same(false);
    if (found != null) {
      final src = found.data['sourceId'];
      if (src == null || src == '' || twins.contains(src)) {
        found.data['sourceId'] = t.id;
      } else if (src != t.id) {
        r.elsewhere.add(found.displayTitle);
      }
      found.data['shikiChar'] = c.id;
      await vault.save(found);
      if (src != t.id) r.linked++;
      continue;
    }
    final n = await vault.createNode(
      NodeType.note,
      t.parentId,
      title: c.title,
      template: 'character',
    );
    n.data
      ..['sourceId'] = t.id
      ..['role'] = c.main ? 'Главный герой' : 'Второстепенный'
      ..['shikiChar'] = c.id;
    if (c.russian.isNotEmpty && c.name.isNotEmpty && c.name != c.russian) {
      n.data['aliases'] = [c.name];
    }
    if (o.charPhotos && c.image != null) {
      final id = await _photo(vault, s, n, c.image!, c.title);
      if (id != null) n.data['photoId'] = id;
    }
    await vault.save(n);
    r.created++;
  }
  return r;
}

/// Downloads a picture into [n]'s photos; null if it did not work.
Future<String?> _photo(
  Vault vault,
  PlatformServices s,
  Node n,
  String url,
  String name,
) async {
  final dir = await s.tempDir();
  final f = File('${dir.path}/shiki_${DateTime.now().microsecondsSinceEpoch}');
  try {
    await Future.delayed(shikiPause);
    await s.download(url, f);
    final ext = url.split('?').first.split('.').last.toLowerCase();
    final a = await vault.addFileAttachment(
      n,
      f,
      kind: AttachmentKind.image,
      name: '$name.${ext.length <= 4 ? ext : 'jpg'}',
    );
    return a.id;
  } catch (_) {
    return null;
  } finally {
    if (f.existsSync()) f.deleteSync();
  }
}

/// "Госпожа Кагуя: в любви как на войне — Первый поцелуй" → "Первый поцелуй".
String shortPartName(String name, List<String> titles) {
  var best = name.trim();
  for (final t in titles) {
    final p = t.trim();
    if (p.length < 4 || !best.toLowerCase().startsWith(p.toLowerCase())) {
      continue;
    }
    final rest = best
        .substring(p.length)
        .replaceFirst(RegExp(r'^[\s:.,—–\-]+'), '')
        .trim();
    if (rest.isNotEmpty) best = rest;
  }
  return best;
}
