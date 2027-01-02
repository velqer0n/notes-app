/// «Разделить»: chapters by their first pages, picked and taken into
/// another note.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/avif.dart';
import '../../data/common_data.dart';
import '../../data/manga.dart';
import '../../data/manga_split.dart';
import '../../data/models.dart';
import '../../data/day_log.dart';
import '../../data/page_zip.dart';
import '../../data/vault.dart';
import '../../data/phone_folder.dart' show firstPageCover, sealed;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../theme.dart';
import '../widgets/note_multi_picker.dart';
import '../widgets/quiet_builder.dart';
import 'chapters_screen.dart' show chaptersWord;
import 'manga_page.dart';
import '../widgets/picture_file.dart';

/// Chapters that go to one note: one that is here ([node]) or a new one.
class Pile {
  final Node? node;
  String name;
  final Set<String> ids;

  /// A new note: its chapters are counted from 1.
  bool fromOne = true;
  Pile(this.name, this.ids, {this.node});
}

/// Where the chapters [ids] of [from] go: to a pile of [there], a new one, or
/// each to its own. Null: not said.
Future<List<Pile>?> askPiles(
  BuildContext context,
  Node from,
  Set<String> ids, {
  List<Pile> there = const [],
  List<ComicGroup> groups = const [],
}) async {
  final where = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('${chaptersWord(ids.length)}: куда?')),
            for (final (i, x) in there.indexed)
              ListTile(
                key: Key('splitPile_$i'),
                leading: const Icon(Icons.folder_copy_outlined),
                title: Text('К «${x.name}»'),
                subtitle: Text('там уже ${chaptersWord(x.ids.length)}'),
                onTap: () => Navigator.pop(c, x),
              ),
            ListTile(
              key: const Key('splitNew'),
              leading: const Icon(Icons.note_add_outlined),
              title: Text(
                ids.length == 1
                    ? 'В новую заметку'
                    : 'Все вместе в новую заметку',
              ),
              onTap: () => Navigator.pop(c, 'new'),
            ),
            if (ids.length > 1)
              ListTile(
                key: const Key('splitEach'),
                leading: const Icon(Icons.call_split),
                title: const Text('Каждую в свою новую заметку'),
                subtitle: const Text('названия можно поправить'),
                onTap: () => Navigator.pop(c, 'each'),
              ),
            ListTile(
              key: const Key('splitThere'),
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('В заметку, которая уже есть'),
              onTap: () => Navigator.pop(c, 'there'),
            ),
          ],
        ),
      ),
    ),
  );
  if (where == null || !context.mounted) return null;
  if (where is Pile) return [where..ids.addAll(ids)];
  if (where == 'there') {
    final got = await pickNotes(
      context,
      context.vault,
      exclude: from.id,
      near: from,
    );
    if (got == null || got.isEmpty) return null;
    if (got.length > 1) {
      Toasts.instance.show('Выберите одну заметку');
      return null;
    }
    final to = got.single;
    final had = there.where((x) => x.node?.id == to.id).firstOrNull;
    if (had != null) return [had..ids.addAll(ids)];
    return [
      Pile(to.displayTitle, {...ids}, node: to),
    ];
  }
  String titleOf(Set<String> l) =>
      groups.where((g) => g.ids.containsAll(l)).firstOrNull?.title ?? '';
  if (where == 'each') {
    final taken = {
      from.displayTitle.toLowerCase(),
      for (final x in there) x.name.toLowerCase(),
    };
    return [
      for (final c in chaptersOf(from))
        if (ids.contains(c.id))
          Pile(
            freeName(switch (titleOf({c.id})) {
              '' when c.shownName.isNotEmpty => c.shownName,
              '' => from.displayTitle,
              final t => t,
            }, taken),
            {c.id},
          ),
    ];
  }
  final t = await promptText(
    context,
    'Как называется комикс?',
    initial: titleOf(ids),
    ok: 'ДАЛЬШЕ',
    required: true,
  );
  if (t == null || t.trim().isEmpty) return null;
  return [
    Pile(t.trim(), {...ids}),
  ];
}

