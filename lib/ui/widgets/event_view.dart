import 'package:material_ui/material_ui.dart';

import 'keep_typed.dart';
import '../../data/events.dart';
import '../../data/models.dart';
import '../../data/relations.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import 'item_tile.dart' show CoverIcon;
import 'note_multi_picker.dart';
import 'entity_header.dart' show episodeText;
import 'relations_view.dart' show addRelationFlow;
import 'fight_view.dart';

const winColor = Color(0xFF81C784);
const lossColor = Color(0xFFE57373);
const drawColor = Color(0xFF90CAF9);

IconData eventIcon(Node e) => switch (e.eventKind) {
  'Битва' => Icons.sports_kabaddi,
  'Смерть' => Icons.sentiment_very_dissatisfied,
  'Экзамен / турнир' => Icons.emoji_events,
  'Война' => Icons.local_fire_department,
  'Миссия' => Icons.flag,
  'Арка' => Icons.auto_stories,
  'Важный момент' => Icons.star,
  _ => Icons.event,
};

Color eventColor(Node e) => switch (e.eventKind) {
  'Битва' => const Color(0xFFFF8A65),
  'Смерть' => const Color(0xFF9E9E9E),
  'Экзамен / турнир' => const Color(0xFFFFD54F),
  'Война' => const Color(0xFFE57373),
  'Миссия' => const Color(0xFF4DB6AC),
  'Арка' => const Color(0xFF9575CD),
  'Важный момент' => const Color(0xFFF06292),
  _ => const Color(0xFF90A4AE),
};

/// The event's people by side, how a battle ended, the arc's events.
class EventHub extends StatelessWidget {
  final Node event;
  final bool viewMode;
  const EventHub({super.key, required this.event, required this.viewMode});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final (s1, s2, none) = participantsOf(vault, event);
    final (n1, n2) = sideNames(event);
    final battle = event.isBattle;
    final twoSides =
        battle ||
        event.eventKind == 'Смерть' ||
        event.eventKind == 'Миссия' ||
        s2.isNotEmpty;
    final arcEvents = event.eventKind == 'Арка'
        ? ([
            for (final n in vault.all)
              if (n.isEvent &&
                  n.data['arcId'] == event.id &&
                  !vault.isHidden(n) &&
                  !vault.isAgeOut(n))
                n,
          ]..sort(compareEvents))
        : const <Node>[];
    final outcome = event.outcome;
    final winners = winnersOf(vault, event);
    final accent = context.accent;
    return Container(
      key: const Key('eventHub'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (battle && outcome != null)
            Container(
              key: const Key('eventResult'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color:
                    (outcome == Outcome.draw
                            ? drawColor
                            : outcome == Outcome.unfinished
                            ? NColors.textDim
                            : winColor)
                        .withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    outcome == Outcome.draw
                        ? Icons.handshake_outlined
                        : outcome == Outcome.unfinished
                        ? Icons.pause_circle_outline
                        : Icons.emoji_events,
                    color: outcome == Outcome.draw
                        ? drawColor
                        : outcome == Outcome.unfinished
                        ? NColors.textDim
                        : winColor,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      switch (outcome) {
                        Outcome.draw => 'Ничья',
                        Outcome.unfinished => 'Бой прерван',
                        _ => 'Победа: $winners',
                      },
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (twoSides)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _Side(
                    event: event,
                    side: 1,
                    title: n1,
                    people: [...s1, ...none],
                    viewMode: viewMode,
                    win: outcome == Outcome.side1,
                    lose: outcome == Outcome.side2,
                  ),
                ),
                Container(
                  width: 40,
                  padding: const EdgeInsets.only(top: 44),
                  alignment: Alignment.topCenter,
                  child: Text(
                    battle ? 'VS' : '—',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      color: accent,
                    ),
                  ),
                ),
                Expanded(
                  child: _Side(
                    event: event,
                    side: 2,
                    title: n2,
                    people: s2,
                    viewMode: viewMode,
                    win: outcome == Outcome.side2,
                    lose: outcome == Outcome.side1,
                  ),
                ),
              ],
            )
          else
            _Side(
              event: event,
              side: 0,
              title: 'Участники',
              people: [...none, ...s1, ...s2],
              viewMode: viewMode,
            ),
          _WhoDidWhat(people: [...s1, ...none, ...s2]),
          if (battle && !viewMode) ...[
            const Divider(height: 16),
            Text(
              'Итог',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final o in Outcome.values)
                  ChoiceChip(
                    key: Key('outcome_${o.name}'),
                    label: Text(switch (o) {
                      Outcome.side1 => 'Победа: $n1',
                      Outcome.side2 => 'Победа: $n2',
                      _ => outcomeLabels[o]!,
                    }),
                    selected: outcome == o,
                    onSelected: (_) async {
                      event.outcome = outcome == o ? null : o;
                      await vault.save(event);
                    },
                  ),
              ],
            ),
          ],
          if (battle) FightExtras(event: event, viewMode: viewMode),
          if (arcEvents.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('События арки', style: TextStyle(color: NColors.textDim)),
            for (final e in arcEvents) EventRow(event: e),
          ],
        ],
      ),
    );
  }
}

