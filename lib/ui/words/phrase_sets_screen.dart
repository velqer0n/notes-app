import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/models.dart';
import '../../data/phrases.dart';
import '../../data/story.dart' show manyWord;
import '../../data/translate_text.dart';
import '../../data/vault.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart' show showItemActions;
import '../theme.dart';
import 'phrases_screen.dart';

const _home = 'https://raw.githubusercontent.com/velqer0n/notes-app/HEAD/sets';

List<Node> phraseSetsOf(Vault v) =>
    v.allNotes().where((n) => isPhrases(n) && !v.isClosed(n)).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

/// A new set; all of them lie in one folder, which can be moved and renamed.
Future<Node> createPhraseSet(
  Vault v,
  String name,
  PhraseSet s, {
  String from = '',
}) async {
  final home =
      v.inSight
          .where((f) => f.isFolder && f.data['phraseHome'] == true)
          .firstOrNull ??
      await () async {
        final f = await v.createFolder(null, 'Наборы слов');
        f.data['phraseHome'] = true;
        await v.save(f);
        return f;
      }();
  final n = await v.createNode(
    NodeType.note,
    home.id,
    title: name,
    template: 'phrases',
  );
  s.into(n);
  if (from.isNotEmpty) n.data['phrasesFrom'] = from;
  await v.save(n);
  return n;
}

/// Puts [x] into a set to be chosen, or into a new one.
Future<void> keepPhrase(
  BuildContext context,
  Phrase x, {
  required String lang,
}) async {
  final v = context.vault;
  final l = [
    for (final n in phraseSetsOf(v))
      if (PhraseSet.of(n).lang == lang || PhraseSet.of(n).items.isEmpty) n,
  ];
  final Object? to = l.isEmpty
      ? 'new'
      : await showModalBottomSheet<Object>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (c) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                const ListTile(title: Text('В какой набор?')),
                for (final n in l)
                  ListTile(
                    key: Key('keepTo_${n.id}'),
                    leading: const Icon(Icons.style_outlined),
                    title: Text(n.displayTitle),
                    trailing: Text('${PhraseSet.of(n).items.length}'),
                    onTap: () => Navigator.pop(c, n),
                  ),
                ListTile(
                  key: const Key('keepNew'),
                  leading: const Icon(Icons.add),
                  title: const Text('Новый набор'),
                  onTap: () => Navigator.pop(c, 'new'),
                ),
              ],
            ),
          ),
        );
  if (to == null || !context.mounted) return;
  if (to is Node) {
    final s = PhraseSet.of(to);
    final more = s.fresh([x]);
    if (more.isEmpty) {
      showSnack(context, 'Это уже есть в «${to.displayTitle}»');
      return;
    }
    PhraseSet([...s.items, ...more], lang: lang, own: s.own).into(to);
    await v.save(to);
    if (context.mounted) showSnack(context, 'Добавлено в «${to.displayTitle}»');
    return;
  }
  final name = await promptText(
    context,
    'Новый набор',
    initial: 'Мои слова',
    required: true,
  );
  if (name == null || !context.mounted) return;
  final n = await createPhraseSet(v, name.trim(), PhraseSet([x], lang: lang));
  if (context.mounted) showSnack(context, 'Добавлено в «${n.displayTitle}»');
}