/// Takes every pile out of [from] at once, with one way back for all.
Future<bool> carryOut(BuildContext context, Node from, List<Pile> piles) async {
  final vault = context.vault;
  final temp = await context.services.tempDir();
  final undo = <UndoMove>[];
  final made = <Node>[];
  final saved = vault.remember([from.id, for (final x in piles) ?x.node?.id]);
  Future<bool> back() async {
    for (final u in undo.reversed) {
      if (!await u()) return false;
    }
    for (final n in made) {
      await vault.trash(n.id);
    }
    return true;
  }

  try {
    for (final x in piles) {
      if (x.ids.isEmpty) continue;
      var to = x.node;
      if (to == null) {
        to = await vault.createNode(
          NodeType.note,
          from.parentId,
          title: x.name.trim(),
          template: 'title',
        );
        to.data['kind'] = from.str('kind').isEmpty ? 'Манга' : from.str('kind');
        fillFromFolders(vault, to);
        made.add(to);
      }
      undo.add(
        await moveChapters(
          vault,
          from,
          to,
          x.ids,
          fromOne: x.node == null && x.fromOne,
        ),
      );
      if (x.node == null) await firstPageCover(vault, to, temp);
    }
  } catch (_) {
    await back();
    Toasts.instance.show('Не получилось, всё осталось как было');
    return false;
  }
  final count = piles.fold(0, (a, x) => a + x.ids.length);
  final live = piles.where((x) => x.ids.isNotEmpty).toList();
  // The new ones came to be empty: that is how they are left.
  for (final n in made) {
    final j = jsonDecode(jsonEncode(n.toJson())) as Map<String, dynamic>;
    saved[n.id] = j
      ..remove('attachments')
      ..['data'] = {'template': 'title', 'kind': ?n.data['kind']};
  }
  final entry = logChange(
    vault,
    '${chaptersWord(count)} из «${from.displayTitle}» → '
    '${[for (final x in live) '«${x.name}»'].join(', ')}',
    saved,
    made: made,
  );
  Toasts.instance.show(
    live.length == 1
        ? '${chaptersWord(count)} → «${live.single.name}»'
        : '${chaptersWord(count)} → заметок: ${live.length}',
    duration: const Duration(seconds: 10),
    action: ToastAction('ВЕРНУТЬ', () async {
      if (!await back()) {
        Toasts.instance.show('Главы с тех пор менялись, верните их вручную');
        return;
      }
      forgetChange(vault, entry);
    }),
  );
  return true;
}

/// Whether the numbers of a new note would change, counted from 1.
bool _counts(Pile x, List<Chapter> all) =>
    x.node == null &&
    countedFromOne([
      for (final c in all)
        if (x.ids.contains(c.id)) c,
    ]).isNotEmpty;

/// [n] was taken out of another comic by an earlier version: its chapters
/// are counted from 1, and names of such notes are looked over together.
Future<void> makeOwnComic(BuildContext context, Node n) async {
  final vault = context.vault;
  final all = takenOutWith(vault, n);
  final base = nameBeforeTail(n);
  if (base != null) {
    final taken = {
      for (final x in vault.everyNote)
        if (x.parentId == n.parentId && !all.contains(x))
          x.displayTitle.toLowerCase(),
    };
    final piles = <Pile>[];
    for (final x in all) {
      final own = await comicNameOf(vault, x);
      piles.add(
        Pile(freeName(own.isEmpty ? base : own, taken), {
          for (final c in chaptersOf(x)) c.id,
        }),
      );
    }
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _LookOver(
        piles: piles,
        chapters: {
          for (final x in all)
            for (final c in chaptersOf(x)) c.id: c,
        },
        title: all.length == 1
            ? 'Отдельный комикс'
            : 'Отдельные комиксы: ${all.length}',
        go: 'ИСПРАВИТЬ',
      ),
    );
    if (ok != true) return;
    final saved = vault.remember([for (final x in all) x.id]);
    for (final (i, x) in all.indexed) {
      x.title = piles[i].name;
      if (piles[i].fromOne) countFromOne(x);
      await vault.save(x);
    }
    _told(
      vault,
      all.length == 1 ? 'Исправлено' : 'Исправлено заметок: ${all.length}',
      saved,
    );
    return;
  }
  final saved = vault.remember([n.id]);
  if (!countFromOne(n)) {
    Toasts.instance.show('Номера тут совпали бы, оставил как есть');
    return;
  }
  await vault.save(n);
  _told(vault, 'Главы считаются с 1', saved);
}

void _told(Vault v, String text, Map<String, Map<String, dynamic>> saved) {
  final entry = logChange(v, text, saved);
  Toasts.instance.show(
    text,
    duration: const Duration(seconds: 10),
    action: ToastAction('ВЕРНУТЬ', () async {
      await v.putBack(saved);
      forgetChange(v, entry);
    }),
  );
}

