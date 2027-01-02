import 'package:material_ui/material_ui.dart';

import 'similar_media.dart' show openSimilar;
import '../part_lock.dart';
import '../screens/common_data_screen.dart';
import '../compare/compare_screen.dart';
import '../folder_pack_ui.dart' show exportSeveralFlow;
import '../folder_clean.dart';
import '../folder_shrink.dart';
import '../pdf_export.dart' show sharePdfOfSeveral;
import '../../data/models.dart';
import '../../data/suggest.dart';
import '../../data/templates.dart';
import '../../services/read_aloud.dart' show storiesToHear;
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show showSnack;
import '../dialogs/mass_edit.dart';
import '../dialogs/selection_info.dart';
import '../dialogs/to_universe.dart';
import '../loved.dart';
import '../navigation.dart';
import '../story/say_bar.dart' show listenInRow;
import 'attachments_view.dart' show NotePickerDialog;
import 'relations_view.dart' show addToGroup;
import '../ages/age_mark.dart';

/// What can be done with several notes at once: the bar of a folder and of
/// the lists of the side menu while something is chosen.
class SelectionBar extends StatelessWidget implements PreferredSizeWidget {
  /// Everything on the screen, in its order.
  final List<Node> items;

  /// The screen's own set: changed here, then [onChanged].
  final Set<String> selected;
  final String? folderId;

