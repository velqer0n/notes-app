import 'makers_screen.dart' show MakerOfFolder;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../part_lock.dart';
import '../../data/models.dart';
import '../../data/kind_groups.dart';
import '../../data/orgs.dart' show OrgIndex;
import '../widgets/universe_hub.dart';
import '../../data/templates.dart';
import '../../data/note_filter.dart';
import '../app_scope.dart';
import '../filter/filter_bar.dart';
import '../filter/found_folders.dart';
import '../home_blocks.dart';
import '../navigation.dart';
import '../../services/read_aloud.dart' show storiesToHear, shareCast;
import '../story/cast_screen.dart';
import '../story/say_bar.dart' show listenInRow;
import '../theme.dart';
import '../widgets/folder_about.dart';
import '../widgets/drag_drop.dart';
import '../widgets/node_grid.dart';
import '../widgets/selection_bar.dart';
import '../widgets/continue_strip.dart';
import '../widgets/release_banner.dart';
import '../../data/author_of.dart' show collectionsOf;
import '../manga/in_collections.dart';
import 'app_drawer.dart';
import 'search_screen.dart';
import 'translator_screen.dart';
import '../widgets/toasts.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/gone_page.dart';
import '../../data/age_states.dart';
import '../../data/vault.dart';

/// The main screen: a grid of folders and notes. `folderId == null` is home.
class FolderScreen extends StatefulWidget {
  final String? folderId;
  const FolderScreen({super.key, this.folderId});

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  /// Left once the folder was gone: never pop a second screen.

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

  static const _ageKey = 'age_', _ageField = 'Возраст';

  /// The score, who made it, how long, when… Not kept for the next time.
  final _more = NoteFilter();
  bool get _filtering => _filters.isNotEmpty || !_more.isEmpty;

  /// The age is not a field of the note: it comes from what is in it.
  bool _fits(Vault v, Node n) {
    final ages = {
      for (final f in _filters)
        if (f.key == _ageKey) f.value,
    };
    return (ages.isEmpty || ages.contains(noteAgeState(v, n).name)) &&
        matchesAll(n, _filters.where((f) => f.key != _ageKey));
  }

