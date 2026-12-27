import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/family.dart';
import '../../data/kind_groups.dart' show isTurncoat;
import '../../data/relations.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/world_map.dart';
import 'world_map.dart' show openMap;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../screens/tree_screen.dart' show openTree;
import '../screens/timeline_screen.dart' show openTimeline;
import '../theme.dart';
import 'relations_view.dart' show openGraph;
import 'item_tile.dart' show CoverIcon;

/// A folder marked as a universe (Наруто, Mushoku Tensei…).
extension UniverseNode on Node {
  bool get isUniverse => isFolder && data['universe'] == true;
}

/// The order titles of one universe are usually read / watched in.
const _kindOrder = [
  'Ранобэ',
  'Книга',
  'Фанфик',
  'Манга',
  'Манхва',
  'Аниме',
  'Сериал',
  'Дорама',
  'Мультфильм',
  'Фильм',
  'Игра',
  'Другое',
];

IconData _kindIcon(String k) => switch (k) {
  'Ранобэ' || 'Книга' || 'Фанфик' => Icons.menu_book,
  'Манга' || 'Манхва' => Icons.auto_stories,
  'Аниме' || 'Сериал' || 'Дорама' || 'Мультфильм' => Icons.live_tv,
  'Фильм' => Icons.movie,
  'Игра' => Icons.sports_esports,
  _ => Icons.bookmark,
};

/// Titles of a universe, grouped by kind in reading order.
List<(String, List<Node>)> universeTitles(Vault v, Node folder) {
  final by = <String, List<Node>>{};
  for (final n in v.notesUnder(folder.id)) {
    if (n.template?.id != 'title') continue;
    by
        .putIfAbsent(n.str('kind').isEmpty ? 'Другое' : n.str('kind'), () => [])
        .add(n);
  }
  for (final l in by.values) {
    l.sort((a, b) {
      final ya = int.tryParse(a.str('year')) ?? 9999;
      final yb = int.tryParse(b.str('year')) ?? 9999;
      return ya != yb
          ? ya.compareTo(yb)
          : naturalCompare(a.displayTitle, b.displayTitle);
    });
  }
  return [
    for (final k in _kindOrder)
      if (by.containsKey(k)) (k, by[k]!),
  ];
}

/// The top of a universe folder: its titles in order, how many characters
/// and organisations, and the trees.
class UniverseHub extends StatefulWidget {
  final Node folder;
  const UniverseHub({super.key, required this.folder});

  @override
  State<UniverseHub> createState() => _UniverseHubState();
}