class _Side extends StatelessWidget {
  final Node event;
  final int side;
  final String title;
  final List<RelView> people;
  final bool viewMode;
  final bool win;
  final bool lose;
  const _Side({
    required this.event,
    required this.side,
    required this.title,
    required this.people,
    required this.viewMode,
    this.win = false,
    this.lose = false,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final color = win
        ? winColor
        : lose
        ? lossColor
        : NColors.textDim;
    final big = side != 0;
    // Those who carried the fight first; who only helped goes below, smaller.
    final main = [
      for (final p in people)
        if (!p.helped) p,
    ];
    final helpers = [
      for (final p in people)
        if (p.helped) p,
    ];
    Widget person(RelView p) {
      final big = side != 0 && !p.helped;
      final dead = isDeadRole(p.role);
      return SizedBox(
        width: big ? 76 : 70,
        child: InkWell(
          key: Key('part_${p.other.id}'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => openNode(context, p.other),
          onLongPress: viewMode ? null : () => _menu(context, p),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: win ? winColor : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: ClipOval(
                    child: SizedBox(
                      width: big ? 56 : 48,
                      height: big ? 56 : 48,
                      child: FittedBox(
                        fit: BoxFit.cover,
                        child: CoverIcon(node: p.other, vault: vault),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  p.other.displayTitle,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    decoration: dead ? TextDecoration.lineThrough : null,
                  ),
                ),
                // The note is read whole in «Кто что делал» below.
                if (p.role.isNotEmpty)
                  Text(
                    p.role,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: dead ? lossColor : NColors.textDim,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Opacity(
      opacity: lose ? 0.6 : 1,
      child: Column(
        crossAxisAlignment: big
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: big
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              if (win)
                const Icon(Icons.emoji_events, size: 16, color: winColor),
              Flexible(
                child: Text(
                  '$title${main.isEmpty ? '' : ' (${main.length})'}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: big ? WrapAlignment.center : WrapAlignment.start,
            spacing: 4,
            runSpacing: 4,
            children: [for (final p in main) person(p)],
          ),
          if (helpers.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Помогали (${helpers.length})',
              key: Key('helpers_$side'),
              textAlign: big ? TextAlign.center : TextAlign.start,
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            Wrap(
              alignment: big ? WrapAlignment.center : WrapAlignment.start,
              spacing: 4,
              runSpacing: 4,
              children: [for (final p in helpers) person(p)],
            ),
          ],
          if (!viewMode)
            TextButton.icon(
              key: Key('addPart_$side'),
              icon: const Icon(Icons.person_add, size: 18),
              label: const Text('Добавить'),
              onPressed: () => _add(context),
            ),
        ],
      ),
    );
  }

  Future<void> _add(BuildContext context) async {
    final vault = context.vault;
    final already = {
      for (final r in vault.relationsOf(event))
        if (r.kind.id == 'participant') r.other.id,
    };
    final picked = await pickNotes(
      context,
      vault,
      exclude: event.id,
      already: already,
      kind: PickKind.characters,
      near: event,
    );
    if (picked == null || picked.isEmpty) return;
    for (final n in picked) {
      final r = await vault.addRelation(event, 'participant', n);
      if (r != null && side != 0) {
        await vault.updateRelation(event.id, r.id, (x) => x.side = side);
      }
    }
  }

  Future<void> _menu(BuildContext context, RelView p) async {
    final vault = context.vault;
    final roles = participantRoles(event);
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(title: Text(p.other.displayTitle)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final x in roles)
                      ChoiceChip(
                        key: Key('partRole_$x'),
                        label: Text(x),
                        selected: p.role == x,
                        onSelected: (_) =>
                            Navigator.pop(c, p.role == x ? 'role:' : 'role:$x'),
                      ),
                  ],
                ),
              ),
              if (event.isBattle)
                ListTile(
                  key: const Key('partHelped'),
                  leading: Icon(
                    p.helped ? Icons.check_box : Icons.check_box_outline_blank,
                  ),
                  title: const Text('Только помогал'),
                  subtitle: const Text(
                    'вышел ненадолго или сразу выбыл; в победы и поражения '
                    'не считается',
                  ),
                  onTap: () => Navigator.pop(c, 'helped'),
                ),
              ListTile(
                key: const Key('partNote'),
                leading: const Icon(Icons.edit_note),
                title: const Text('Что делал'),
                subtitle: p.note.isEmpty ? null : Text(p.note),
                onTap: () => Navigator.pop(c, 'note'),
              ),
              if (side != 0)
                ListTile(
                  key: const Key('partSwap'),
                  leading: const Icon(Icons.swap_horiz),
                  title: const Text('На другую сторону'),
                  onTap: () => Navigator.pop(c, 'swap'),
                ),
              ListTile(
                key: const Key('partRemove'),
                leading: const Icon(Icons.person_remove, color: NColors.danger),
                title: const Text(
                  'Убрать из события',
                  style: TextStyle(color: NColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    switch (r) {
      case 'note':
        final t = await promptText(
          context,
          'Что делал',
          initial: p.note,
          hint: 'например: отрубил руку, потом выбыл',
        );
        if (t != null) {
          await vault.setRelationNote(p.ownerId, p.relationId, t);
        }
      case 'helped':
        await vault.updateRelation(
          p.ownerId,
          p.relationId,
          (x) => x.helped = !p.helped,
        );
      case 'swap':
        await vault.updateRelation(
          p.ownerId,
          p.relationId,
          (x) => x.side = side == 1 ? 2 : 1,
        );
      case 'remove':
        await vault.removeRelation(p.ownerId, p.relationId);
      default:
        if (r.startsWith('role:')) {
          await vault.updateRelation(
            p.ownerId,
            p.relationId,
            (x) => x.role = r.substring(5),
          );
        }
    }
  }
}

/// «Кто что делал»: in a fight of many, one line for each: carried it,
/// helped, was out at once, left.
class _WhoDidWhat extends StatelessWidget {
  final List<RelView> people;
  const _WhoDidWhat({required this.people});

  @override
  Widget build(BuildContext context) {
    final told = [
      for (final helped in [false, true])
        for (final p in people)
          if (p.helped == helped && p.note.isNotEmpty) p,
    ];
    if (told.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('whoDidWhat'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 16),
        Text(
          'Кто что делал',
          style: TextStyle(color: NColors.textDim, fontSize: 12),
        ),
        const SizedBox(height: 4),
        for (final p in told)
          InkWell(
            onTap: () => openNode(context, p.other),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: p.other.displayTitle,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' — ${p.note}'),
                  ],
                ),
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ),
      ],
    );
  }
}

/// One event in a list: icon, title, when, result for [of].
class EventRow extends StatelessWidget {
  final Node event;
  final Participation? of;
  const EventRow({super.key, required this.event, this.of});

  @override
  Widget build(BuildContext context) {
    final res = of?.result;
    final (label, color) = switch (res) {
      Outcome.side1 => ('победа', winColor),
      Outcome.side2 => ('поражение', lossColor),
      Outcome.draw => ('ничья', drawColor),
      Outcome.unfinished => ('не закончен', NColors.textDim),
      null => ('', NColors.textDim),
    };
    final ep = event.eventEpisode;
    final sub = [
      event.eventKind,
      if (ep != null)
        episodeText(context.vault.get(event.data['sourceId'] as String?), ep)
      else if (event.str('when').isNotEmpty)
        event.str('when')
      else if (event.str('episodes').isNotEmpty)
        'серии ${event.str('episodes')}',
      if (of?.rel.helped ?? false) 'помогал',
      if (of != null && of!.role.isNotEmpty) of!.role,
    ].where((x) => x.isNotEmpty).join(' · ');
    return InkWell(
      key: Key('eventRow_${event.id}'),
      onTap: () => openNode(context, event),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: eventColor(event).withValues(alpha: 0.18),
                shape: BoxShape.circle,
              ),
              child: Icon(eventIcon(event), size: 19, color: eventColor(event)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (sub.isNotEmpty)
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: NColors.textDim),
                    ),
                ],
              ),
            ),
            if (label.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  label,
                  style: TextStyle(color: color, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// On a character: battles won and lost, events, milestones.
class CharacterEvents extends StatelessWidget {
  final Node node;
  final bool viewMode;
  const CharacterEvents({
    super.key,
    required this.node,
    required this.viewMode,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final events = eventsOf(vault, node);
    final miles = node.milestones;
    if (viewMode && events.isEmpty && miles.isEmpty) {
      return const SizedBox.shrink();
    }
    final rec = battleRecord(vault, node);
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    Widget stat(String key, String label, int v, Color c) => Container(
      key: Key(key),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text('$label $v', style: TextStyle(color: c, fontSize: 13)),
    );
    final ordered = [...miles]
      ..sort((a, b) {
        final x = a.number, y = b.number;
        if (x != null && y != null) return x.compareTo(y);
        return 0;
      });
    return Container(
      key: const Key('charEvents'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('События и бои', style: dim),
          if (rec.battles > 0 ||
              rec.helped > 0 ||
              rec.deaths > 0 ||
              rec.kills > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (rec.battles > 0) ...[
                    stat('statBattles', 'Боёв', rec.battles, context.accent),
                    stat('statWins', 'Побед', rec.wins, winColor),
                    stat('statLosses', 'Поражений', rec.losses, lossColor),
                    if (rec.draws > 0)
                      stat('statDraws', 'Ничьих', rec.draws, drawColor),
                    if (rec.dryWins > 0)
                      stat('statDry', 'Всухую', rec.dryWins, winColor),
                    if (rec.slivs > 0)
                      stat('statSlivs', 'Слили', rec.slivs, lossColor),
                  ],
                  if (rec.helped > 0)
                    stat('statHelped', 'Помогал', rec.helped, drawColor),
                  if (rec.kills > 0)
                    stat('statKills', 'Победил насмерть', rec.kills, lossColor),
                  if (rec.deaths > 0)
                    stat('statDeaths', 'Смертей', rec.deaths, NColors.textDim),
                ],
              ),
            ),
          for (final p in events) EventRow(event: p.event, of: p),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addEvent'),
                icon: const Icon(Icons.add),
                label: const Text('Событие (бой, экзамен, смерть…)'),
                onPressed: () =>
                    addRelationFlow(context, node, type: 'tookPart'),
              ),
            ),
          const Divider(height: 12),
          Text('Вехи', style: dim),
          for (final (i, m) in ordered.indexed)
            InkWell(
              key: Key('milestone_$i'),
              onLongPress: viewMode
                  ? null
                  : () => _editMilestone(context, miles.indexOf(m)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          margin: const EdgeInsets.only(top: 4),
                          decoration: BoxDecoration(
                            color: context.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 86,
                      child: Text(
                        m.when.isEmpty ? '—' : m.when,
                        style: TextStyle(color: context.accent),
                      ),
                    ),
                    Expanded(child: Text(m.text)),
                  ],
                ),
              ),
            ),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addMilestone'),
                icon: const Icon(Icons.flag),
                label: const Text('Веха («в 12 лет начал обучение»)'),
                onPressed: () => _editMilestone(context, -1),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _editMilestone(BuildContext context, int index) =>
      editMilestone(context, node, index);
}

/// Adds (index -1), changes or deletes a milestone of [node].
Future<void> editMilestone(BuildContext context, Node node, int index) async {
  final vault = context.vault;
  final list = node.milestones;
  final cur = index >= 0 ? list[index] : Milestone();
  final r = await showDialog<Milestone?>(
    context: context,
    builder: (_) => _MilestoneDialog(initial: cur, canDelete: index >= 0),
  );
  if (r == null) return;
  if (r.text.isEmpty) {
    if (index >= 0) list.removeAt(index);
  } else if (index >= 0) {
    list[index] = r;
  } else {
    list.add(r);
  }
  node.milestones = list;
  await vault.save(node);
}

class _MilestoneDialog extends StatefulWidget {
  final Milestone initial;
  final bool canDelete;
  const _MilestoneDialog({required this.initial, required this.canDelete});