  /// Only a part is shown (a filter, a search).
  final bool filtered;
  final VoidCallback onChanged;
  const SelectionBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
    this.folderId,
    this.filtered = false,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight + 40);

  void _clear() {
    selected.clear();
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    // Moved away, the chosen are no longer here and this bar goes before the
    // work is over: what it asks and says then is the screen's.
    final screen = Scaffold.of(context).context;
    return AppBar(
      leading: IconButton(icon: const Icon(Icons.close), onPressed: _clear),
      // Everything shown on screen: with a filter — only what it found.
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(40),
        child: Padding(
          padding: const EdgeInsets.only(left: 16, right: 4, bottom: 4),
          child: Row(
            children: [
              // Six buttons above leave no room for it there.
              Expanded(
                child: Text(
                  '${selected.length} из ${items.length}',
                  key: const Key('selectedCount'),
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              TextButton.icon(
                key: const Key('selectAll'),
                icon: Icon(
                  selected.length == items.length
                      ? Icons.deselect
                      : Icons.select_all,
                ),
                label: Text(
                  selected.length == items.length
                      ? 'СНЯТЬ ВСЁ'
                      : filtered
                      ? 'ВСЁ НАЙДЕННОЕ (${items.length})'
                      : 'ВСЁ НА ЭКРАНЕ (${items.length})',
                ),
                onPressed: () {
                  final loved = lovedHolders(vault);
                  final r = pickNext(
                    items,
                    (n) => selected.contains(n.id),
                    (n) => loved.contains(n.id),
                  );
                  if (r.clear) selected.clear();
                  selected.addAll(r.pick.map((n) => n.id));
                  tellLeft(r.left.length, () {
                    if (selected.isEmpty) return;
                    selected.addAll(r.left.map((n) => n.id));
                    onChanged();
                  });
                  onChanged();
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        PopupMenuButton<String>(
          key: const Key('selMore'),
          onSelected: (v) async {
            final ids = selected.toList();
            switch (v) {
              case 'age':
                if (await markAgeOfNotes(screen, [
                  for (final id in ids) ?vault.get(id),
                ])) {
                  _clear();
                }
              case 'info':
                await showSelectionInfo(screen, ids);
              case 'clean':
                await openFolderClean(screen, ids);
              case 'shrink':
                await openFolderShrink(screen, ids);
              case 'packOut':
                if (await exportSeveralFlow(
                  screen,
                  ids,
                  from: vault.get(folderId ?? ''),
                )) {
                  _clear();
                }
              case 'pdf':
                if (await sharePdfOfSeveral(
                  screen,
                  ids,
                  from: vault.get(folderId ?? ''),
                )) {
                  _clear();
                }
              case 'pin':
                final pinned = ids.every(
                  (id) => vault.get(id)?.pinned ?? false,
                );
                for (final id in ids) {
                  if (vault.get(id)?.pinned == pinned) {
                    await vault.togglePin(id);
                  }
                }
              case 'author':
                if (await openCommonData(screen, ids)) _clear();
              case 'same':
                await openSimilar(screen, ids);
              case 'compare':
                await compareNotes(screen, [
                  for (final id in ids) ?vault.get(id),
                ]);
              case 'listen':
                // In the order of the screen, not of the choosing.
                final l = storiesToHear([
                  for (final n in items)
                    if (selected.contains(n.id)) n,
                ]);
                if (l.isEmpty) {
                  showSnack(screen, 'Среди выбранного нет рассказов');
                  return;
                }
                await listenInRow(screen, l);
                _clear();
              case 'star':
                final allStarred = ids.every(
                  (id) => vault.get(id)?.starred ?? false,
                );
                for (final id in ids) {
                  final n = vault.get(id);
                  if (n != null && n.starred == allStarred) {
                    await vault.toggleStar(id);
                  }
                }
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              key: Key('selInfo'),
              value: 'info',
              child: Text('Сведения'),
            ),
            const PopupMenuItem(
              key: Key('selClean'),
              value: 'clean',
              child: Text('Освободить место, кроме избранного'),
            ),
            const PopupMenuItem(
              key: Key('selShrink'),
              value: 'shrink',
              child: Text('Сжать фото и видео'),
            ),
            const PopupMenuItem(
              key: Key('selSame'),
              value: 'same',
              child: Text('Найти одинаковые файлы'),
            ),
            const PopupMenuItem(
              key: Key('selAuthor'),
              value: 'author',
              child: Text('Общие данные: автор, язык, теги…'),
            ),
            if (selected.length == 2)
              const PopupMenuItem(
                key: Key('selCompare'),
                value: 'compare',
                child: Text('Сравнить файлы двух заметок'),
              ),
            const PopupMenuItem(
              key: Key('selAge'),
              value: 'age',
              child: Text('Возраст'),
            ),
            const PopupMenuItem(
              key: Key('selStar'),
              value: 'star',
              child: Text('В избранное / убрать'),
            ),
            const PopupMenuItem(
              key: Key('selPin'),
              value: 'pin',
              child: Text('Закрепить / открепить'),
            ),
            const PopupMenuItem(
              key: Key('selPackOut'),
              value: 'packOut',
              child: Text('Выгрузить в файл (с паролем)'),
            ),
            const PopupMenuItem(
              key: Key('selPdf'),
              value: 'pdf',
              child: Text('Сохранить в PDF'),
            ),
            const PopupMenuItem(
              key: Key('selListen'),
              value: 'listen',
              child: Locked({
                Needs.voice,
              }, child: Text('Слушать рассказы подряд')),
            ),
          ],
        ),
        IconButton(
          key: const Key('massEdit'),
          tooltip: 'Изменить',
          icon: const Icon(Icons.edit_note),
          onPressed: () =>
              massEdit(screen, [for (final id in selected) ?vault.get(id)]),
        ),
        IconButton(
          key: const Key('toGroup'),
          tooltip: 'В организацию / клан',
          icon: const Icon(Icons.groups),
          onPressed: () async {
            final nodes = [
              for (final id in selected)
                if (vault.get(id) case final n? when !n.isFolder) n,
            ];
            if (nodes.isEmpty) return;
            final g = await showDialog<Node>(
              context: screen,
              builder: (_) => NotePickerDialog(
                vault: vault,
                exclude: '',
                hint: 'В какую организацию или клан?',
                filter: (n) => n.template?.id == 'group',
                rank: (n) => suggestScore(vault, nodes.first, n),
                allowCreate: true,
                createTemplate: 'group',
                createIn: folderId,
              ),
            );
            if (g == null || !screen.mounted) return;
            final saved = vault.remember([g.id, for (final n in nodes) n.id]);
            await addToGroup(screen, g, nodes, undo: saved);
            _clear();
          },
        ),
        IconButton(
          key: const Key('toUniverse'),
          tooltip: 'Во вселенную / к тайтлу',
          icon: const Icon(Icons.public),
          onPressed: () async {
            await toUniverse(screen, selected.toList());
            _clear();
          },
        ),
        IconButton(
          tooltip: 'Переместить',
          icon: const Icon(Icons.drive_file_move),
          onPressed: () async {
            await moveItems(screen, selected.toList());
            _clear();
          },
        ),
        IconButton(
          tooltip: 'Удалить',
          icon: const Icon(Icons.delete),
          onPressed: () async {
            await deleteItems(screen, selected.toList());
            _clear();
          },
        ),
      ],
    );
  }
}