/// A list from a file, by a link or from the clipboard: into [into], or as
/// a set of its own.
Future<void> addFromElsewhere(BuildContext context, {Node? into}) async {
  final way = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (id, icon, name, what) in const [
              (
                'text',
                Icons.content_paste,
                'Вставить текстом',
                'Каждая строка: слово — перевод',
              ),
              (
                'file',
                Icons.folder_open,
                'Из файла',
                'Колода Anki (.apkg), таблица .csv, .txt',
              ),
              (
                'link',
                Icons.link,
                'По ссылке на файл',
                'Если ссылка ведёт прямо на такой файл',
              ),
              (
                'anki',
                Icons.travel_explore,
                'Найти на AnkiWeb',
                'Тысячи готовых колод. Скачайте нужную и выберите '
                    '«Из файла»',
              ),
            ])
              ListTile(
                key: Key('more_$id'),
                leading: Icon(icon),
                title: Text(name),
                subtitle: Text(what),
                onTap: () => Navigator.pop(c, id),
              ),
          ],
        ),
      ),
    ),
  );
  if (way == null || !context.mounted) return;
  final s = context.services;
  PhraseTable? t;
  try {
    switch (way) {
      case 'anki':
        await s.openUrl('https://ankiweb.net/shared/decks?search=russian');
        return;
      case 'text':
        final x = await promptText(
          context,
          'Список слов',
          hint: 'apple — яблоко\nto run — бежать',
          multiline: true,
          ok: 'ДАЛЬШЕ',
        );
        if (x == null || x.trim().isEmpty) return;
        t = readPhrases(x);
      case 'file':
        final l = await s.pickFiles();
        if (l.isEmpty) return;
        try {
          t = await _table(l.first, p.basenameWithoutExtension(l.first.path));
        } finally {
          for (final f in l) {
            await s.discardPicked(f);
          }
        }
      case 'link':
        final x = await promptText(
          context,
          'Ссылка на файл',
          hint: 'https://…',
          keyboard: TextInputType.url,
          ok: 'СКАЧАТЬ',
        );
        final u = Uri.tryParse(x?.trim() ?? '');
        if (x == null || x.trim().isEmpty) return;
        if (u == null || !u.scheme.startsWith('http')) {
          if (context.mounted) showSnack(context, 'Это не похоже на ссылку');
          return;
        }
        final f = await _fetch(s, '$u');
        try {
          t = await _table(f, p.basenameWithoutExtension(u.path));
        } finally {
          if (await f.exists()) await f.delete();
        }
    }
  } on _NewAnki {
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Новый вид колоды Anki'),
          content: const Text(
            'Такой файл Notty пока не читает. Если колода ваша, при '
            'экспорте в Anki включите «Поддержка старых версий». Или '
            'сохраните её там как текст (.txt).',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('ПОНЯТНО'),
            ),
          ],
        ),
      );
    }
    return;
  } catch (_) {
    if (context.mounted) {
      showSnack(
        context,
        way == 'link' ? 'Не скачалось или это не список' : 'Не прочиталось',
      );
    }
    return;
  }
  if (!context.mounted || t == null) return;
  if (t.rows.isEmpty) {
    showSnack(
      context,
      'Слов с переводом не нашлось. Нужны строки вида «слово — перевод»',
    );
    return;
  }
  final table = t;
  final got = await Navigator.push<(String, List<Phrase>, String)>(
    context,
    MaterialPageRoute(
      builder: (_) => PhrasePreview(table, named: into == null),
    ),
  );
  if (got == null || !context.mounted) return;
  final (name, list, lang) = got;
  final v = context.vault;
  if (into != null) {
    final now = PhraseSet.of(into);
    final more = now.fresh(list);
    PhraseSet(
      [...now.items, ...more],
      lang: now.items.isEmpty ? lang : now.lang,
      own: now.own,
    ).into(into);
    await v.save(into);
    if (context.mounted) {
      showSnack(
        context,
        more.length == list.length
            ? 'Добавлено: ${more.length}'
            : 'Добавлено: ${more.length}, '
                  'уже было: ${list.length - more.length}',
      );
    }
    return;
  }
  final n = await createPhraseSet(
    v,
    name,
    PhraseSet(const PhraseSet([]).fresh(list), lang: lang),
  );
  if (context.mounted) await _open(context, n);
}

class _NewAnki implements Exception {}

Future<PhraseTable> _table(File f, String name) async {
  final b = await f.readAsBytes();
  final t = await Isolate.run<PhraseTable?>(() {
    final zip = b.length > 4 && b[0] == 0x50 && b[1] == 0x4b;
    return zip
        ? readAnki(b, name: name)
        : readPhrases(utf8.decode(b, allowMalformed: true), name: name);
  });
  return t ?? (throw _NewAnki());
}

Future<File> _fetch(PlatformServices s, String url) async {
  final f = File(
    '${(await s.tempDir()).path}/set_${DateTime.now().microsecondsSinceEpoch}',
  );
  await s.download(url, f);
  return f;
}