/// The names of the new notes, looked over before anything moves.
Future<bool> lookOver(BuildContext context, Node from, List<Pile> piles) async {
  final by = {for (final c in chaptersOf(from)) c.id: c};
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _LookOver(piles: piles, chapters: by),
  );
  return ok ?? false;
}

/// From the list of chapters: asks and carries out at once.
Future<bool> takeChaptersOut(
  BuildContext context,
  Node from,
  Set<String> ids,
) async {
  final groups = await comicsIn(context.vault, from);
  if (!context.mounted) return false;
  final piles = await askPiles(context, from, ids, groups: groups);
  if (piles == null || !context.mounted) return false;
  final counted = piles.any((x) => _counts(x, chaptersOf(from)));
  if ((piles.length > 1 || counted) && !await lookOver(context, from, piles)) {
    return false;
  }
  if (!context.mounted) return false;
  return carryOut(context, from, piles);
}

class _LookOver extends StatefulWidget {
  final List<Pile> piles;
  final Map<String, Chapter> chapters;
  final String? title;
  final String go;
  const _LookOver({
    required this.piles,
    required this.chapters,
    this.title,
    this.go = 'РАЗЛОЖИТЬ',
  });

  @override
  State<_LookOver> createState() => _LookOverState();
}

class _LookOverState extends State<_LookOver> {
  late final _some = widget.piles.any(
    (x) => _counts(x, [...widget.chapters.values]),
  );
  bool _fromOne = true;
  late final _names = [
    for (final x in widget.piles) TextEditingController(text: x.name),
  ];

  @override
  void dispose() {
    for (final c in _names) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('splitLook'),
    title: Text(
      widget.title ?? 'Разложить по заметкам: ${widget.piles.length}',
    ),
    content: SizedBox(
      width: 420,
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: widget.piles.length + (_some ? 1 : 0),
        itemBuilder: (_, at) {
          if (_some && at == 0) {
            return SwitchListTile(
              key: const Key('splitFromOne'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Считать главы с 1'),
              subtitle: const Text('выключите, если это тот же комикс'),
              value: _fromOne,
              onChanged: (v) => setState(() => _fromOne = v),
            );
          }
          final i = at - (_some ? 1 : 0);
          final x = widget.piles[i];
          final first = [
            for (final e in widget.chapters.entries)
              if (x.ids.contains(e.key)) e.value,
          ];
          final what = x.ids.length == 1
              ? first.first.label
              : chaptersWord(x.ids.length);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Container(
                    width: 44,
                    height: 62,
                    color: NColors.panel,
                    child: first.first.away
                        ? Icon(Icons.cloud_outlined, color: NColors.textDim)
                        : _FirstPage(first.first),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: x.node != null
                      ? ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(x.name),
                          subtitle: Text('$what · заметка уже есть'),
                        )
                      : TextField(
                          key: Key('splitName_$i'),
                          controller: _names[i],
                          // The first tap picks all: a new name goes over.
                          selectAllOnFocus: true,
                          maxLines: null,
                          textInputAction: TextInputAction.done,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(labelText: what),
                          onChanged: (_) => setState(() {}),
                        ),
                ),
              ],
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('ОТМЕНА'),
      ),
      TextButton(
        key: const Key('splitGo'),
        onPressed: _names.any((c) => c.text.trim().isEmpty)
            ? null
            : () {
                for (final (i, x) in widget.piles.indexed) {
                  if (x.node != null) continue;
                  x
                    ..name = _names[i].text.trim()
                    ..fromOne = _fromOne;
                }
                Navigator.pop(context, true);
              },
        child: Text(widget.go),
      ),
    ],
  );
}

Future<void> openSplit(BuildContext context, Node n) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => SplitScreen(nodeId: n.id)),
);

class SplitScreen extends StatefulWidget {
  final String nodeId;
  const SplitScreen({super.key, required this.nodeId});

  @override
  State<SplitScreen> createState() => _SplitScreenState();
}

class _SplitScreenState extends State<SplitScreen> {
  final _chosen = <String>{};

