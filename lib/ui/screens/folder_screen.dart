import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_tile.dart';
import '../widgets/drag_drop.dart';
import '../widgets/node_grid.dart';
import 'app_drawer.dart';
import 'search_screen.dart';

/// The main screen: a grid of folders and notes. `folderId == null` is home.
class FolderScreen extends StatefulWidget {
  final String? folderId;
  const FolderScreen({super.key, this.folderId});

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  final Set<String> _selected = {};
  FieldFilter? _filter;
  bool get _selecting => _selected.isNotEmpty;

  Future<void> _drop(List<String> ids, String? folderId) async {
    await dropInto(context, ids, folderId);
    if (mounted) setState(_selected.clear);
  }

  void _toggle(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final folder = vault.get(widget.folderId);
        if (widget.folderId != null &&
            (folder == null || vault.isHidden(folder))) {
          // Deleted while open (e.g. from another screen): leave.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.maybePop(context);
          });
          return const Scaffold();
        }
        final all = vault.children(widget.folderId);
        final available = facets(all);
        if (_filter != null &&
            !available.entries.any(
              (e) =>
                  e.key.key == _filter!.key &&
                  e.value.containsKey(_filter!.value),
            )) {
          _filter = null;
        }
        final items = _filter == null
            ? all
            : all.where(_filter!.matches).toList();
        _selected.removeWhere((id) => !items.any((n) => n.id == id));
        final isRoot = widget.folderId == null;
        final asList = vault.listViewFor(widget.folderId);
        return SecureZone(
          active: vault.path(widget.folderId).any((f) => f.isLocked),
          child: PopScope(
            canPop: !_selecting,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) setState(_selected.clear);
            },
            child: Scaffold(
              // Swipe right from anywhere opens the side menu (the very
              // edge belongs to the phone's back gesture).
              drawer: const AppDrawer(),
              drawerEdgeDragWidth: MediaQuery.sizeOf(context).width * 0.6,
              appBar: _selecting
                  ? _selectionBar(items)
                  : _normalBar(
                      folder?.displayTitle ?? 'Главная',
                      isRoot,
                      available,
                    ),
              body: Column(
                children: [
                  if (isRoot) const _BirthdayBanner(),
                  if (!isRoot)
                    FolderPathBar(
                      folderId: widget.folderId!,
                      onOpen: (id) => goToFolder(context, id),
                      onDrop: _drop,
                    ),
                  if (_filter != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: InputChip(
                          key: const Key('activeFilter'),
                          avatar: const Icon(Icons.filter_alt, size: 18),
                          label: Text(
                            '${_filter!.label}: '
                            '${vault.get(_filter!.value)?.displayTitle ?? _filter!.value} (${items.length})',
                          ),
                          onDeleted: () => setState(() => _filter = null),
                        ),
                      ),
                    ),
                  Expanded(
                    child: NodeGrid(
                      nodes: items,
                      asList: asList,
                      leading: isRoot
                          ? null
                          : FolderDropTarget(
                              folderId: folder?.parentId,
                              onDrop: _drop,
                              radius: asList ? 0 : 6,
                              child: asList
                                  ? ListTile(
                                      key: const Key('backTile'),
                                      leading: Icon(
                                        Icons.reply,
                                        color: NColors.textDim,
                                      ),
                                      title: const Text('назад'),
                                      onTap: () => Navigator.maybePop(context),
                                    )
                                  : BackTile(
                                      onTap: () => Navigator.maybePop(context),
                                    ),
                            ),
                      onDropInto: _drop,
                      onDropOnNote: (ids, note) async {
                        await dropOnNote(context, ids, note);
                        if (mounted) setState(_selected.clear);
                      },
                      dragIds: (n) => _selected.contains(n.id)
                          ? _selected.toList()
                          : [n.id],
                      selected: _selected,
                      onTap: (n) =>
                          _selecting ? _toggle(n.id) : openNode(context, n),
                      onLongPress: (n) => _selecting
                          ? _toggle(n.id)
                          : showItemActions(
                              context,
                              n,
                              onSelect: () => _toggle(n.id),
                            ),
                      empty:
                          'Пусто. Нажмите ＋, чтобы создать папку или заметку.',
                    ),
                  ),
                ],
              ),
              floatingActionButtonLocation:
                  FloatingActionButtonLocation.centerFloat,
              floatingActionButton: _selecting
                  ? null
                  : FloatingActionButton(
                      key: const Key('fab'),
                      onPressed: () =>
                          showCreateSheet(context, widget.folderId),
                      child: const Icon(Icons.add, size: 36),
                    ),
              bottomNavigationBar: _selecting
                  ? null
                  : Align(
                      alignment: Alignment.bottomRight,
                      heightFactor: 1,
                      child: SafeArea(
                        child: IconButton(
                          key: const Key('sort'),
                          tooltip: 'Сортировка',
                          icon: const Icon(
                            Icons.swap_vert,
                            color: Color(0xFF64B5F6),
                            size: 30,
                          ),
                          onPressed: () =>
                              showSortSheet(context, widget.folderId),
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }

  PreferredSizeWidget _normalBar(
    String title,
    bool isRoot,
    Map<TemplateField, Map<String, int>> available,
  ) {
    return AppBar(
      leading: isRoot
          ? Builder(
              builder: (c) => IconButton(
                icon: const Icon(Icons.menu, color: Color(0xFF8BC34A)),
                onPressed: () => Scaffold.of(c).openDrawer(),
              ),
            )
          : const BackButton(),
      title: Text(title),
      actions: [
        if (!isRoot)
          IconButton(
            tooltip: 'Домой',
            icon: const Icon(Icons.home, color: Color(0xFFE57373)),
            onPressed: () => Navigator.popUntil(context, (r) => r.isFirst),
          ),
        if (!isRoot)
          IconButton(
            tooltip: 'Изменить папку',
            icon: const Icon(Icons.tune),
            onPressed: () =>
                editFolder(context, context.vault.get(widget.folderId)!),
          ),
        if (available.isNotEmpty)
          IconButton(
            key: const Key('filter'),
            tooltip: 'Фильтр',
            icon: Icon(
              Icons.filter_alt,
              color: _filter == null ? null : NColors.yellow,
            ),
            onPressed: () => _pickFilter(available),
          ),
        IconButton(
          tooltip: 'Поиск',
          icon: const Icon(Icons.search, color: Color(0xFF64B5F6)),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SearchScreen()),
          ),
        ),
      ],
    );
  }

  String _valueLabel(TemplateField f, String v) => f.kind == FieldKind.link
      ? (context.vault.get(v)?.displayTitle ?? '—')
      : v;

  Future<void> _pickFilter(
    Map<TemplateField, Map<String, int>> available,
  ) async {
    final r = await showModalBottomSheet<FieldFilter?>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(c).size.height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(12),
            children: [
              Row(
                children: [
                  const Text('Показать только', style: TextStyle(fontSize: 16)),
                  const Spacer(),
                  if (_filter != null)
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(c, const FieldFilter('', '', '')),
                      child: const Text('СБРОСИТЬ'),
                    ),
                ],
              ),
              for (final e in available.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  child: Text(
                    e.key.label,
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final v in (e.value.keys.toList()..sort()))
                      ChoiceChip(
                        key: Key('facet_$v'),
                        label: Text('${_valueLabel(e.key, v)}  ${e.value[v]}'),
                        selected:
                            _filter == FieldFilter(e.key.key, e.key.label, v),
                        onSelected: (_) => Navigator.pop(
                          c,
                          FieldFilter(e.key.key, e.key.label, v),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
    // null = sheet dismissed: keep the current filter. Empty key = reset.
    if (!mounted || r == null) return;
    setState(() => _filter = r.key.isEmpty ? null : r);
  }

  PreferredSizeWidget _selectionBar(List<Node> items) {
    final vault = context.vault;
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: () => setState(_selected.clear),
      ),
      title: Text('Выбрано: ${_selected.length}'),
      actions: [
        IconButton(
          tooltip: 'Выбрать всё',
          icon: const Icon(Icons.select_all),
          onPressed: () =>
              setState(() => _selected.addAll(items.map((n) => n.id))),
        ),
        IconButton(
          tooltip: 'В избранное',
          icon: const Icon(Icons.star),
          onPressed: () async {
            final ids = _selected.toList();
            final allStarred = ids.every(
              (id) => vault.get(id)?.starred ?? false,
            );
            for (final id in ids) {
              final n = vault.get(id);
              if (n != null && n.starred == allStarred) {
                await vault.toggleStar(id);
              }
            }
          },
        ),
        IconButton(
          tooltip: 'Переместить',
          icon: const Icon(Icons.drive_file_move),
          onPressed: () async {
            await moveItems(context, _selected.toList());
            setState(_selected.clear);
          },
        ),
        IconButton(
          tooltip: 'Удалить',
          icon: const Icon(Icons.delete),
          onPressed: () async {
            await deleteItems(context, _selected.toList());
            setState(_selected.clear);
          },
        ),
      ],
    );
  }
}

