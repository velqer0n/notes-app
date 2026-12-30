import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'keep_typed.dart';
import '../../data/character.dart';
import '../../data/episodes.dart';
import '../../data/events.dart';
import '../../data/models.dart';
import '../../data/relations.dart';
import '../../data/title_parts.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'episode_grid.dart' show episodeLabel;
import 'event_view.dart';
import 'relations_view.dart' show addRelationFlow, openGraph, relColor;

/// Titles a character belongs to: its own and the rest of the franchise.
List<Node> characterTitles(BuildContext context, Node ch) {
  final vault = context.vault;
  final src = vault.get(ch.data['sourceId'] as String?);
  if (src == null || src.isTrashed || vault.isClosed(src)) return const [];
  return [src, ...vault.relatedTitles(src).where((t) => t.id != src.id)];
}

/// How many things the "Путь" tab has: events, milestones, episodes.
int pathCount(BuildContext context, Node ch) {
  final vault = context.vault;
  final eps = episodesWith(vault.allNotes(), ch.id);
  return eventsOf(vault, ch).length +
      ch.milestones.length +
      eps.fold(0, (a, e) => a + e.$2.length);
}

/// "Путь": where the character appears, and its story along the episodes
/// (moments from episode cards, events and battles, milestones).
class CharacterPath extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const CharacterPath({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final titles = characterTitles(context, node);
    final apps = appearancesOf(node, titles);
    final mentions = episodesWith(vault.allNotes(), node.id);
    final events = eventsOf(vault, node);
    final miles = [...node.milestones.indexed]
      ..sort((a, b) {
        final x = a.$2.number, y = b.$2.number;
        if (x != null && y != null) return x.compareTo(y);
        return 0;
      });
    final rec = battleRecord(vault, node);
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final accent = context.accent;
    final first = mentions.isEmpty
        ? null
        : episodeLabel(mentions.first.$1, mentions.first.$2.first);

    Widget stat(String key, String label, int v, Color c) => Container(
      key: Key(key),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text('$label $v', style: TextStyle(color: c, fontSize: 13)),
    );

    // Moments and events with an episode go in episode order; the rest of
    // the events after them, milestones last.
    final titleIdx = {for (final (i, t) in titles.indexed) t.id: i};
    final timed = <((int, int), Widget)>[
      for (final (t, eps) in mentions)
        for (final i in eps)
          (
            (titleIdx[t.id] ?? 999, i),
            _Dot(
              child: _Moment(
                key: Key('mention_${t.id}_$i'),
                title: t,
                episode: i,
                mark: t.episodeMarks[i] ?? EpisodeMark(),
                showTitle: mentions.length > 1,
              ),
            ),
          ),
    ];
    final untimed = <Widget>[];
    for (final p in events) {
      final w = _Dot(
        color: eventColor(p.event),
        child: EventRow(event: p.event, of: p),
      );
      final ep = p.event.eventEpisode;
      final at = titleIdx[p.event.data['sourceId']];
      if (ep != null && at != null) {
        timed.add(((at, ep), w));
      } else {
        untimed.add(w);
      }
    }
    timed.sort((a, b) {
      final c = a.$1.$1.compareTo(b.$1.$1);
      return c != 0 ? c : a.$1.$2.compareTo(b.$1.$2);
    });
    final items = <Widget>[
      for (final t in timed) t.$2,
      ...untimed,
      for (final (i, m) in miles)
        _Dot(
          child: InkWell(
            key: Key('milestone_${miles.indexWhere((x) => x.$1 == i)}'),
            onLongPress: viewMode
                ? null
                : () => editMilestone(context, node, i),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.when.isEmpty ? 'веха' : m.when,
                    style: TextStyle(color: NColors.textDim, fontSize: 11.5),
                  ),
                  Text(m.text, style: const TextStyle(fontSize: 15)),
                ],
              ),
            ),
          ),
        ),
    ];

    return Column(
      key: const Key('charPath'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (apps.isNotEmpty)
          Container(
            key: const Key('charAppears'),
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: NColors.panel,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('ПОЯВЛЕНИЯ', style: dim),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final a in apps)
                      GestureDetector(
                        key: Key('appear_${a.part.id}'),
                        onTap: viewMode
                            ? null
                            : () {
                                toggleAppearance(node, a);
                                onChanged();
                              },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: a.on ? accent : NColors.panelLight,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            titles.length > 1 && a.title.id != titles.first.id
                                ? '${partLabel(a.title, a.part)} · ${a.title.displayTitle}'
                                : partLabel(a.title, a.part),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: a.on ? Colors.black87 : NColors.textDim,
                              fontWeight: a.on ? FontWeight.w600 : null,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    'в ${apps.where((a) => a.on).length} из ${apps.length}',
                    if (first != null) 'первое: $first',
                    if (!viewMode && first == null) 'нажми, где есть',
                  ].join(' · '),
                  style: dim,
                ),
              ],
            ),
          ),
        if (rec.battles > 0 || rec.deaths > 0 || rec.kills > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (rec.battles > 0) ...[
                  stat('statBattles', 'Боёв', rec.battles, accent),
                  stat('statWins', 'Побед', rec.wins, winColor),
                  stat('statLosses', 'Поражений', rec.losses, lossColor),
                  if (rec.draws > 0)
                    stat('statDraws', 'Ничьих', rec.draws, drawColor),
                  if (rec.dryWins > 0)
                    stat('statDry', 'Всухую', rec.dryWins, winColor),
                  if (rec.slivs > 0)
                    stat('statSlivs', 'Слили', rec.slivs, lossColor),
                ],
                if (rec.kills > 0)
                  stat('statKills', 'Победил насмерть', rec.kills, lossColor),
                if (rec.deaths > 0)
                  stat('statDeaths', 'Смертей', rec.deaths, NColors.textDim),
              ],
            ),
          ),
        if (items.isNotEmpty)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 12, 0, 0),
            padding: const EdgeInsets.only(left: 16),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: NColors.panelLight, width: 2),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: items,
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
            child: Text(
              'Здесь будет путь персонажа: отметь его в карточке серии '
              '(долгое нажатие на серию), добавь событие или веху.',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
        if (!viewMode)
          Wrap(
            children: [
              TextButton.icon(
                key: const Key('addEvent'),
                icon: const Icon(Icons.add),
                label: const Text('Событие (бой, экзамен, смерть…)'),
                onPressed: () =>
                    addRelationFlow(context, node, type: 'tookPart'),
              ),
              TextButton.icon(
                key: const Key('addMilestone'),
                icon: const Icon(Icons.flag_outlined),
                label: const Text('Веха («в 12 лет начал обучение»)'),
                onPressed: () => editMilestone(context, node, -1),
              ),
            ],
          ),
      ],
    );
  }
}