  @override
  State<_MilestoneDialog> createState() => _MilestoneDialogState();
}

class _MilestoneDialogState extends State<_MilestoneDialog> {
  late final _when = TextEditingController(text: widget.initial.when);
  late final _text = TextEditingController(text: widget.initial.text);

  @override
  void dispose() {
    _when.dispose();
    _text.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(
    context,
    Milestone(when: _when.text.trim(), text: _text.text.trim()),
  );

  @override
  Widget build(BuildContext context) => KeepTyped(
    entered: () => '${_when.text}|${_text.text}',
    onSave: _save,
    texts: () => [_when.text, _text.text],
    child: AlertDialog(
      title: const Text('Веха'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('milestoneWhen'),
              controller: _when,
              decoration: const InputDecoration(
                labelText: 'Когда',
                hintText: '12 лет, серия 30, после войны',
              ),
            ),
            TextField(
              key: const Key('milestoneText'),
              controller: _text,
              decoration: const InputDecoration(
                labelText: 'Что случилось',
                hintText: 'стал чунином',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final s in milestoneSuggestions)
                  ActionChip(
                    label: Text(s),
                    onPressed: () => setState(() => _text.text = s),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        if (widget.canDelete)
          TextButton(
            key: const Key('milestoneDelete'),
            onPressed: () => Navigator.pop(context, Milestone()),
            child: const Text(
              'УДАЛИТЬ',
              style: TextStyle(color: NColors.danger),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ОТМЕНА'),
        ),
        TextButton(
          key: const Key('milestoneSave'),
          onPressed: _save,
          child: const Text('СОХРАНИТЬ'),
        ),
      ],
    ),
  );
}