class _UniverseHubState extends State<UniverseHub> {
  bool _open = true;

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final all = vault.notesUnder(widget.folder.id);
    final chars = [
      for (final n in all)
        if (n.template?.id == 'character') n,
    ];
    final groups = [
      for (final n in all)
        if (n.template?.id == 'group') n,
    ];
    final bestiary = [
      for (final n in all)
        if (n.template?.id == 'creature' || n.template?.id == 'item') n,
    ];
    final maps = [
      for (final n in all)
        if (n.template?.id == 'map' && n.mapImage != null) n,
    ];
    final titles = universeTitles(vault, widget.folder);
    final titleCount = titles.fold(0, (a, e) => a + e.$2.length);
    final kin = KinGraph.of(vault);
    final inTree = chars.where((c) => kin.has(c.id)).toList();
    final mentors = KinGraph.of(vault, kind: TreeKind.mentor);
    final inMentors = chars.where((c) => mentors.has(c.id)).toList();
    final counters = counterPicks(vault, all);
    final orgs = vault.orgIndex();
    final turncoats = chars.where((c) => isTurncoat(c, orgs)).toList();
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    return Container(
      key: const Key('universeHub'),
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          colors: [
            Color.lerp(NColors.panel, context.accent, 0.12)!,
            NColors.panel,
          ],
        ),
        border: Border.all(color: context.accent.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('universeToggle'),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
              child: Row(
                children: [
                  Icon(Icons.public, color: context.accent, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Вселенная · тайтлов $titleCount · персонажей '
                      '${chars.length} · организаций ${groups.length}',
                      style: dim,
                      maxLines: 2,
                    ),
                  ),
                  Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    color: NColors.textDim,
                  ),
                ],
              ),
            ),
          ),
          if (_open) ...[
            if (titles.isNotEmpty)
              SizedBox(
                height: 56,
                child: ListView(
                  key: const Key('universeTitles'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (final (kind, list) in titles)
                      for (final t in list)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _TitleChip(kind: kind, title: t),
                        ),
                  ],
                ),
              ),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                children: [
                  if (inTree.isNotEmpty)
                    _HubButton(
                      key: const Key('universeTree'),
                      icon: Icons.account_tree,
                      label: 'Древа',
                      onTap: () => openTree(context, inTree.first),
                    ),
                  if (inMentors.isNotEmpty)
                    _HubButton(
                      key: const Key('universeMentors'),
                      icon: Icons.school,
                      label: 'Учителя',
                      onTap: () => openTree(
                        context,
                        inMentors.first,
                        kind: TreeKind.mentor,
                      ),
                    ),
                  if (groups.isNotEmpty)
                    _HubButton(
                      key: const Key('universeOrgs'),
                      icon: Icons.groups,
                      label: 'Организации',
                      onTap: () => showOrgTree(context, groups),
                    ),
                  if (bestiary.isNotEmpty)
                    _HubButton(
                      key: const Key('universeBestiary'),
                      icon: Icons.pets,
                      label: 'Бестиарий',
                      onTap: () => showBestiary(context, bestiary),
                    ),
                  if (counters.isNotEmpty)
                    _HubButton(
                      key: const Key('universeCounters'),
                      icon: Icons.shield_outlined,
                      label: 'Контрпики',
                      onTap: () => showCounterPicks(context, counters),
                    ),
                  if (turncoats.isNotEmpty)
                    _HubButton(
                      key: const Key('universeTurncoats'),
                      icon: Icons.swap_horiz,
                      label: 'Сменили сторону',
                      onTap: () => showTurncoats(context, turncoats),
                    ),
                  for (final m in maps)
                    _HubButton(
                      key: Key('universeMap_${m.id}'),
                      icon: Icons.map,
                      label: maps.length == 1 ? 'Карта' : m.displayTitle,
                      onTap: () => openMap(context, m),
                    ),
                  _HubButton(
                    key: const Key('universeTimeline'),
                    icon: Icons.timeline,
                    label: 'Хронология',
                    onTap: () => openTimeline(context, widget.folder),
                  ),
                  _HubButton(
                    key: const Key('universeGraph'),
                    icon: Icons.hub,
                    label: 'Граф',
                    onTap: () => openGraph(
                      context,
                      chars.isNotEmpty ? chars.first : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HubButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _HubButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ActionChip(
      visualDensity: VisualDensity.compact,
      avatar: Icon(icon, size: 16, color: context.accent),
      label: Text(label, style: const TextStyle(fontSize: 13)),
      onPressed: onTap,
    ),
  );
}

class _TitleChip extends StatelessWidget {
  final String kind;
  final Node title;
  const _TitleChip({required this.kind, required this.title});

  @override
  Widget build(BuildContext context) {
    final status = title.str('status');
    final done =
        status == 'Завершено' ||
        status == 'Прочитано' ||
        status == 'Просмотрено';
    return Material(
      color: NColors.panelLight,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key('universeTitle_${title.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => openNode(context, title),
        child: Container(
          width: 150,
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Row(
            children: [
              Icon(
                _kindIcon(kind),
                size: 22,
                color: done ? const Color(0xFF81C784) : context.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      title.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                    Text(
                      [
                        kind,
                        if (title.str('year').isNotEmpty) title.str('year'),
                        if (status.isNotEmpty) status,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: NColors.textDim),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unfolded in [showOrgTree], while the app runs.
final _orgsOpen = <String>{};

/// Organisations nested by "входит в": Коноха ⊃ АНБУ, Корень…
Future<void> showOrgTree(BuildContext context, List<Node> groups) {
  final vault = context.vault;
  final parentOf = <String, String>{};
  final ids = {for (final g in groups) g.id};
  for (final g in groups) {
    for (final r in vault.relationsOf(g)) {
      if (r.kind.id == 'partOf' && ids.contains(r.other.id)) {
        parentOf[g.id] = r.other.id;
      }
    }
  }
  final kids = <String?, List<Node>>{};
  for (final g in groups) {
    var p = parentOf[g.id];
    // A loop (A in B, B in A) shows both at the top.
    final seen = {g.id};
    var q = p;
    while (q != null && seen.add(q)) {
      q = parentOf[q];
    }
    if (q != null) p = null;
    kids.putIfAbsent(p, () => []).add(g);
  }
  for (final l in kids.values) {
    l.sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
  }
  Iterable<Widget> rows(
    BuildContext c,
    StateSetter set,
    String? parent,
    int depth,
  ) sync* {
    for (final g in kids[parent] ?? const <Node>[]) {
      final members = vault.membersOf(g).length;
      var inside = 0;
      void deep(String id) {
        for (final k in kids[id] ?? const <Node>[]) {
          inside += vault.membersOf(k).length;
          deep(k.id);
        }
      }

      deep(g.id);
      yield ListTile(
        key: Key('orgTree_${g.id}'),
        contentPadding: EdgeInsets.only(left: 16.0 + depth * 22, right: 12),
        leading: Icon(
          depth == 0 ? Icons.groups : Icons.subdirectory_arrow_right,
          color: depth == 0 ? context.accent : NColors.textDim,
        ),
        title: Text(g.displayTitle),
        subtitle: Text(
          [
            if (g.str('kind').isNotEmpty) g.str('kind'),
            'участников: $members',
            if (inside > 0) 'в подразделениях: $inside',
          ].join(' · '),
        ),
        trailing: kids[g.id] == null
            ? null
            : IconButton(
                key: Key('orgFold_${g.id}'),
                tooltip: _orgsOpen.contains(g.id) ? 'Свернуть' : 'Развернуть',
                icon: Icon(
                  _orgsOpen.contains(g.id)
                      ? Icons.expand_less
                      : Icons.expand_more,
                ),
                onPressed: () =>
                    set(() => _orgsOpen.remove(g.id) || _orgsOpen.add(g.id)),
              ),
        onTap: () {
          Navigator.pop(c);
          openNode(context, g);
        },
      );
      if (_orgsOpen.contains(g.id)) yield* rows(c, set, g.id, depth + 1);
    }
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.75,
        ),
        child: StatefulBuilder(
          builder: (c, set) => ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('Организации'),
                subtitle: Text('Вложенные — через «Входит в…» у организации'),
              ),
              ...rows(c, set, null, 0),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Creatures and items of a universe, grouped by kind.
Future<void> showBestiary(BuildContext context, List<Node> notes) {
  final vault = context.vault;
  final groups = <String, List<Node>>{};
  for (final n in notes) {
    final head = n.template?.id == 'item' ? 'Предметы' : 'Существа';
    final kind = n.str('kind');
    groups.putIfAbsent(kind.isEmpty ? head : '$head · $kind', () => []).add(n);
  }
  final keys = groups.keys.toList()..sort();
  final shut = <String>{};
  for (final l in groups.values) {
    l.sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.75,
        ),
        child: StatefulBuilder(
          builder: (c, set) => ListView(
            key: const Key('bestiary'),
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Бестиарий и предметы')),
              for (final k in keys) ...[
                InkWell(
                  key: Key('bestFold_$k'),
                  onTap: () => set(() => shut.remove(k) || shut.add(k)),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$k (${groups[k]!.length})',
                            style: TextStyle(color: c.accent, fontSize: 13),
                          ),
                        ),
                        Icon(
                          shut.contains(k)
                              ? Icons.expand_more
                              : Icons.expand_less,
                          color: NColors.textDim,
                        ),
                      ],
                    ),
                  ),
                ),
                if (!shut.contains(k))
                  for (final n in groups[k]!)
                    ListTile(
                      key: Key('best_${n.id}'),
                      leading: CoverIcon(node: n, vault: vault, size: 40),
                      title: Text(n.displayTitle),
                      subtitle: Text(
                        [
                          n.str('danger'),
                          n.str('rarity'),
                          for (final r in vault.relationsOf(n))
                            if (r.kind.id == 'ownedBy') r.other.displayTitle,
                        ].where((x) => x.isNotEmpty).join(' · '),
                      ),
                      onTap: () {
                        Navigator.pop(c);
                        openNode(context, n);
                      },
                    ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// «A — контрпик для B, потому что…», each pair once.
typedef CounterPick = ({Node counter, Node victim, String why});

List<CounterPick> counterPicks(Vault v, List<Node> notes) {
  final ids = {for (final n in notes) n.id};
  final out = <CounterPick>[];
  for (final n in notes) {
    for (final r in n.relations) {
      final other = v.get(r.targetId);
      if (other == null || !ids.contains(other.id) || v.isHidden(other)) {
        continue;
      }
      // `counteredBy`: the target counters the owner; `counters`: the other
      // way round.
      if (r.type == 'counteredBy') {
        out.add((counter: other, victim: n, why: r.note));
      } else if (r.type == 'counters') {
        out.add((counter: n, victim: other, why: r.note));
      }
    }
  }
  out.sort(
    (a, b) => naturalCompare(a.victim.displayTitle, b.victim.displayTitle),
  );
  return out;
}

Future<void> showCounterPicks(BuildContext context, List<CounterPick> list) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.8,
          ),
          child: ListView(
            key: const Key('counterPicks'),
            shrinkWrap: true,
            children: [
              ListTile(title: Text('Контрпики · ${list.length}')),
              for (final p in list)
                ListTile(
                  key: Key('counter_${p.counter.id}_${p.victim.id}'),
                  leading: CoverIcon(
                    node: p.counter,
                    vault: context.vault,
                    size: 40,
                  ),
                  title: Text(
                    '${p.counter.displayTitle} — контрпик для '
                    '${p.victim.displayTitle}',
                  ),
                  subtitle: p.why.isEmpty ? null : Text(p.why),
                  onTap: () {
                    Navigator.pop(c);
                    openNode(context, p.victim);
                  },
                ),
            ],
          ),
        ),
      ),
    );

Future<void> showTurncoats(BuildContext context, List<Node> people) {
  final orgs = context.vault.orgIndex();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(c).height * 0.8,
        ),
        child: ListView(
          key: const Key('turncoats'),
          shrinkWrap: true,
          children: [
            ListTile(title: Text('Сменили сторону · ${people.length}')),
            for (final n in people)
              ListTile(
                key: Key('turncoat_${n.id}'),
                leading: CoverIcon(node: n, vault: context.vault, size: 40),
                title: Text(n.displayTitle),
                subtitle: Text(
                  [
                    for (final m in orgs.groupsOf(n))
                      '${m.group.displayTitle}'
                          '${m.label.isEmpty ? '' : ': ${m.label}'}',
                  ].join('\n'),
                ),
                onTap: () {
                  Navigator.pop(c);
                  openNode(context, n);
                },
              ),
          ],
        ),
      ),
    ),
  );
}