  List<Node> _found(Vault v, List<Node> scope) {
    final l = [
      for (final n in scope)
        if ((_more.isEmpty || !n.isFolder) && _fits(v, n)) n,
    ];
    if (_more.isEmpty) return l;
    // A folder fits when something in it does.
    final inside = foldersWith(v, scope, (n) => _fits(v, n), _more);
    return [...inside, ...FilterPool(v, l).found(_more)];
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
          return const GonePage();
        }
        final all = vault.children(widget.folderId);
        final deep = _deep ?? widget.folderId == null;
        final scope = deep ? vault.notesUnder(widget.folderId) : all;
        final available = facets(scope);
        _filters.removeWhere(
          (f) =>
              f.key != _ageKey &&
              !available.entries.any(
                (e) => e.key.key == f.key && e.value.containsKey(f.value),
              ),
        );
        final unfiltered = !_filtering ? all : _found(vault, scope);
        // Kinds chips when a folder mixes several (a universe: titles,
        // characters, organisations, events…). A kind gathers its notes from
        // the subfolders too, without copies; folders stay this folder's own.
        // With a filter on, a kind is a part of what it found.
        final deepPool = _filtering
            ? unfiltered.where((n) => !n.isFolder).toList()
            : deep
            ? scope
            : vault.notesUnder(widget.folderId);
        final byKind = <String, List<Node>>{};
        for (final n in deepPool) {
          byKind.putIfAbsent(kindGroupOf(n), () => []).add(n);
        }
        final folders = (_filtering ? unfiltered : all)
            .where((n) => n.isFolder)
            .toList();
        if (folders.isNotEmpty) byKind['Папки'] = folders;
        // The kind chosen stays chosen when nothing of it fits.
        if (_filtering) {
          final k = (_kind ?? '').split('|').first;
          if (k.isNotEmpty) byKind.putIfAbsent(k, () => []);
        }
        final shown = byKind.values.fold(0, (a, l) => a + l.length);
        final showKinds = byKind.length > 1 && (shown >= 8 || _filtering);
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
        final blocks = !isRoot || _selecting || _filtering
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
              // Not while notes are being picked.
              drawerEnableOpenDragGesture: !_selecting,
              drawerEdgeDragWidth: drawerSwipeWidth(context),
              appBar: _selecting
                  ? SelectionBar(
                      items: items,
                      selected: _selected,
                      folderId: widget.folderId,
                      filtered: _filtering,
                      onChanged: () {
                        if (mounted) setState(() {});
                      },
                    )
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
                  if (folder != null && !_selecting && !_filtering)
                    FolderAbout(folder),
                  if (folder != null && !_selecting && !_filtering)
                    MakerOfFolder(folder),
                  if (folder != null &&
                      folder.isUniverse &&
                      !_selecting &&
                      !_filtering)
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
                                label: Locked(const {
                                  Needs.voice,
                                }, child: Text('Слушать подряд · ${l.length}')),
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
                  if (_filtering)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: InputChip(
                          key: const Key('activeFilter'),
                          avatar: const Icon(Icons.filter_alt, size: 18),
                          label: Text(
                            '${[..._filters.map((f) => f.key == _ageKey ? AgeState.values.byName(f.value).label : vault.get(f.value)?.displayTitle ?? f.value), ..._more.said.map((x) => x.said)].join(', ')}'
                            '${deep ? ' · во всех папках' : ''} (${items.length})',
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () => _pickFilter(),
                          onDeleted: () => setState(() {
                            _filters.clear();
                            _more.clear();
                          }),
                        ),
                      ),
                    ),
                  if (_filtering && deep && kind == null)
                    if (foldersOf(vault, items, but: widget.folderId)
                        case final l when l.isNotEmpty)
                      FoundFolders(l),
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
                        if (folder != null && !_selecting && !_filtering)
                          if (collectionsOf(vault, folder) case final l
                              when l.isNotEmpty)
                            InCollections(l),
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
                      empty: _filtering ? 'С таким фильтром здесь ничего нет.' : 'Пусто. Нажмите ＋, чтобы создать папку или заметку.',
                    ),
                  ),
                ],
              ),
              floatingActionButton: _selecting ? null : _plus(),
            ),
          ),
        );
      },
    );
  }

  Widget _plus() {
    final o = plusOf(context.vault, widget.folderId);
    return GestureDetector(
      onLongPress: o == null
          ? null
          : () => showCreateSheet(context, widget.folderId),
      child: FloatingActionButton(
        key: const Key('fab'),
        onPressed: () => createIn(context, widget.folderId),
        child: o == null
            ? const Icon(Icons.add, size: 32)
            : Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(o.icon, size: 28, semanticLabel: o.label),
                  const Positioned(
                    right: -10,
                    top: -8,
                    child: Icon(Icons.add, size: 18),
                  ),
                ],
              ),
      ),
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
    if (l.length > 1 || _filtering) return l;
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
        if (isRoot && context.vault.settings.views['homeTranslate'] != false)
          GestureDetector(
            onLongPress: () {
              final app = context.app;
              app.keepView('homeTranslate', false);
              Toasts.instance.show(
                'Значок переводчика убран. Вернуть — в настройках',
                action: ToastAction(
                  'ВЕРНУТЬ',
                  () => app.keepView('homeTranslate', true),
                ),
              );
            },
            child: IconButton(
              key: const Key('homeTranslate'),
              icon: const Icon(Icons.translate, color: Color(0xFF9FA8DA)),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const TranslatorScreen()),
              ),
            ),
          ),
        if (available.isNotEmpty ||
            context.vault.childCount(widget.folderId ?? '') > 0 ||
            isRoot)
          IconButton(
            key: const Key('filter'),
            tooltip: 'Фильтр',
            icon: Icon(
              Icons.filter_alt,
              color: !_filtering ? null : NColors.yellow,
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
        // All that a held folder can do, without leaving it.
        if (!isRoot)
          IconButton(
            key: const Key('folderMenu'),
            tooltip: 'Меню папки',
            icon: const Icon(Icons.more_vert),
            onPressed: () => showItemActions(
              context,
              context.vault.get(widget.folderId)!,
              inside: true,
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
          // The numbers are of what the buttons above have left.
          final left = _more.isEmpty
              ? scope
              : FilterPool(vault, [
                  for (final n in scope)
                    if (!n.isFolder) n,
                ]).found(_more);
          final available = facets(left);
          for (final e in facets(_more.isEmpty ? const [] : scope).entries) {
            for (final x in e.value.keys) {
              if (_filters.contains(FieldFilter(e.key.key, e.key.label, x))) {
                final at = available.keys
                    .where((k) => k.key == e.key.key)
                    .firstOrNull;
                (available[at ?? e.key] ??= {}).putIfAbsent(x, () => 0);
              }
            }
          }
          final ages = <AgeState, int>{};
          for (final n in left) {
            ages.update(
              noteAgeState(vault, n),
              (c) => c + 1,
              ifAbsent: () => 1,
            );
          }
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
                        if (_filtering)
                          TextButton(
                            key: const Key('filterReset'),
                            onPressed: () => apply(() {
                              _filters.clear();
                              _more.clear();
                            }),
                            child: const Text('СБРОСИТЬ'),
                          ),
                        TextButton(
                          key: const Key('filterDone'),
                          onPressed: () => Navigator.pop(c),
                          child: Text(
                            _filtering
                                ? 'ПОКАЗАТЬ ${_found(vault, scope).length}'
                                : 'ГОТОВО',
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilterBar(
                    filter: _more,
                    pool: FilterPool(vault, [
                      for (final n in scope)
                        if (!n.isFolder && _fits(vault, n)) n,
                    ]),
                    order: false,
                    clear: false,
                    onChanged: () => apply(() {}),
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
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 4),
                          child: Text(
                            _ageField,
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            for (final x in ageStates)
                              if (FieldFilter(_ageKey, _ageField, x.name)
                                  case final f
                                  when ages.containsKey(x) ||
                                      _filters.contains(f))
                                FilterChip(
                                  key: Key('folderAge_${x.name}'),
                                  label: Text('${x.label}  ${ages[x] ?? 0}'),
                                  selected: _filters.contains(f),
                                  onSelected: (on) => apply(
                                    () => on
                                        ? _filters.add(f)
                                        : _filters.remove(f),
                                  ),
                                ),
                          ],
                        ),
                        if (available.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              'Других меток, типов и ролей здесь нет.',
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
    builder: (_) =>
        _KindSubs(kind: g, total: total, subs: subs, current: current),
  );
}

/// The lines of a kind: headings and organisations with others inside fold.
class _KindSubs extends StatefulWidget {
  final String kind;
  final int total;
  final List<KindSub> subs;
  final String? current;
  const _KindSubs({
    required this.kind,
    required this.total,
    required this.subs,
    required this.current,
  });

  @override
  State<_KindSubs> createState() => _KindSubsState();
}

class _KindSubsState extends State<_KindSubs> {
  /// Unfolded organisations and folded headings, kept for the next time.
  static const _openKey = 'kindOpen', _shutKey = 'kindShut';
  Set<String>? _was;
  late Set<String> _shut;
  Set<String> get _open => _was!;
  late final _tree = subTree(widget.subs);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_was != null) return;
    final views = context.app.settings.views;
    Set<String> kept(String k) => {
      for (final x in (views[k] as List?) ?? const []) '$x',
    };
    _was = kept(_openKey);
    _shut = kept(_shutKey);
    // The chosen line is seen at once.
    for (
      var up = _tree.parent[widget.current];
      up != null;
      up = _tree.parent[up]
    ) {
      _open.add(up);
    }
  }

  void _flip(Set<String> set, String id, String key) {
    setState(() => set.remove(id) || set.add(id));
    context.app.keepView(key, [...set]);
  }

  bool _seen(KindSub s) {
    for (var up = _tree.parent[s.id]; up != null; up = _tree.parent[up]) {
      if (!_open.contains(up)) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final sections = {for (final s in widget.subs) s.section};
    final folds = _tree.parents;
    final all = folds.every(_open.contains);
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
            title: Text('Все: ${widget.kind.toLowerCase()}'),
            trailing: Text('${widget.total}'),
            selected: widget.current == null,
            onTap: () => Navigator.pop(ctx, ''),
          ),
          for (final sec in sections) ...[
            InkWell(
              key: Key('kindSection_$sec'),
              onTap: () => _flip(_shut, '${widget.kind}|$sec', _shutKey),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        sec,
                        style: Theme.of(ctx).textTheme.labelLarge,
                      ),
                    ),
                    if (sec == 'Организации' &&
                        folds.length > 1 &&
                        !_shut.contains('${widget.kind}|$sec'))
                      TextButton(
                        key: const Key('kindFoldAll'),
                        onPressed: () {
                          setState(
                            () => all
                                ? _open.removeAll(folds)
                                : _open.addAll(folds),
                          );
                          context.app.keepView(_openKey, [..._open]);
                        },
                        child: Text(all ? 'Свернуть все' : 'Развернуть все'),
                      ),
                    SizedBox(
                      width: 48,
                      height: 40,
                      child: Icon(
                        _shut.contains('${widget.kind}|$sec')
                            ? Icons.expand_more
                            : Icons.expand_less,
                        color: NColors.textDim,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (!_shut.contains('${widget.kind}|$sec'))
              for (final s in widget.subs)
                if (s.section == sec && _seen(s))
                  ListTile(
                    key: Key('kindSub_${s.label}'),
                    dense: true,
                    contentPadding: EdgeInsets.only(
                      left: 16.0 + 18 * s.depth,
                      right: 4,
                    ),
                    title: Text(s.label),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${s.count}'),
                        if (folds.contains(s.id))
                          IconButton(
                            key: Key('kindFold_${s.label}'),
                            tooltip: _open.contains(s.id)
                                ? 'Свернуть'
                                : 'Развернуть',
                            icon: Icon(
                              _open.contains(s.id)
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                            ),
                            onPressed: () => _flip(_open, s.id, _openKey),
                          )
                        else
                          const SizedBox(width: 48),
                      ],
                    ),
                    selected: s.id == widget.current,
                    onTap: () => Navigator.pop(ctx, s.id),
                  ),
          ],
        ],
      ),
    );
  }
}

Future<void> showSortSheet(BuildContext context, String? folderId) {
  final vault = context.vault;
  return pickSort(
    context,
    spec: vault.sortFor(folderId),
    asList: vault.listViewFor(folderId),
    onSpec: (s) => vault.setSort(folderId, s),
    onList: (v) => vault.setListView(folderId, v),
  );
}

/// The order and the look of a folder or a list.
Future<void> pickSort(
  BuildContext context, {
  required SortSpec spec,
  required bool asList,
  required Future<void> Function(SortSpec) onSpec,
  required Future<void> Function(bool) onList,
  String title = 'Сортировка в этой папке',
}) async {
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
          await onSpec(s);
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
                  value: asList,
                  onChanged: (v) async {
                    set(() => asList = v);
                    await onList(v);
                  },
                ),
                ListTile(
                  title: Text(title),
                  subtitle: const Text(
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