Future<void> _open(BuildContext context, Node n) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => PhrasesScreen(nodeId: n.id)),
);

/// What was read, before it is kept: which column is what.
class PhrasePreview extends StatefulWidget {
  final PhraseTable table;
  final bool named;
  const PhrasePreview(this.table, {super.key, required this.named});
  @override
  State<PhrasePreview> createState() => _PhrasePreviewState();
}

class _PhrasePreviewState extends State<PhrasePreview> {
  late int _said, _means, _note;
  late final _name = TextEditingController(
    text: widget.table.name.isEmpty ? 'Мои слова' : widget.table.name,
  );

  @override
  void initState() {
    super.initState();
    final (said, means, note) = widget.table.guess;
    _said = said;
    _means = means;
    _note = note;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  List<Phrase> get _list => widget.table.take(_said, _means, _note, newId);

  Widget _column(String key, String label, int v, void Function(int) set) {
    String example(int c) => widget.table.rows
        .map((r) => c < r.length ? r[c] : '')
        .firstWhere((x) => x.isNotEmpty, orElse: () => 'пусто');
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DropdownButtonFormField<int>(
        key: Key(key),
        initialValue: v,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        items: [
          if (key == 'pvNote')
            const DropdownMenuItem(value: -1, child: Text('Не нужно')),
          for (var c = 0; c < widget.table.columns; c++)
            DropdownMenuItem(
              value: c,
              child: Text(
                '${c + 1}: ${example(c)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (x) => setState(() => set(x!)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    return Scaffold(
      appBar: AppBar(title: Text('Нашлось: ${l.length}')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                children: [
                  if (widget.named)
                    TextField(
                      key: const Key('pvName'),
                      controller: _name,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Название набора',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  if (widget.table.columns > 2) ...[
                    _column('pvSaid', 'Слово', _said, (x) => _said = x),
                    _column('pvMeans', 'Перевод', _means, (x) => _means = x),
                    _column(
                      'pvNote',
                      'Чтение или пример',
                      _note,
                      (x) => _note = x,
                    ),
                  ] else
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('pvSwap'),
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('Поменять местами'),
                        onPressed: () => setState(() {
                          final x = _said;
                          _said = _means;
                          _means = x;
                        }),
                      ),
                    ),
                  const SizedBox(height: 8),
                  for (final x in l.take(8))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(x.said),
                      subtitle: Text(
                        [x.means, if (x.note.isNotEmpty) x.note].join('\n'),
                      ),
                    ),
                  if (l.length > 8)
                    Text(
                      'и ещё ${l.length - 8}',
                      style: TextStyle(color: NColors.textDim),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                key: const Key('pvTake'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed:
                    l.isEmpty || widget.named && _name.text.trim().isEmpty
                    ? null
                    : () {
                        final langs = <String, int>{};
                        for (final x in l.take(100)) {
                          final g = guessLang(x.said);
                          if (g != null) langs[g] = (langs[g] ?? 0) + 1;
                        }
                        final top = langs.entries.toList()
                          ..sort((a, b) => b.value.compareTo(a.value));
                        Navigator.pop(context, (
                          _name.text.trim(),
                          l,
                          top.firstOrNull?.key ?? 'en',
                        ));
                      },
                child: Text('Добавить ${l.length}'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One's sets and those ready to be downloaded.
class PhraseSetsScreen extends StatefulWidget {
  const PhraseSetsScreen({super.key});
  @override
  State<PhraseSetsScreen> createState() => _PhraseSetsScreenState();
}

class _PhraseSetsScreenState extends State<PhraseSetsScreen> {
  List<Map<String, dynamic>>? _ready;
  bool _busy = false, _failed = false;
  final _getting = <String>{};

  Future<void> _look() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final f = await _fetch(context.services, '$_home/index.json');
      final l = jsonDecode(await f.readAsString()) as List;
      await f.delete();
      _ready = [
        for (final x in l)
          if (x is Map<String, dynamic> &&
              RegExp(r'^\w+$').hasMatch('${x['id']}'))
            x,
      ];
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _get(Map<String, dynamic> x) async {
    final id = '${x['id']}';
    if (!_getting.add(id)) return;
    setState(() {});
    final v = context.vault;
    try {
      final f = await _fetch(context.services, '$_home/$id.txt');
      final t = readPhrases(await f.readAsString(), name: '${x['name']}');
      await f.delete();
      if (t.rows.isEmpty) throw const FormatException('empty');
      final n = await createPhraseSet(
        v,
        '${x['name']}',
        PhraseSet(t.take(0, 1, 2, newId), lang: '${x['lang'] ?? 'en'}'),
        from: id,
      );
      if (mounted) {
        showSnack(context, 'Скачано: ${n.displayTitle}');
      }
    } catch (_) {
      if (mounted) showSnack(context, 'Не скачалось. Проверьте интернет');
    }
    _getting.remove(id);
    if (mounted) setState(() {});
  }

  Future<void> _new() async {
    final v = context.vault;
    final name = await promptText(
      context,
      'Новый набор',
      hint: 'Для поездки, по работе…',
      required: true,
    );
    if (name == null || !mounted) return;
    final n = await createPhraseSet(v, name.trim(), const PhraseSet([]));
    if (mounted) await _open(context, n);
  }

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
    child: Text(
      t,
      style: TextStyle(
        color: context.accent,
        fontWeight: FontWeight.w600,
        fontSize: 15,
      ),
    ),
  );

  Widget _mine(Node n) {
    final s = PhraseSet.of(n);
    final due = s.due(dayOf(DateTime.now())).length;
    final all = s.items.length;
    return ListTile(
      key: Key('set_${n.id}'),
      leading: SizedBox(
        width: 40,
        height: 40,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircularProgressIndicator(
              value: all == 0 ? 0 : s.known / all,
              strokeWidth: 3,
              backgroundColor: NColors.panelLight,
            ),
            const Icon(Icons.style_outlined, size: 20),
          ],
        ),
      ),
      title: Text(n.displayTitle),
      subtitle: Text(
        all == 0
            ? 'Пока пусто'
            : [
                '$all ${manyWord(all, 'слово', 'слова', 'слов')}',
                if (s.known > 0) 'выучено ${s.known}',
                if (due > 0) 'повторить $due',
              ].join(' · '),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => unawaited(_open(context, n)),
      onLongPress: () => showItemActions(context, n),
    );
  }

  Widget _offer(Map<String, dynamic> x, Set<String> have) {
    final id = '${x['id']}';
    return ListTile(
      key: Key('ready_$id'),
      leading: const Icon(Icons.style_outlined),
      title: Text('${x['name']}'),
      subtitle: Text('${x['what'] ?? ''} · ${x['count']}'),
      trailing: have.contains(id)
          ? Icon(Icons.check, color: context.accent)
          : _getting.contains(id)
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.download),
      onTap: have.contains(id) ? null : () => unawaited(_get(x)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Наборы слов')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: context.vault,
        builder: (context, _) {
          final l = phraseSetsOf(context.vault);
          final have = {for (final n in l) '${n.data['phrasesFrom'] ?? ''}'};
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('setNew'),
                        icon: const Icon(Icons.add),
                        label: const Text('Свой набор'),
                        onPressed: () => unawaited(_new()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('setMore'),
                        icon: const Icon(Icons.file_download_outlined),
                        label: const Text('Загрузить'),
                        onPressed: () => unawaited(addFromElsewhere(context)),
                      ),
                    ),
                  ],
                ),
              ),
              if (l.isNotEmpty) _title('Мои'),
              for (final n in l) _mine(n),
              _title('Готовые'),
              if (_ready case final r?)
                for (final x in r) _offer(x, have)
              else
                ListTile(
                  key: const Key('setsReady'),
                  leading: _busy
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_download_outlined),
                  title: const Text('Показать готовые наборы'),
                  subtitle: Text(
                    _failed
                        ? 'Не получилось. Проверьте интернет и нажмите ещё раз'
                        : 'Поездки, магазин, работа, живая речь, глаголы… '
                              'Нужен интернет',
                  ),
                  onTap: _busy ? null : () => unawaited(_look()),
                ),
            ],
          );
        },
      ),
    ),
  );
}
