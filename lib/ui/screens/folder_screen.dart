import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/kind_groups.dart';
import '../../data/orgs.dart' show OrgIndex;
import '../../data/suggest.dart';
import '../widgets/universe_hub.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../dialogs/selection_info.dart';
import '../dialogs/mass_edit.dart';
import '../dialogs/to_universe.dart';
import '../home_blocks.dart';
import '../navigation.dart';
import '../dialogs/dialogs.dart' show showSnack;
import '../../services/read_aloud.dart' show storiesToHear, shareCast;
import '../story/cast_screen.dart';
import '../story/say_bar.dart' show listenInRow;
import '../theme.dart';
import '../widgets/drag_drop.dart';
import '../widgets/node_grid.dart';
import '../widgets/continue_strip.dart';
import '../widgets/release_banner.dart';
import '../widgets/attachments_view.dart' show NotePickerDialog;
import '../widgets/relations_view.dart' show addToGroup;
import 'app_drawer.dart';
import 'search_screen.dart';
import '../widgets/quiet_builder.dart';
import '../loved.dart';

/// The main screen: a grid of folders and notes. `folderId == null` is home.
class FolderScreen extends StatefulWidget {
  final String? folderId;
  const FolderScreen({super.key, this.folderId});

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  /// Left once the folder was gone: never pop a second screen.
  bool _left = false;

  final Set<String> _selected = {};

  /// Filters, «inside subfolders» and the kind chip of each folder stay
  /// as they were left while the app runs.
  static final _savedFilters = <String, List<FieldFilter>>{};
  static final _savedDeep = <String, bool>{};
  static final _savedKind = <String, String>{};
  // Per vault too: another vault (or after a lock) starts clean.
  String get _key =>
      '${identityHashCode(context.vault)}:${widget.folderId ?? ''}';

  late final List<FieldFilter> _filters = _savedFilters.putIfAbsent(
    _key,
    () => [],
  );

  /// Filter inside subfolders too; null = default (yes on the home screen).
  bool? get _deep => _savedDeep[_key];
  set _deep(bool? v) =>
      v == null ? _savedDeep.remove(_key) : _savedDeep[_key] = v;

  /// Only this kind of note shown ('Персонажи', 'Тайтлы'…); null = all.
  String? get _kind => _savedKind[_key];
  set _kind(String? v) =>
      v == null ? _savedKind.remove(_key) : _savedKind[_key] = v;
  bool get _selecting => _selected.isNotEmpty;

