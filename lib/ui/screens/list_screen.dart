import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart' show hasMark;
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart' show ensureFolderOpen;
import '../theme.dart';
import '../shiki_list_import.dart';
import '../navigation.dart';
import '../widgets/node_grid.dart';
import '../widgets/status_card.dart' show hookLevel;
import '../widgets/title_header.dart'
    show statusIcon, statusLabel, titleStatuses;
import 'app_drawer.dart' show WithDrawer;
import '../widgets/quiet_builder.dart';

enum ListKind { allNotes, favorites, type, template, mark }

/// Flat views across all folders: all notes, favourites, accounts, people.
class ListScreen extends StatelessWidget {
  final ListKind kind;
  final NodeType? type;
  final String? template;

  /// For [ListKind.mark]: characters with this mark ("Вайфу").
  final String? mark;

  /// Titles only: just those with this status ("Может быть").
  final String? status;
  const ListScreen({
    super.key,
    required this.kind,
    this.type,
    this.template,
    this.mark,
    this.status,
  });

  bool get _titles => kind == ListKind.template && template == 'title';

  /// Which notes belong here (also those still behind a password).
  bool _fits(Node n) => switch (kind) {
    ListKind.allNotes => true,
    ListKind.favorites => n.starred,
    ListKind.type => n.type == type,
    ListKind.template =>
      n.type == NodeType.note &&
          n.data['template'] == template &&
          (status == null || n.data['status'] == status),
    ListKind.mark => hasMark(n, mark ?? ''),
  };

  String get title => switch (kind) {
    ListKind.allNotes => 'Все заметки',
    ListKind.favorites => 'Избранное',
    ListKind.type => type == NodeType.account ? 'Учётки' : 'Люди',
    ListKind.mark => mark ?? '',
    ListKind.template => switch (template) {
      'card' => 'Карты',
      'doc' => 'Документы',
      'med' => 'Лекарства',
      'title' => status == null ? 'Тайтлы' : statusLabel(status!, ''),
      'character' => 'Персонажи',
      'story' => 'Рассказы',
      'recipe' => 'Рецепты',
      'place' => 'Места',
      'top' => 'Топы',
      'wifi' => 'Wi‑Fi',
      'ecp' => 'ЭЦП',
      'car' => 'Авто',
      'workout' => 'Тренировки',
      'group' => 'Организации',
      'tier' => 'Тир-листы',
      'technique' => 'Техники',
      'location' => 'Локации',
      _ => templateById(template)?.name ?? '',
    },
  };

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (_titles)
            IconButton(
              key: const Key('shikiListImport'),
              tooltip: 'Список с Shikimori',
              icon: const Icon(Icons.cloud_download_outlined),
              onPressed: () => importShikiList(context),
            ),
        ],
      ),
      body: QuietBuilder(
        listenable: vault,
        builder: (context, _) {
          final nodes = switch (kind) {
            ListKind.allNotes => vault.allNotes(),
            ListKind.favorites => vault.favorites(),
            ListKind.type => vault.byType(type!),
            ListKind.template || ListKind.mark =>
              vault.allNotes().where(_fits).toList()..sort((a, b) {
                // "May watch": what pulls most first.
                if (status == 'Может быть') {
                  final l = hookLevel(b).compareTo(hookLevel(a));
                  if (l != 0) return l;
                }
                return a.displayTitle.compareTo(b.displayTitle);
              }),
          };
          final locked = vault.lockedMatches(_fits);
          final secret =
              type == NodeType.account ||
              template == 'card' ||
              template == 'doc' ||
              template == 'ecp' ||
              template == 'wifi';
          return SecureZone(
            active: secret,
            child: Column(
              children: [
                if (_titles) _statusBar(context),
                if (locked.isNotEmpty) _lockedBar(context, locked),
                Expanded(
                  child: NodeGrid(
                    nodes: nodes,
                    onTap: (n) => openNode(context, n),
                    onLongPress: (n) => showItemActions(context, n),
                    empty: locked.isNotEmpty
                        ? 'Всё — в закрытых папках. Нажмите на папку выше.'
                        : kind == ListKind.favorites
                        ? 'Здесь появятся элементы со звёздочкой'
                        : 'Пока ничего нет',
                  ),
                ),
              ],
            ),
          );
        },
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: kind == ListKind.type || kind == ListKind.template
          ? FloatingActionButton(
              onPressed: () => createAndOpen(
                context,
                type ?? NodeType.note,
                null,
                template: template,
                preset: status == null ? null : {'status': status!},
              ),
              child: const Icon(Icons.add, size: 36),
            )
          : null,
    );
  }

  /// Все · Смотрю · Может посмотрю · …: one tap to a status.
  Widget _statusBar(BuildContext context) {
    final vault = context.vault;
    final counts = <String, int>{};
    for (final n in vault.allNotes()) {
      if (n.data['template'] != 'title') continue;
      final s = n.str('status');
      counts[s] = (counts[s] ?? 0) + 1;
    }
    void go(String? s) => Navigator.pushReplacement(
      context,
      PageRouteBuilder(
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => WithDrawer(
          child: ListScreen(
            kind: ListKind.template,
            template: 'title',
            status: s,
          ),
        ),
      ),
    );
    return SizedBox(
      height: 48,
      child: SingleChildScrollView(
        key: const Key('titleStatusBar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: const Key('titleFilter_all'),
                label: const Text('Все'),
                selected: status == null,
                onSelected: (_) => go(null),
              ),
            ),
            for (final s in titleStatuses)
              if ((counts[s] ?? 0) > 0 || status == s)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _Seen(
                    on: status == s,
                    child: ChoiceChip(
                      key: Key('titleFilter_$s'),
                      // The tick would lie over the picture.
                      showCheckmark: false,
                      avatar: Icon(statusIcon(s), size: 16),
                      label: Text('${statusLabel(s, '')} · ${counts[s] ?? 0}'),
                      selected: status == s,
                      onSelected: (_) => go(s),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  /// "🔒 В закрытых папках: Секреты (3)": names stay hidden until opened.
  Widget _lockedBar(BuildContext context, Map<Node, List<Node>> locked) {
    final vault = context.vault;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          Icon(Icons.lock, size: 18, color: NColors.textDim),
          const SizedBox(width: 6),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final MapEntry(key: folder, value: notes)
                      in locked.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        key: Key('lockedIn_${folder.id}'),
                        avatar: const Icon(Icons.lock_open, size: 16),
                        label: Text('${folder.displayTitle} (${notes.length})'),
                        onPressed: () async {
                          // The note needing the fewest passwords: its
                          // folders are asked for one after another.
                          final n = notes.reduce(
                            (a, b) =>
                                vault
                                        .path(a.parentId)
                                        .where(vault.needsUnlock)
                                        .length <=
                                    vault
                                        .path(b.parentId)
                                        .where(vault.needsUnlock)
                                        .length
                                ? a
                                : b,
                          );
                          final parent = vault.get(n.parentId);
                          if (parent == null) return;
                          await ensureFolderOpen(context, vault, parent);
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Scrolls the row so that the chosen chip is on the screen.
class _Seen extends StatefulWidget {
  final bool on;
  final Widget child;
  const _Seen({required this.on, required this.child});

  @override
  State<_Seen> createState() => _SeenState();
}

class _SeenState extends State<_Seen> {
  @override
  void initState() {
    super.initState();
    if (!widget.on) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
