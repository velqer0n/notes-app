/// The chapters of a title: the card in its note, the whole list, and what
/// can be done with several of them (read, sent away, deleted).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/manga_archive.dart';
import '../../data/models.dart';
import '../../data/story.dart' show manyWord;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show packSize;
import '../theme.dart';
import 'manga_archive_ui.dart';
import 'manga_reader.dart';
import 'phone_folder_screen.dart';
import '../widgets/quiet_builder.dart';

String chaptersWord(int n) => '$n ${manyWord(n, 'глава', 'главы', 'глав')}';

/// Why a chapter does not open, and how it comes back.
Future<void> explainAway(BuildContext context, Node n, Chapter c) =>
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        key: const Key('chapterAway'),
        title: Text('${c.label} в архиве'),
        content: Text(
          'Страниц на телефоне нет: вы отправили их в архив и освободили '
          'место. Найдите в Телеграме файл «${safeFileName(n.displayTitle)} '
          '…» с этой главой, скачайте его и нажмите «Поделиться» → Notty '
          '(или «Вернуть из файла» здесь). Глава встанет на своё место.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(d);
              unawaited(takeBackFromFile(context));
            },
            child: const Text('ВЕРНУТЬ ИЗ ФАЙЛА'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('ПОНЯТНО'),
          ),
        ],
      ),
    );

