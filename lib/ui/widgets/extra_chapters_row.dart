/// «Пролог, экстра…»: chapters outside of the count, each with a circle of
/// its own under the numbered ones.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/extra_chapters.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/manga_reader.dart' show readManga;
import '../theme.dart';
import 'episode_grid.dart' show EpisodeSheet, episodeColor;

class ExtraChaptersRow extends StatelessWidget {
  final Node title;
  final bool viewMode;

  /// Those that stand among the numbered circles already.
  final Set<String> but;
  const ExtraChaptersRow({
    super.key,
    required this.title,
    required this.viewMode,
    this.but = const {},
  });

  Future<void> edit(BuildContext context, ExtraChapter e) async {
    final v = context.vault;
    final added = <String>[];
    final r = await showModalBottomSheet<(EpisodeMark, bool?)>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      builder: (_) => EpisodeSheet(
        title: e.name,
        node: title,
        mark: e.mark,
        watched: e.read,
        readOnly: viewMode,
        added: added,
        onLock: (m) {
          markExtraChapter(title, e, m);
          unawaited(v.save(title));
        },
      ),
    );
    for (final id in {...added, if (r != null) ...e.mark.photos}) {
      if (!(r?.$1.photos.contains(id) ?? false)) {
        await v.removeAttachment(title, id);
      }
    }
    if (r == null) return;
    final (mark, read) = r;
    markExtraChapter(title, e, mark);
    final want = read ?? (mark.rating > 0 ? true : null);
    if (want != null && want != e.read) readExtraChapter(title, e, want);
    await v.save(title);
  }

  Future<void> toggle(BuildContext context, ExtraChapter e) async {
    final v = context.vault;
    readExtraChapter(title, e, !e.read);
    await v.save(title);
  }

  Future<void> _add(BuildContext context) async {
    final v = context.vault;
    final name = await promptText(
      context,
      'Глава без номера',
      hint: 'Пролог, Экстра 1, Эпилог…',
      required: true,
    );
    if (name == null || name.trim().isEmpty) return;
    addExtraChapter(title, name);
    await v.save(title);
  }

  Future<void> menu(BuildContext context, ExtraChapter e) async {
    final v = context.vault;
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(e.name)),
            ListTile(
              key: const Key('extraRate'),
              leading: const Icon(Icons.star_border),
              title: const Text('Оценка и заметка'),
              onTap: () => Navigator.pop(c, 'rate'),
            ),
            if (e.chapter != null)
              ListTile(
                key: const Key('extraOpen'),
                leading: const Icon(Icons.menu_book),
                title: const Text('Открыть'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
            ListTile(
              key: const Key('extraRead'),
              leading: Icon(e.read ? Icons.remove_done : Icons.done),
              title: Text(e.read ? 'Не прочитано' : 'Прочитано'),
              onTap: () => Navigator.pop(c, 'read'),
            ),
            if (e.chapter == null)
              ListTile(
                key: const Key('extraDrop'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('Убрать этот кружок'),
                onTap: () => Navigator.pop(c, 'drop'),
              ),
          ],
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    switch (r) {
      case 'rate':
        await edit(context, e);
      case 'open':
        await readManga(context, title, e.chapter);
      case 'read':
        readExtraChapter(title, e, !e.read);
        await v.save(title);
      case 'drop':
        if (!e.mark.isEmpty &&
            !await confirm(context, 'Убрать «${e.name}» с оценкой?')) {
          return;
        }
        removeExtraChapter(title, e.id);
        await v.save(title);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = [
      for (final e in extraChapters(title))
        if (!but.contains(e.id)) e,
    ];
    if (list.isEmpty && viewMode) return const SizedBox.shrink();
    final accent = context.accent;
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return Container(
      key: const Key('extraChapters'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            list.any((e) => e.between)
                ? 'Главы с точкой, пролог, экстра'
                : 'Пролог, экстра и другие без счёта',
            style: dim,
          ),
          if (!viewMode && list.any((e) => e.between))
            Text('Касание — прочитано, удержание — ещё', style: dim),
          if (list.isNotEmpty) const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in list)
                SizedBox(
                  width: 64,
                  child: InkWell(
                    key: Key('extra_${e.id}'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => unawaited(
                      viewMode
                          ? edit(context, e)
                          : e.between
                          ? toggle(context, e)
                          : menu(context, e),
                    ),
                    onLongPress: () => unawaited(
                      !viewMode && e.between
                          ? menu(context, e)
                          : edit(context, e),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: e.read
                                ? accent.withValues(alpha: 0.18)
                                : NColors.background,
                            border: Border.all(
                              color: e.read
                                  ? accent
                                  : NColors.textDim.withValues(alpha: 0.35),
                              width: 1.5,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                e.short,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: e.read ? FontWeight.w700 : null,
                                  color: e.read ? accent : null,
                                ),
                              ),
                              if (e.mark.rating > 0)
                                Text(
                                  '★${e.mark.rating}',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    height: 1,
                                    color: episodeColor(e.mark.rating),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          e.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: dim.copyWith(fontSize: 10.5, height: 1.1),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('extraAdd'),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Пролог, экстра…'),
                onPressed: () => unawaited(_add(context)),
              ),
            ),
        ],
      ),
    );
  }
}