class BackTile extends StatelessWidget {
  final VoidCallback onTap;
  const BackTile({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('backTile'),
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(2, 6, 2, 2),
        child: Column(
          children: [
            Expanded(
              child: FittedBox(
                child: Icon(Icons.reply, color: NColors.textDim, size: 48),
              ),
            ),
            SizedBox(height: 3),
            TileLabel('назад'),
          ],
        ),
      ),
    );
  }
}

Future<void> showSortSheet(BuildContext context, String? folderId) async {
  final vault = context.vault;
  var spec = vault.sortFor(folderId);
  const labels = {
    SortMode.name: 'По имени',
    SortMode.created: 'По дате создания',
    SortMode.updated: 'По дате изменения',
    SortMode.type: 'По типу',
    SortMode.rating: 'По оценке (лучшие сверху)',
  };
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) {
        Future<void> apply(SortSpec s) async {
          set(() => spec = s);
          await vault.setSort(folderId, s);
        }

        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  key: const Key('listView'),
                  secondary: const Icon(Icons.view_list),
                  title: const Text('Списком (с подробностями)'),
                  value: vault.listViewFor(folderId),
                  onChanged: (v) async {
                    await vault.setListView(folderId, v);
                    set(() {});
                  },
                ),
                const ListTile(
                  title: Text('Сортировка в этой папке'),
                  subtitle: Text(
                    'Сверху закреплённые, затем избранное, затем папки',
                  ),
                ),
                RadioGroup<SortMode>(
                  groupValue: spec.mode,
                  onChanged: (m) => apply(spec.copyWith(mode: m)),
                  child: Column(
                    children: [
                      for (final m in SortMode.values)
                        RadioListTile<SortMode>(
                          key: Key('sort_${m.name}'),
                          value: m,
                          title: Text(labels[m]!),
                        ),
                    ],
                  ),
                ),
                SwitchListTile(
                  key: const Key('sort_desc'),
                  value: spec.descending,
                  title: Text(switch (spec.mode) {
                    SortMode.name || SortMode.type => 'Обратный порядок (Я→А)',
                    SortMode.rating => 'Сначала низкие',
                    _ => 'Сначала новые',
                  }),
                  onChanged: (d) => apply(spec.copyWith(descending: d)),
                ),
                ListTile(
                  title: const Text('Какую оценку показывать'),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final (k, label) in const [
                          (ScoreKind.personal, 'Личную'),
                          (ScoreKind.criteria, 'По критериям'),
                        ])
                          ChoiceChip(
                            key: Key('score_${k.name}'),
                            label: Text(label),
                            selected: spec.score == k,
                            onSelected: (_) => apply(spec.copyWith(score: k)),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _BirthdayBanner extends StatelessWidget {
  const _BirthdayBanner();

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final up = vault.upcomingBirthdays(days: 7);
    if (up.isEmpty) return const SizedBox.shrink();
    final today = DateTime.now();
    String when(DateTime d) {
      final diff = DateTime(
        d.year,
        d.month,
        d.day,
      ).difference(DateTime(today.year, today.month, today.day)).inDays;
      if (diff == 0) return 'сегодня';
      if (diff == 1) return 'завтра';
      return DateFormat('d MMMM', 'ru').format(d);
    }

    return Card(
      color: NColors.panel,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Column(
        children: [
          for (final (n, d) in up)
            ListTile(
              dense: true,
              leading: const Icon(Icons.cake, color: Color(0xFFF48FB1)),
              title: Text('${n.displayTitle} — день рождения ${when(d)}'),
              onTap: () => openNode(context, n),
            ),
        ],
      ),
    );
  }
}