  late final _app = context.app;
  bool _entered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_entered && widget.folderId != null) {
      _entered = true;
      _app.enterPlace(widget.folderId!);
    }
  }

  @override
  void dispose() {
    if (_entered) _app.leavePlace(widget.folderId!);
    // Leaving a password folder's screen re-locks it, if asked to.
    final id = widget.folderId;
    if (id != null && _app.isUnlocked) {
      final v = _app.vault;
      final f = v.get(id);
      if (f != null && f.isLocked && v.settings.relockOnLeave) {
        v.relockFolder(id);
      }
    }
    super.dispose();
  }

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
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final folder = vault.get(widget.folderId);
        if (widget.folderId != null &&
            (folder == null || vault.isHidden(folder))) {
          // Deleted while open (e.g. from another screen): leave.
          if (!_left) {
            _left = true;
            leaveGone(context);
          }
          return const Scaffold();
        }
        final all = vault.children(widget.folderId);
        final deep = _deep ?? widget.folderId == null;
        final scope = deep ? vault.notesUnder(widget.folderId) : all;
        final available = facets(scope);
        _filters.removeWhere(
          (f) => !available.entries.any(
            (e) => e.key.key == f.key && e.value.containsKey(f.value),
          ),
        );
        final unfiltered = _filters.isEmpty
            ? all
            : scope.where((n) => matchesAll(n, _filters)).toList();
        // Kinds chips when a folder mixes several (a universe: titles,
        // characters, organisations, events…). A kind gathers its notes from
        // the subfolders too, without copies; folders stay this folder's own.
        final deepPool = _filters.isEmpty
            ? vault.notesUnder(widget.folderId)
            : scope.where((n) => !n.isFolder).toList();
        final byKind = <String, List<Node>>{};
        for (final n in deepPool) {
          byKind.putIfAbsent(kindGroupOf(n), () => []).add(n);
        }
        final folders = all.where((n) => n.isFolder).toList();
        if (folders.isNotEmpty) byKind['Папки'] = folders;
        final shown = byKind.values.fold(0, (a, l) => a + l.length);
        final showKinds = byKind.length > 1 && shown >= 8;
        final kindParts = (_kind ?? '').split('|');
        var kind = kindParts.first.isEmpty ? null : kindParts.first;
        var sub = kindParts.length > 1 ? kindParts[1] : null;
        if (!showKinds || !byKind.containsKey(kind)) kind = sub = null;
        final orgs = vault.orgIndex();
        var items = kind == null ? unfiltered : byKind[kind]!;
        if (sub != null) {
          final s = sub;
          final fit = items.where((n) => fitsKindSub(n, s, orgs)).toList();
          if (fit.isEmpty) {
            sub = null;
          } else {
            items = fit;
          }
        }
        _kind = kind == null ? null : (sub == null ? kind : '$kind|$sub');
        _selected.removeWhere((id) => !items.any((n) => n.id == id));
        final isRoot = widget.folderId == null;
        final asList = vault.listViewFor(widget.folderId);
        final kinds = !showKinds || _selecting
            ? null
            : SizedBox(
                height: 44,
                child: ListView(
                  key: const Key('kindChips'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: const Key('kind_all'),
                        label: Text('Все ${unfiltered.length}'),
                        selected: kind == null,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _kind = null),
                      ),
                    ),
                    for (final g in kindGroups)
                      if (byKind.containsKey(g))
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _kindChip(
                            g,
                            byKind[g]!,
                            orgs,
                            kind == g ? sub : null,
                            selected: kind == g,
                          ),
                        ),
                  ],
                ),
              );
        final blocks = !isRoot || _selecting || _filters.isNotEmpty
            ? const <HomeBlock>[]
            : [
                for (final (b, on) in homeBlocks(vault.settings))
                  if (on) b,
              ];
        final here = blocks.indexOf(HomeBlock.folders);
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
              drawerEdgeDragWidth: drawerSwipeWidth(context),
              appBar: _selecting
                  ? _selectionBar(items)
                  : _normalBar(
                      folder?.displayTitle ?? 'Главная',
                      isRoot,
                      available,
                    ),
              body: Column(
                children: [
                  if (!isRoot)
                    FolderPathBar(
                      folderId: widget.folderId!,
                      onOpen: (id) => goToFolder(context, id),
                      onDrop: _drop,
                    ),
                  if (folder != null &&
                      folder.isUniverse &&
                      !_selecting &&
                      _filters.isEmpty)
                    UniverseHub(folder: folder),
                  if (!isRoot && !_selecting)
                    if (_stories(items) case final l when l.length > 1)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Wrap(
                            children: [
                              TextButton.icon(
                                key: const Key('listenInRow'),
                                icon: const Icon(Icons.headphones, size: 20),
                                label: Text('Слушать подряд · ${l.length}'),
                                onPressed: () => listenInRow(context, l),
                              ),
                              TextButton.icon(
                                key: const Key('folderVoices'),
                                icon: const Icon(
                                  Icons.record_voice_over_outlined,
                                  size: 20,
                                ),
                                label: const Text('Голоса папки'),
                                onPressed: () => _voices(folder!),
                              ),
                            ],
                          ),
                        ),
                      ),
                  if (!isRoot) ?kinds,
                  if (_filters.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: InputChip(
                          key: const Key('activeFilter'),
                          avatar: const Icon(Icons.filter_alt, size: 18),
                          label: Text(
                            '${_filters.map((f) => vault.get(f.value)?.displayTitle ?? f.value).join(', ')}'
                            '${deep ? ' · во всех папках' : ''} (${items.length})',
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => _pickFilter(),
                          onDeleted: () => setState(_filters.clear),
                        ),
                      ),
                    ),
                  Expanded(
                    child: NodeGrid(
                      nodes: items,
                      asList: asList,
                      before: [
                        if (blocks.isNotEmpty)
                          for (final b in blocks.take(here)) _block(b),
                        if (isRoot) ?kinds,
                      ],
                      after: [
                        if (blocks.isNotEmpty)
                          for (final b in blocks.skip(here + 1)) _block(b),
                      ],
                      onDropInto: _drop,
                      onDropOnNote: (ids, note) async {
                        await dropOnNote(context, ids, note);
                        if (mounted) setState(_selected.clear);
                      },
                      dragIds: (n) => _selected.contains(n.id)
                          ? _selected.toList()
                          : [n.id],
                      selected: _selected,
                      onTap: (n) => _selecting
                          ? _toggle(n.id)
                          : openNode(
                              context,
                              n,
                              around: [
                                for (final x in items)
                                  if (!x.isFolder) x.id,
                              ],
                            ),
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
              floatingActionButton: _selecting
                  ? null
                  : FloatingActionButton(
                      key: const Key('fab'),
                      onPressed: () =>
                          showCreateSheet(context, widget.folderId),
                      child: const Icon(Icons.add, size: 32),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _block(HomeBlock b) => switch (b) {
    HomeBlock.birthdays => const _BirthdayBanner(),
    HomeBlock.releases => const ReleaseBanner(),
    HomeBlock.reminders => const RemindersBlock(),
    HomeBlock.next => const ContinueStrip(),
    HomeBlock.recent => const RecentBlock(),
    HomeBlock.folders => const SizedBox.shrink(),
  };

  /// Stories here or, when there are only folders of them, deeper.
  List<Node> _stories(List<Node> items) {
    final l = storiesToHear(items);
    if (l.length > 1 || _filters.isNotEmpty) return l;
    return storiesToHear(context.vault.notesUnder(widget.folderId));
  }

  /// One set of voices for every story of the folder.
  Future<void> _voices(Node folder) async {
    final vault = context.vault;
    if (folder.data['cast'] is! Map) {
      shareCast(vault, folder);
      await vault.save(folder, touch: false);
    }
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => CastScreen(nodeId: folder.id)),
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
            tooltip: 'Изменить папку',
            icon: const Icon(Icons.tune),
            onPressed: () =>
                editFolder(context, context.vault.get(widget.folderId)!),
          ),
        if (available.isNotEmpty ||
            context.vault.childCount(widget.folderId ?? '') > 0 ||
            isRoot)
          IconButton(
            key: const Key('filter'),
            tooltip: 'Фильтр',
            icon: Icon(
              Icons.filter_alt,
              color: _filters.isEmpty ? null : NColors.yellow,
            ),
            onPressed: _pickFilter,
          ),
        IconButton(
          key: const Key('sort'),
          tooltip: 'Сортировка',
          icon: const Icon(Icons.swap_vert),
          onPressed: () => showSortSheet(context, widget.folderId),
        ),
        IconButton(
          tooltip: 'Поиск',
          icon: const Icon(Icons.search, color: Color(0xFF64B5F6)),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => SearchScreen(folderId: widget.folderId),
            ),
          ),
        ),
      ],
    );
  }

  String _valueLabel(TemplateField f, String v) => f.kind == FieldKind.link
      ? (context.vault.get(v)?.displayTitle ?? '—')
      : v;

  /// Filter sheet: changes apply at once; several values can be chosen.
  Future<void> _pickFilter() async {
    final vault = context.vault;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final deep = _deep ?? widget.folderId == null;
          final scope = deep
              ? vault.notesUnder(widget.folderId)
              : vault.children(widget.folderId);
          final available = facets(scope);
          void apply(VoidCallback f) {
            setState(f);
            set(() {});
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(c).size.height * 0.75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Показать только',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                        if (_filters.isNotEmpty)
                          TextButton(
                            key: const Key('filterReset'),
                            onPressed: () => apply(_filters.clear),
                            child: const Text('СБРОСИТЬ'),
                          ),
                        TextButton(
                          key: const Key('filterDone'),
                          onPressed: () => Navigator.pop(c),
                          child: const Text('ГОТОВО'),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      children: [
                        SwitchListTile(
                          key: const Key('filterDeep'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Во всех вложенных папках'),
                          subtitle: const Text(
                            'Например, все с меткой «Вайфу», где бы они ни лежали',
                          ),
                          value: deep,
                          onChanged: (v) => apply(() => _deep = v),
                        ),
                        if (available.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              'Здесь нечего фильтровать: нет меток, типов, ролей.',
                              style: TextStyle(color: NColors.textDim),
                            ),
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
                                FilterChip(
                                  key: Key('facet_$v'),
                                  label: Text(
                                    '${_valueLabel(e.key, v)}  ${e.value[v]}',
                                  ),
                                  selected: _filters.contains(
                                    FieldFilter(e.key.key, e.key.label, v),
                                  ),
                                  onSelected: (on) => apply(() {
                                    final f = FieldFilter(
                                      e.key.key,
                                      e.key.label,
                                      v,
                                    );
                                    on ? _filters.add(f) : _filters.remove(f);
                                  }),
                                ),
                            ],
                          ),
                        ],
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            'Разные поля — все сразу (Вайфу и Наруто), '
                            'внутри одного — любое (Аниме или Манга).',
                            style: TextStyle(
                              color: NColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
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

  /// A kind's chip; one whose notes split (organisations, gender, type)
  /// opens the list of lines instead of a row of more chips.
  Widget _kindChip(
    String g,
    List<Node> notes,
    OrgIndex orgs,
    String? sub, {
    required bool selected,
  }) {
    final subs = kindSubs(g, notes, orgs);
    final current = sub == null
        ? null
        : subs.where((s) => s.id == sub).firstOrNull;
    final label = current == null
        ? '$g ${notes.length}'
        : '$g: ${current.label} ${current.count}';
    return ChoiceChip(
      key: Key('kind_$g'),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (subs.isNotEmpty) const Icon(Icons.arrow_drop_down, size: 18),
        ],
      ),
      selected: selected,
      visualDensity: VisualDensity.compact,
      onSelected: (_) async {
        if (subs.isEmpty) {
          setState(() => _kind = g);
          return;
        }
        final picked = await _pickKindSub(g, notes.length, subs, sub);
        if (picked == null || !mounted) return;
        setState(() => _kind = picked.isEmpty ? g : '$g|$picked');
      },
    );
  }

  /// '' = the whole kind, null = closed.
  Future<String?> _pickKindSub(
    String g,
    int total,
    List<KindSub> subs,
    String? current,
  ) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) {
      final sections = <String>[];
      for (final s in subs) {
        if (!sections.contains(s.section)) sections.add(s.section);
      }
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (ctx, scroll) => ListView(
          key: const Key('kindSubs'),
          controller: scroll,
          children: [
            ListTile(
              key: const Key('kindSub_all'),
              title: Text('Все: ${g.toLowerCase()}'),
              trailing: Text('$total'),
              selected: current == null,
              onTap: () => Navigator.pop(ctx, ''),
            ),
            for (final sec in sections) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(sec, style: Theme.of(ctx).textTheme.labelLarge),
              ),
              for (final s in subs.where((s) => s.section == sec))
                ListTile(
                  key: Key('kindSub_${s.label}'),
                  dense: true,
                  contentPadding: EdgeInsets.only(
                    left: 16.0 + 18 * s.depth,
                    right: 16,
                  ),
                  title: Text(s.label),
                  trailing: Text('${s.count}'),
                  selected: s.id == current,
                  onTap: () => Navigator.pop(ctx, s.id),
                ),
            ],
          ],
        ),
      );
    },
  );

  PreferredSizeWidget _selectionBar(List<Node> items) {
    final vault = context.vault;
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: () => setState(_selected.clear),
      ),
      title: Text(
        '${_selected.length} из ${items.length}',
        key: const Key('selectedCount'),
      ),
      // Everything shown on screen: with a filter — only what it found.
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(40),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4),
            child: TextButton.icon(
              key: const Key('selectAll'),
              icon: Icon(
                _selected.length == items.length
                    ? Icons.deselect
                    : Icons.select_all,
              ),
              label: Text(
                _selected.length == items.length
                    ? 'СНЯТЬ ВСЁ'
                    : _filters.isNotEmpty
                    ? 'ВЫБРАТЬ ВСЁ НАЙДЕННОЕ (${items.length})'
                    : 'ВЫБРАТЬ ВСЁ НА ЭКРАНЕ (${items.length})',
              ),
              onPressed: () => setState(() {
                final loved = lovedHolders(vault);
                final r = pickNext(
                  items,
                  (n) => _selected.contains(n.id),
                  (n) => loved.contains(n.id),
                );
                if (r.clear) _selected.clear();
                _selected.addAll(r.pick.map((n) => n.id));
                tellLeft(r.left.length, () {
                  if (!mounted || _selected.isEmpty) return;
                  setState(() => _selected.addAll(r.left.map((n) => n.id)));
                });
              }),
            ),
          ),
        ),
      ),
      actions: [
        PopupMenuButton<String>(
          key: const Key('selMore'),
          onSelected: (v) async {
            final ids = _selected.toList();
            switch (v) {
              case 'info':
                await showSelectionInfo(context, ids);
              case 'listen':
                // In the order of the screen, not of the choosing.
                final l = storiesToHear([
                  for (final n in items)
                    if (_selected.contains(n.id)) n,
                ]);
                if (l.isEmpty) {
                  showSnack(context, 'Среди выбранного нет рассказов');
                  return;
                }
                await listenInRow(context, l);
                if (mounted) setState(_selected.clear);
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
          itemBuilder: (_) => const [
            PopupMenuItem(
              key: Key('selInfo'),
              value: 'info',
              child: Text('Сведения'),
            ),
            PopupMenuItem(
              key: Key('selStar'),
              value: 'star',
              child: Text('В избранное / убрать'),
            ),
            PopupMenuItem(
              key: Key('selListen'),
              value: 'listen',
              child: Text('Слушать рассказы подряд'),
            ),
          ],
        ),
        IconButton(
          key: const Key('massEdit'),
          tooltip: 'Изменить',
          icon: const Icon(Icons.edit_note),
          onPressed: () =>
              massEdit(context, [for (final id in _selected) ?vault.get(id)]),
        ),
        IconButton(
          key: const Key('toGroup'),
          tooltip: 'В организацию / клан',
          icon: const Icon(Icons.groups),
          onPressed: () async {
            final nodes = [
              for (final id in _selected)
                if (vault.get(id) case final n? when !n.isFolder) n,
            ];
            if (nodes.isEmpty) return;
            final g = await showDialog<Node>(
              context: context,
              builder: (_) => NotePickerDialog(
                vault: vault,
                exclude: '',
                hint: 'В какую организацию или клан?',
                filter: (n) => n.template?.id == 'group',
                rank: (n) => suggestScore(vault, nodes.first, n),
                allowCreate: true,
                createTemplate: 'group',
                createIn: widget.folderId,
              ),
            );
            if (g == null || !mounted) return;
            final saved = vault.remember([g.id, for (final n in nodes) n.id]);
            await addToGroup(context, g, nodes, undo: saved);
            if (mounted) setState(_selected.clear);
          },
        ),
        IconButton(
          key: const Key('toUniverse'),
          tooltip: 'Во вселенную / к тайтлу',
          icon: const Icon(Icons.public),
          onPressed: () async {
            await toUniverse(context, _selected.toList());
            if (mounted) setState(_selected.clear);
          },
        ),
        IconButton(
          tooltip: 'Переместить',
          icon: const Icon(Icons.drive_file_move),
          onPressed: () async {
            await moveItems(context, _selected.toList());
            if (mounted) setState(_selected.clear);
          },
        ),
        IconButton(
          tooltip: 'Удалить',
          icon: const Icon(Icons.delete),
          onPressed: () async {
            await deleteItems(context, _selected.toList());
            if (mounted) setState(_selected.clear);
          },
        ),
      ],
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
    useSafeArea: true,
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
  Widget build(BuildContext context) => QuietBuilder(
    listenable: context.vault,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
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