/// A point on the line of the timeline.
class _Dot extends StatelessWidget {
  final Widget child;
  final Color? color;
  const _Dot({required this.child, this.color});

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Padding(padding: const EdgeInsets.only(bottom: 8), child: child),
      Positioned(
        left: -24,
        top: 8,
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color ?? context.accent,
            shape: BoxShape.circle,
            border: Border.all(color: NColors.background, width: 2),
          ),
        ),
      ),
    ],
  );
}

/// A moment from an episode card where the character stood out.
class _Moment extends StatelessWidget {
  final Node title;
  final int episode;
  final EpisodeMark mark;
  final bool showTitle;
  const _Moment({
    super.key,
    required this.title,
    required this.episode,
    required this.mark,
    required this.showTitle,
  });

  @override
  Widget build(BuildContext context) {
    final head = [
      mark.best,
      mark.events,
      mark.note,
    ].map((s) => s.trim()).firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final lines = head.split('\n');
    final photo = mark.photos.firstOrNull;
    final where = [
      episodeLabel(title, episode),
      if (showTitle) title.displayTitle,
    ].join(' · ');
    return InkWell(
      onTap: () => openNode(context, title),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                where,
                if (mark.rating > 0) '★ ${mark.rating}',
                ...mark.emotions.take(3),
              ].join(' · '),
              style: TextStyle(color: NColors.textDim, fontSize: 11.5),
            ),
            Text(
              head.isEmpty ? 'Запомнилась в серии' : lines.first,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            if (lines.length > 1)
              Text(
                lines.skip(1).join(' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            if (mark.quote.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '«${mark.quote.trim()}»',
                  style: const TextStyle(fontStyle: FontStyle.italic),
                ),
              ),
            if (photo != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    height: 110,
                    width: double.infinity,
                    child: EncryptedImage(
                      attachmentId: photo,
                      fit: BoxFit.cover,
                      cacheWidth: 640,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ quotes

/// Favourite lines of a character, with where they were said.
class QuotesView extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const QuotesView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  Future<void> _edit(BuildContext context, int index) async {
    final list = node.quotes;
    final cur = index >= 0 ? list[index] : Quote();
    final r = await showDialog<Quote>(
      context: context,
      builder: (_) => _QuoteDialog(initial: cur, canDelete: index >= 0),
    );
    if (r == null) return;
    if (r.text.trim().isEmpty) {
      if (index >= 0) list.removeAt(index);
    } else if (index >= 0) {
      list[index] = r;
    } else {
      list.add(r);
    }
    node.quotes = list;
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final list = node.quotes;
    if (viewMode && list.isEmpty) return const SizedBox.shrink();
    final accent = context.accent;
    return Container(
      key: const Key('quotes'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'ЦИТАТЫ',
            style: TextStyle(color: NColors.textDim, fontSize: 12),
          ),
          for (final (i, q) in list.indexed)
            InkWell(
              key: Key('quote_$i'),
              onTap: viewMode ? null : () => _edit(context, i),
              child: Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: accent, width: 3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '«${q.text}»',
                      style: const TextStyle(
                        fontSize: 15,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                    if (q.when.isNotEmpty)
                      Text(
                        q.when,
                        style: TextStyle(
                          color: NColors.textDim,
                          fontSize: 11.5,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addQuote'),
                icon: const Icon(Icons.format_quote),
                label: const Text('Цитата'),
                onPressed: () => _edit(context, -1),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuoteDialog extends StatefulWidget {
  final Quote initial;
  final bool canDelete;
  const _QuoteDialog({required this.initial, required this.canDelete});

  @override
  State<_QuoteDialog> createState() => _QuoteDialogState();
}

class _QuoteDialogState extends State<_QuoteDialog> {
  late final _text = TextEditingController(text: widget.initial.text);
  late final _when = TextEditingController(text: widget.initial.when);

  @override
  void dispose() {
    _text.dispose();
    _when.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(
    context,
    Quote(text: _text.text.trim(), when: _when.text.trim()),
  );

  @override
  Widget build(BuildContext context) => KeepTyped(
    entered: () => '${_text.text}|${_when.text}',
    onSave: _save,
    texts: () => [_text.text, _when.text],
    child: AlertDialog(
      title: const Text('Цитата'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('quoteText'),
            controller: _text,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Что сказал(а)'),
          ),
          TextField(
            key: const Key('quoteWhen'),
            controller: _when,
            decoration: const InputDecoration(
              hintText: 'Где: 1 сезон, 3 серия',
            ),
          ),
        ],
      ),
      actions: [
        if (widget.canDelete)
          TextButton(
            key: const Key('quoteDelete'),
            onPressed: () => Navigator.pop(context, Quote()),
            child: const Text(
              'УДАЛИТЬ',
              style: TextStyle(color: NColors.danger),
            ),
          ),
        TextButton(
          key: const Key('quoteSave'),
          onPressed: _save,
          child: const Text('ГОТОВО'),
        ),
      ],
    ),
  );
}

// -------------------------------------------------------- relations map

/// A small picture of the character's ties: it in the middle, the others
/// around, coloured by kind. Tapping opens the full graph.
class RelationsMap extends StatelessWidget {
  final Node node;
  const RelationsMap({super.key, required this.node});

  @override
  Widget build(BuildContext context) {
    // One point per note, however many ways they are related.
    final once = <String>{};
    final rels = withoutRepeats(context.vault.relationsOf(node))
        .where(
          (r) =>
              r.spoiler.isEmpty &&
              r.kind.id != 'tookPart' &&
              once.add(r.other.id),
        )
        .toList();
    if (rels.length < 2) return const SizedBox.shrink();
    final shown = rels.take(10).toList();
    return Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: const Key('relMap'),
        borderRadius: BorderRadius.circular(10),
        onTap: () => openGraph(context, node),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'СХЕМА СВЯЗЕЙ',
                      style: TextStyle(color: NColors.textDim, fontSize: 12),
                    ),
                  ),
                  Icon(Icons.open_in_full, size: 16, color: NColors.textDim),
                ],
              ),
              SizedBox(
                height: 200,
                child: CustomPaint(
                  painter: _MapPainter(
                    font: DefaultTextStyle.of(context).style,
                    center: node.displayTitle,
                    accent: context.accent,
                    others: [
                      for (final r in shown)
                        (r.other.displayTitle, relColor(r.kind.group)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapPainter extends CustomPainter {
  final TextStyle font;
  final String center;
  final Color accent;
  final List<(String, Color)> others;
  _MapPainter({
    required this.font,
    required this.center,
    required this.accent,
    required this.others,
  });

  String _first(String s) {
    final w = s.trim().split(RegExp(r'\s+')).first;
    return w.length > 10 ? '${w.substring(0, 9)}…' : w;
  }

  void _label(Canvas c, String text, Offset at, Color color, double size) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: font.copyWith(color: color, fontSize: size),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 90);
    tp.paint(c, at - Offset(tp.width / 2, 0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final mid = Offset(size.width / 2, size.height / 2 - 6);
    final rx = size.width / 2 - 46, ry = size.height / 2 - 30;
    final line = Paint()
      ..strokeWidth = 2
      ..color = const Color(0xFF6B7680);
    final n = others.length;
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + 2 * math.pi * i / n;
      final p = mid + Offset(rx * math.cos(a), ry * math.sin(a));
      canvas.drawLine(mid, p, line..color = others[i].$2.withValues(alpha: .6));
      canvas.drawCircle(p, 11, Paint()..color = others[i].$2);
      _label(
        canvas,
        _first(others[i].$1),
        p + const Offset(0, 13),
        Colors.white70,
        11,
      );
    }
    canvas.drawCircle(mid, 20, Paint()..color = accent);
    _label(canvas, _first(center), mid + const Offset(0, 22), Colors.white, 12);
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.center != center || old.others.length != others.length;
}
