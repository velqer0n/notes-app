/// «Разделить»: chapters by their first pages, picked and taken into
/// another note.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/manga_split.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show firstPageCover, sealed;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../theme.dart';
import '../widgets/note_multi_picker.dart';
import '../widgets/quiet_builder.dart';
import 'chapters_screen.dart' show chaptersWord;
import 'manga_page.dart';

/// Asks where the chapters [ids] of [from] go, and takes them there.
/// [name] is offered for a new note. False: nothing was done.
Future<bool> takeChaptersOut(
  BuildContext context,
  Node from,
  Set<String> ids, {
  String name = '',
}) async {
  final vault = context.vault;
  final services = context.services;
  final where = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('${chaptersWord(ids.length)}: куда перенести?'),
              subtitle: const Text(
                'Страницы, отметки и место чтения уйдут вместе с ними',
              ),
            ),
            ListTile(
              key: const Key('splitNew'),
              leading: const Icon(Icons.note_add_outlined),
              title: const Text('В новую заметку'),
              onTap: () => Navigator.pop(c, 'new'),
            ),
            ListTile(
              key: const Key('splitThere'),
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('В другую заметку'),
              onTap: () => Navigator.pop(c, 'there'),
            ),
          ],
        ),
      ),
    ),
  );
  if (where == null || !context.mounted) return false;
  Node? to;
  if (where == 'there') {
    final got = await pickNotes(context, vault, exclude: from.id, near: from);
    if (got == null || got.isEmpty) return false;
    if (got.length > 1) {
      Toasts.instance.show('Выберите одну заметку');
      return false;
    }
    to = got.single;
  } else {
    final t = await promptText(
      context,
      'Как называется комикс?',
      initial: name,
      ok: 'ПЕРЕНЕСТИ',
      required: true,
    );
    if (t == null || t.trim().isEmpty) return false;
    to = await vault.createNode(
      NodeType.note,
      from.parentId,
      title: t.trim(),
      template: 'title',
    );
    to.data['kind'] = from.str('kind').isEmpty ? 'Манга' : from.str('kind');
  }
  final UndoMove undo;
  try {
    undo = await moveChapters(vault, from, to, ids);
  } catch (_) {
    Toasts.instance.show('Не получилось перенести');
    return false;
  }
  if (where == 'new') {
    await firstPageCover(vault, to, await services.tempDir());
  }
  final target = to;
  Toasts.instance.show(
    '${chaptersWord(ids.length)} → «${target.displayTitle}»',
    action: ToastAction('ВЕРНУТЬ', () async {
      if (!await undo()) {
        Toasts.instance.show('Главы с тех пор менялись, верните их вручную');
      } else if (where == 'new') {
        await vault.trash(target.id);
      }
    }),
  );
  return true;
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

  Future<void> _move(Node n) async {
    final ids = {..._chosen};
    final name = [
      for (final g in _groups ?? const <ComicGroup>[])
        if (g.ids.containsAll(ids)) g.title,
    ].firstOrNull;
    if (!await takeChaptersOut(context, n, ids, name: name ?? '')) return;
    if (!mounted) return;
    setState(_chosen.clear);
    if (chaptersOf(n).isEmpty) Navigator.pop(context);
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
        final groups = [
          for (final g in _groups ?? const <ComicGroup>[])
            if (g.ids.intersection(here) case final ids when ids.isNotEmpty)
              (title: g.title, ids: ids),
        ];
        // One title over all of them says nothing new.
        final tell = groups.any((g) => g.ids.length < list.length);
        return PopScope(
          canPop: _chosen.isEmpty,
          onPopInvokedWithResult: (did, _) {
            if (!did) setState(_chosen.clear);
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
                          'Отметьте главы одного комикса и перенесите их. '
                          'Удержание — посмотреть страницы.',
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
            bottomNavigationBar: _chosen.isEmpty
                ? null
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: FilledButton.icon(
                        key: const Key('splitMove'),
                        icon: const Icon(Icons.drive_file_move_outline),
                        label: Text(
                          'Перенести ${chaptersWord(_chosen.length)}',
                        ),
                        onPressed: () => unawaited(_move(n!)),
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
      return p.isEmpty ? null : await z.read(p.first);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _bytes,
    builder: (_, s) => switch (s) {
      AsyncSnapshot(:final data?) => Image.memory(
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
                itemBuilder: (_, i) => PagePicture(PageImage(o, i)),
              );
            },
          ),
        ),
      ],
    ),
  );
}