/// «Читать: глава 80» and the way to the list, in the note of the title.
class ChaptersCard extends StatelessWidget {
  final Node node;
  const ChaptersCard({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    final list = chaptersOf(node);
    if (list.isEmpty) return const SizedBox.shrink();
    final next = nextChapter(node);
    final at = mangaPlace(node);
    final going = next != null && at?.chapter == next.id && at!.page > 0;
    final read = list.where((c) => c.read).length;
    final away = list.where((c) => c.away).length;
    final before = chaptersBefore(node);
    void answer(bool read) {
      setChaptersBefore(node, before, read);
      unawaited(context.vault.save(node));
    }

    final all = list.first.number.isEmpty || list.length == 1
        ? ''
        : ' · ${list.first.number}–${list.last.number}';
    return Container(
      key: const Key('chaptersCard'),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('chaptersOpen'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => unawaited(openChapters(context, node)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  const Icon(Icons.auto_stories),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${chaptersWord(list.length)}$all',
                          style: const TextStyle(fontSize: 16),
                        ),
                        Text(
                          [
                            read == 0
                                ? 'не начато'
                                : 'прочитано $read из ${list.length}',
                            if (away > 0) 'в архиве $away',
                          ].join(' · '),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: NColors.textDim),
                ],
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: read / list.length,
              minHeight: 3,
              backgroundColor: Colors.transparent,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: FilledButton.icon(
              key: const Key('chaptersRead'),
              icon: Icon(
                next?.away ?? false ? Icons.cloud_download : Icons.play_arrow,
              ),
              label: Text(
                next == null
                    ? 'Перечитать'
                    : '${going
                              ? 'Продолжить'
                              : read > 0
                              ? 'Дальше'
                              : 'Читать'}: ${next.label}'
                          '${going ? ', стр. ${at.page + 1}' : ''}',
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () => unawaited(readManga(context, node)),
            ),
          ),
          if (before > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 4, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      before == 1
                          ? 'Глава 1 уже прочитана?'
                          : 'Главы 1–$before уже прочитаны?',
                      style: TextStyle(color: NColors.textDim, fontSize: 13),
                    ),
                  ),
                  TextButton(
                    key: const Key('beforeNo'),
                    onPressed: () => answer(false),
                    child: const Text('НЕТ'),
                  ),
                  TextButton(
                    key: const Key('beforeYes'),
                    onPressed: () => answer(true),
                    child: const Text('ДА'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> openChapters(BuildContext context, Node n) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => ChaptersScreen(nodeId: n.id)),
);

class ChaptersScreen extends StatefulWidget {
  final String nodeId;

  /// The chapter being read.
  final String? now;

  /// Opened from the reader: a tap gives the chapter back.
  final bool pick;
  const ChaptersScreen({
    super.key,
    required this.nodeId,
    this.now,
    this.pick = false,
  });

  @override
  State<ChaptersScreen> createState() => _ChaptersScreenState();
}

class _ChaptersScreenState extends State<ChaptersScreen> {
  final _chosen = <String>{};
  static const _row = 60.0;
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  void _toggle(String id) => setState(
    () => _chosen.contains(id) ? _chosen.remove(id) : _chosen.add(id),
  );

  Future<void> _mark(Node n, bool read) async {
    markChapters(n, {..._chosen}, read);
    setState(_chosen.clear);
    await context.vault.save(n);
  }

  Future<void> _delete(Node n) async {
    final vault = context.vault;
    final ids = {..._chosen};
    final ok = await confirm(
      context,
      'Удалить ${chaptersWord(ids.length)}?',
      message:
          'Удалятся и страницы, и отметки. Чтобы только освободить место, '
          'отправьте главы в архив.',
      ok: 'УДАЛИТЬ',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(_chosen.clear);
    await deleteChapters(vault, n, ids);
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final n = vault.get(widget.nodeId);
        final list = n == null ? const <Chapter>[] : chaptersOf(n);
        final now = widget.now ?? (n == null ? null : nextChapter(n)?.id);
        _chosen.removeWhere((id) => !list.any((c) => c.id == id));
        final some = _chosen.isNotEmpty;
        final picked = list.where((c) => _chosen.contains(c.id)).toList();
        final here = picked.where((c) => !c.away).toList();
        _scroll ??= ScrollController(
          initialScrollOffset:
              (list.indexWhere((c) => c.id == now) - 3).clamp(0, 1 << 20) *
              _row,
        );
        return PopScope(
          canPop: !some,
          onPopInvokedWithResult: (did, _) {
            if (!did) setState(_chosen.clear);
          },
          child: Scaffold(
            appBar: some
                ? AppBar(
                    leading: IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(_chosen.clear),
                    ),
                    title: Text(
                      '${_chosen.length} · '
                      '${packSize(here.fold(0, (a, c) => a + c.size))}',
                    ),
                    actions: [
                      IconButton(
                        key: const Key('chaptersAll'),
                        tooltip: 'Выбрать все',
                        icon: const Icon(Icons.select_all),
                        onPressed: () => setState(
                          () => _chosen.addAll([for (final c in list) c.id]),
                        ),
                      ),
                    ],
                  )
                : AppBar(
                    title: Text(n?.displayTitle ?? 'Главы'),
                    actions: [
                      PopupMenuButton<String>(
                        key: const Key('chaptersMenu'),
                        onSelected: (v) => unawaited(switch (v) {
                          'send' => sendToArchive(context, n!, {
                            for (final c in list)
                              if (!c.away) c.id,
                          }),
                          'free' => freeSpaceOf(context, n!),
                          'back' => takeBackFromFile(context),
                          _ => addPhoneFolder(context, n!.parentId),
                        }),
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            key: Key('chaptersSend'),
                            value: 'send',
                            child: Text('Отправить всё в архив'),
                          ),
                          if (list.any((c) => !c.away && c.sent > 0))
                            const PopupMenuItem(
                              key: Key('chaptersFree'),
                              value: 'free',
                              child: Text('Освободить место'),
                            ),
                          const PopupMenuItem(
                            value: 'back',
                            child: Text('Вернуть главы из файла'),
                          ),
                          const PopupMenuItem(
                            value: 'folder',
                            child: Text('Добавить главы с телефона'),
                          ),
                        ],
                      ),
                    ],
                  ),
            body: ListView.builder(
              controller: _scroll,
              itemExtent: _row,
              itemCount: list.length,
              itemBuilder: (context, i) {
                final c = list[i];
                final on = _chosen.contains(c.id);
                return ListTile(
                  key: Key('chapter_${c.id}'),
                  selected: on || c.id == now,
                  leading: Icon(
                    on
                        ? Icons.check_circle
                        : c.read
                        ? Icons.done_all
                        : c.id == now
                        ? Icons.play_arrow
                        : Icons.circle_outlined,
                    color: on || c.id == now
                        ? context.accent
                        : c.read
                        ? NColors.textDim
                        : NColors.textDim.withValues(alpha: 0.4),
                  ),
                  title: Text(
                    c.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: c.read || c.away
                        ? TextStyle(color: NColors.textDim)
                        : null,
                  ),
                  subtitle: Text(
                    [
                      if (c.pages > 0) '${c.pages} стр.',
                      c.away ? 'в архиве' : packSize(c.size),
                      if (c.read) 'прочитано',
                      if (!c.away && c.sent > 0) 'есть копия в архиве',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  trailing: c.away
                      ? Icon(Icons.cloud_outlined, color: NColors.textDim)
                      : null,
                  onTap: some
                      ? () => _toggle(c.id)
                      : c.away
                      ? () => unawaited(explainAway(context, n!, c))
                      : widget.pick
                      ? () => Navigator.pop(context, c)
                      : () => unawaited(readManga(context, n!, c)),
                  onLongPress: () => _toggle(c.id),
                );
              },
            ),
            bottomNavigationBar: !some
                ? null
                : BottomAppBar(
                    height: 68,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _act(
                          'chMark',
                          picked.every((c) => c.read)
                              ? Icons.remove_done
                              : Icons.done_all,
                          picked.every((c) => c.read)
                              ? 'Не читал'
                              : 'Прочитано',
                          () => _mark(n!, !picked.every((c) => c.read)),
                        ),
                        _act(
                          'chSend',
                          Icons.send,
                          'В архив',
                          here.isEmpty
                              ? null
                              : () {
                                  final ids = {for (final c in here) c.id};
                                  setState(_chosen.clear);
                                  unawaited(sendToArchive(context, n!, ids));
                                },
                        ),
                        _act(
                          'chDelete',
                          Icons.delete_outline,
                          'Удалить',
                          () => _delete(n!),
                        ),
                      ],
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _act(String key, IconData icon, String label, VoidCallback? onTap) =>
      TextButton(
        key: Key(key),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            Text(label, style: const TextStyle(fontSize: 12)),
          ],
        ),
      );
}
