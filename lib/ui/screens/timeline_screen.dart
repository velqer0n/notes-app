import 'package:material_ui/material_ui.dart';

import '../../data/events.dart';
import '../../data/search_query.dart' show normSearch;
import '../../data/models.dart';
import '../../data/templates.dart' show eventKinds;
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/event_view.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/quiet_builder.dart';

Future<void> openTimeline(BuildContext context, Node? folder) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => TimelineScreen(folder: folder)),
);

/// "Хронология": the events of a universe (or of everything) in order,
/// with who took part and how battles ended; the best fighters on top.
class TimelineScreen extends StatefulWidget {
  final Node? folder;
  const TimelineScreen({super.key, this.folder});

  @override
  State<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends State<TimelineScreen> {
  String? _kind;
  final _query = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _search(bool on) => setState(() {
    _searching = on;
    _query.clear();
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final back = context.app.settings.views['timelineBack'] == true;
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (did, _) {
        if (!did) _search(false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: _searching
              ? TextField(
                  key: const Key('timelineQuery'),
                  controller: _query,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'Событие или участник',
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() {}),
                )
              : Text(
                  widget.folder == null
                      ? 'Хронология'
                      : 'Хронология · ${widget.folder!.displayTitle}',
                ),
          actions: [
            IconButton(
              key: const Key('timelineSearch'),
              tooltip: _searching ? 'Закрыть поиск' : 'Найти',
              icon: Icon(_searching ? Icons.close : Icons.search),
              onPressed: () => _search(!_searching),
            ),
            if (!_searching)
              IconButton(
                key: const Key('timelineBack'),
                tooltip: back ? 'Сначала ранние' : 'Сначала поздние',
                icon: const Icon(Icons.swap_vert),
                onPressed: () {
                  context.app.keepView('timelineBack', !back);
                  setState(() {});
                },
              ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          key: const Key('timelineAdd'),
          tooltip: 'Событие',
          onPressed: () => createAndOpen(
            context,
            NodeType.note,
            widget.folder?.id,
            template: 'event',
          ),
          child: const Icon(Icons.flash_on),
        ),
        body: QuietBuilder(
          listenable: vault,
          builder: (context, _) {
            final all = timeline(vault, widget.folder?.id);
            final kinds = {for (final e in all) e.event.eventKind};
            final words = normSearch(_query.text)
                .split(RegExp(r'\s+'))
                .where((w) => w.isNotEmpty)
                .toList();
            bool fits(Node n) {
              if (words.isEmpty) return true;
              final hay = normSearch(
                [
                  vault.searchTextOf(n),
                  for (final r in vault.relationsOf(n)) r.other.displayTitle,
                ].join(' '),
              );
              return words.every(hay.contains);
            }

            final found = [
              for (final e in all)
                if ((_kind == null || e.event.eventKind == _kind) &&
                    fits(e.event))
                  e,
            ];
            final list = back ? found.reversed.toList() : found;
            final top = topFighters(vault, widget.folder?.id).take(5).toList();
            if (all.isEmpty) {
              return Center(
                key: const Key('timelineEmpty'),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    'Событий пока нет.\nСоздай «Событие / бой» — битву, '
                    'экзамен, смерть или арку — и оно встанет на хронологию.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
              );
            }
            final head = <Widget>[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: const Key('tlKind_all'),
                        label: Text('Все (${all.length})'),
                        selected: _kind == null,
                        onSelected: (_) => setState(() => _kind = null),
                      ),
                    ),
                    for (final k in eventKinds)
                      if (kinds.contains(k))
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            key: Key('tlKind_$k'),
                            label: Text(k),
                            selected: _kind == k,
                            onSelected: (_) =>
                                setState(() => _kind = _kind == k ? null : k),
                          ),
                        ),
                  ],
                ),
              ),
              if (top.isNotEmpty && !_searching) _TopFighters(top: top),
              const SizedBox(height: 8),
              if (list.isEmpty) const Center(child: Text('Ничего не нашлось')),
            ];
            return ListView.builder(
              key: const Key('timelineList'),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 90),
              itemCount: head.length + list.length,
              itemBuilder: (_, at) {
                if (at < head.length) return head[at];
                final i = at - head.length;
                return _TimelineItem(
                  entry: list[i],
                  first: i == 0,
                  last: i == list.length - 1,
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _TopFighters extends StatelessWidget {
  final List<(Node, BattleRecord)> top;
  const _TopFighters({required this.top});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Container(
      key: const Key('topFighters'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Лучшие бойцы', style: TextStyle(color: NColors.textDim)),
          const SizedBox(height: 6),
          for (final (i, (n, r)) in top.indexed)
            InkWell(
              onTap: () => openNode(context, n),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: i == 0 ? const Color(0xFFFFD54F) : null,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    CoverIcon(node: n, vault: vault, size: 30),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        n.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _WinBar(record: r),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Wins / losses as a split bar with the numbers beside it.
class _WinBar extends StatelessWidget {
  final BattleRecord record;
  const _WinBar({required this.record});

  @override
  Widget build(BuildContext context) {
    final w = record.wins, l = record.losses, d = record.draws;
    final total = (w + l + d).clamp(1, 1 << 30);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 70,
          height: 8,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Row(
              children: [
                if (w > 0)
                  Expanded(
                    flex: w * 100 ~/ total + 1,
                    child: Container(color: winColor),
                  ),
                if (d > 0)
                  Expanded(
                    flex: d * 100 ~/ total + 1,
                    child: Container(color: drawColor),
                  ),
                if (l > 0)
                  Expanded(
                    flex: l * 100 ~/ total + 1,
                    child: Container(color: lossColor),
                  ),
                if (w + l + d == 0)
                  Expanded(child: Container(color: NColors.textDim)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '$w–$l${d > 0 ? '–$d' : ''}',
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
      ],
    );
  }
}

class _TimelineItem extends StatelessWidget {
  final EventEntry entry;
  final bool first;
  final bool last;
  const _TimelineItem({
    required this.entry,
    required this.first,
    required this.last,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final e = entry.event;
    final color = eventColor(e);
    final when = e.str('when').isNotEmpty
        ? e.str('when')
        : e.str('episodes').isEmpty
        ? ''
        : 'серии ${e.str('episodes')}';
    final o = e.isBattle ? e.outcome : null;
    final result = switch (o) {
      Outcome.side1 || Outcome.side2 => 'победа: ${winnersOf(vault, e)}',
      Outcome.draw => 'ничья',
      Outcome.unfinished => 'не закончен',
      null => '',
    };
    return IntrinsicHeight(
      key: Key('tl_${e.id}'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 64,
            child: Padding(
              padding: const EdgeInsets.only(top: 14, right: 6),
              child: Text(
                when,
                textAlign: TextAlign.right,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: context.accent),
              ),
            ),
          ),
          SizedBox(
            width: 36,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                Positioned(
                  top: first ? 18 : 0,
                  bottom: last ? null : 0,
                  height: last ? 18 : null,
                  child: Container(
                    width: 2,
                    color: NColors.textDim.withValues(alpha: 0.4),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: NColors.background,
                      shape: BoxShape.circle,
                      border: Border.all(color: color, width: 2),
                    ),
                    child: Icon(eventIcon(e), size: 16, color: color),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 0, 12),
              child: InkWell(
                onTap: () => openNode(context, e),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: NColors.panel,
                    borderRadius: BorderRadius.circular(6),
                    border: Border(left: BorderSide(color: color, width: 3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.displayTitle,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        [
                          e.eventKind,
                          if (result.isNotEmpty) result,
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          color: o == Outcome.side1 || o == Outcome.side2
                              ? winColor
                              : NColors.textDim,
                        ),
                      ),
                      if (entry.people.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final p in entry.people.take(8))
                              Tooltip(
                                message: p.displayTitle,
                                child: CoverIcon(
                                  node: p,
                                  vault: vault,
                                  size: 26,
                                ),
                              ),
                            if (entry.people.length > 8)
                              Text(
                                '+${entry.people.length - 8}',
                                style: TextStyle(color: NColors.textDim),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