  /// null: still looked at.
  List<ComicGroup>? _groups;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_look());
  }

  Future<void> _look() async {
    final vault = context.vault;
    final n = vault.get(widget.nodeId);
    final l = n == null ? const <ComicGroup>[] : await comicsIn(vault, n);
    if (mounted) setState(() => _groups = l);
  }

  /// Said where they go, not moved yet.
  final _piles = <Pile>[];

  Pile? _pileOf(String id) =>
      _piles.where((x) => x.ids.contains(id)).firstOrNull;

  void _free(Iterable<String> ids) {
    for (final x in _piles) {
      x.ids.removeAll(ids);
    }
    _piles.removeWhere((x) => x.ids.isEmpty);
  }

  Future<void> _assign(Node n) async {
    final ids = {..._chosen};
    final got = await askPiles(
      context,
      n,
      ids,
      there: _piles,
      groups: _groups ?? const [],
    );
    if (got == null || !mounted) return;
    setState(() {
      // Out of where they were before, but for the ones just named.
      for (final x in _piles) {
        if (!got.contains(x)) x.ids.removeAll(ids);
      }
      _piles.removeWhere((x) => x.ids.isEmpty);
      for (final x in got) {
        if (!_piles.contains(x)) _piles.add(x);
      }
      _chosen.clear();
    });
  }

  Future<void> _carry(Node n) async {
    if (!await lookOver(context, n, _piles) || !mounted) return;
    if (!await carryOut(context, n, [..._piles]) || !mounted) return;
    setState(_piles.clear);
    if (chaptersOf(n).isEmpty) Navigator.pop(context);
  }

  Future<void> _leave() async {
    final ok = await confirm(
      context,
      'Выйти?',
      message: 'Главы ещё не разложены: ничего не перенесётся.',
      ok: 'ВЫЙТИ',
    );
    if (!ok || !mounted) return;
    setState(_piles.clear);
    Navigator.pop(context);
  }

  Future<void> _peek(Chapter c) => showDialog<void>(
    context: context,
    builder: (_) => _Peek(chapter: c),
  );

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final n = vault.get(widget.nodeId);
        final list = n == null ? const <Chapter>[] : chaptersOf(n);
        final here = {for (final c in list) c.id};
        _chosen.removeWhere((id) => !here.contains(id));
        _free({for (final x in _piles) ...x.ids}.difference(here));
        final set = _piles.fold(0, (a, x) => a + x.ids.length);
        final groups = [
          for (final g in _groups ?? const <ComicGroup>[])
            if (g.ids.intersection(here) case final ids when ids.isNotEmpty)
              (title: g.title, ids: ids),
        ];
        // One title over all of them says nothing new.
        final tell = groups.any((g) => g.ids.length < list.length);
        return PopScope(
          canPop: _chosen.isEmpty && _piles.isEmpty,
          onPopInvokedWithResult: (did, _) {
            if (did) return;
            if (_chosen.isNotEmpty) return setState(_chosen.clear);
            unawaited(_leave());
          },
          child: Scaffold(
            appBar: AppBar(
              title: Text(
                _chosen.isEmpty ? 'Разделить' : 'Выбрано ${_chosen.length}',
              ),
              actions: [
                if (_chosen.isNotEmpty)
                  IconButton(
                    key: const Key('splitClear'),
                    tooltip: 'Снять выбор',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_chosen.clear),
                  ),
              ],
            ),
            body: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Отмечайте главы и говорите, куда их: в «А», в «Б», '
                          'каждую отдельно. Перенесётся всё разом, кнопкой '
                          '«Разложить». Удержание — посмотреть страницы.',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 13,
                          ),
                        ),
                        if (_groups == null)
                          const Padding(
                            padding: EdgeInsets.only(top: 10),
                            child: LinearProgressIndicator(minHeight: 2),
                          ),
                        if (tell) ...[
                          const SizedBox(height: 10),
                          const Text('В файлах указано:'),
                          for (final g in groups)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: FilterChip(
                                key: Key('splitGroup_${g.title}'),
                                label: Text('${g.title} · ${g.ids.length}'),
                                selected: _chosen.containsAll(g.ids),
                                onSelected: (on) => setState(
                                  () => on
                                      ? _chosen.addAll(g.ids)
                                      : _chosen.removeAll(g.ids),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                  sliver: SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 150,
                          mainAxisExtent: 216,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                    itemCount: list.length,
                    itemBuilder: (_, i) => _tile(list[i]),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: _chosen.isEmpty && _piles.isEmpty
                ? null
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: _chosen.isNotEmpty
                          ? Row(
                              children: [
                                if (_chosen.any((id) => _pileOf(id) != null))
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: OutlinedButton(
                                      key: const Key('splitStay'),
                                      onPressed: () => setState(() {
                                        _free({..._chosen});
                                        _chosen.clear();
                                      }),
                                      child: const Text('Оставить'),
                                    ),
                                  ),
                                Expanded(
                                  child: FilledButton.icon(
                                    key: const Key('splitMove'),
                                    icon: const Icon(
                                      Icons.drive_file_move_outline,
                                    ),
                                    label: Text(
                                      'Куда ${chaptersWord(_chosen.length)}?',
                                    ),
                                    onPressed: () => unawaited(_assign(n!)),
                                  ),
                                ),
                              ],
                            )
                          : FilledButton.icon(
                              key: const Key('splitCarry'),
                              icon: const Icon(Icons.call_split),
                              label: Text(
                                'Разложить ${chaptersWord(set)} · '
                                'заметок: ${_piles.length}',
                              ),
                              onPressed: () => unawaited(_carry(n!)),
                            ),
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _tile(Chapter c) {
    final on = _chosen.contains(c.id);
    final pile = _pileOf(c.id);
    return InkWell(
      key: Key('split_${c.id}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () =>
          setState(() => on ? _chosen.remove(c.id) : _chosen.add(c.id)),
      onLongPress: c.away ? null : () => unawaited(_peek(c)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Container(
                  clipBehavior: Clip.antiAlias,
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: on
                        ? Border.all(color: context.accent, width: 3)
                        : null,
                  ),
                  decoration: BoxDecoration(
                    color: NColors.panel,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: c.away
                      ? Icon(Icons.cloud_outlined, color: NColors.textDim)
                      : _FirstPage(c, key: ValueKey(c.att)),
                ),
                if (on)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Icon(Icons.check_circle, color: context.accent),
                  ),
                if (pile != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      key: Key('splitTo_${c.id}'),
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: const BorderRadius.vertical(
                          bottom: Radius.circular(8),
                        ),
                      ),
                      child: Text(
                        '→ ${pile.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: context.accent, fontSize: 11.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            c.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13),
          ),
          Text(
            '${c.pages} стр. · ${c.away ? 'в архиве' : packSize(c.size)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: NColors.textDim, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class _FirstPage extends StatefulWidget {
  final Chapter chapter;
  const _FirstPage(this.chapter, {super.key});

  @override
  State<_FirstPage> createState() => _FirstPageState();
}

class _FirstPageState extends State<_FirstPage> {
  Future<Uint8List?>? _bytes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bytes ??= _read();
  }

  Future<Uint8List?> _read() async {
    try {
      final z = await PageZip.open(sealed(context.vault, widget.chapter.att));
      final p = z.pages();
      return p.isEmpty ? null : await drawable(await z.read(p.first));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _bytes,
    builder: (_, s) => switch (s) {
      AsyncSnapshot(:final data?) => pictureOf(
        data,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        cacheWidth: 300,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      ),
      AsyncSnapshot(connectionState: ConnectionState.done) => const Icon(
        Icons.broken_image_outlined,
      ),
      _ => const SizedBox.shrink(),
    },
  );
}

/// The pages of a chapter over the list, without touching its place.
class _Peek extends StatefulWidget {
  final Chapter chapter;
  const _Peek({required this.chapter});

  @override
  State<_Peek> createState() => _PeekState();
}

class _PeekState extends State<_Peek> {
  Future<OpenChapter>? _open;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _open ??= OpenChapter.open(context.vault, context.services, widget.chapter);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    key: const Key('splitPeek'),
    insetPadding: const EdgeInsets.all(16),
    backgroundColor: Colors.black,
    child: Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                widget.chapter.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white),
              ),
            ),
            IconButton(
              tooltip: 'Закрыть',
              color: Colors.white,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        Expanded(
          child: FutureBuilder(
            future: _open,
            builder: (_, s) {
              if (s.hasError) {
                return const Center(
                  child: Text(
                    'Глава не открылась',
                    style: TextStyle(color: Colors.white70),
                  ),
                );
              }
              final o = s.data;
              if (o == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return PageView.builder(
                itemCount: o.pages.length,
                itemBuilder: (_, i) => PagePicture(PageImage.whole(o, i)),
              );
            },
          ),
        ),
      ],
    ),
  );
}
