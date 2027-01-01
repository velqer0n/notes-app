import 'package:material_ui/material_ui.dart';

import '../../data/title_parts.dart';
import '../../data/episodes.dart';
import '../../data/left_off.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../manga/manga_reader.dart';
import '../navigation.dart';
import '../screens/day_screen.dart';
import '../screens/recent_screen.dart';
import '../files/guest_screen.dart' show readOnce;
import '../story/story_add.dart' show isBookFile;
import '../story/reader_screen.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'item_icon.dart' show templateIcon;
import 'episode_grid.dart' show episodeLabel, episodeWord;
import 'quiet_builder.dart';
import 'toasts.dart';

const _readKinds = readKinds;

/// Titles in progress, most recently touched first. Games have no
/// episodes to continue: they are not here.
List<Node> watchingNow(Iterable<Node> all) {
  final list = [
    for (final n in all)
      if (n.type == NodeType.note &&
          n.data['template'] == 'title' &&
          n.str('kind') != 'Игра' &&
          n.str('status') == 'В процессе' &&
          !_nothingLeft(n))
        n,
  ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return list;
}

/// Every chapter loaded is read and nobody said how many there are: without
/// this it would ask for one more chapter for ever. Back with a new one.
bool _nothingLeft(Node n) =>
    progressOf(n).total <= 0 &&
    chaptersOf(n).isNotEmpty &&
    nextChapter(n) == null;

const _offKey = 'homeOff';

/// Where the title stands: taken off «until the next one», it is back when
/// this is another.
String _standsAt(Node n, DateTime now) => traditionDue(n, now)
    ? 'year ${now.year}'
    : '${n.pastViews.length}.${watchedTotal(n)}';

/// Taken off the strip by hand.
bool offHome(Node n, DateTime now) {
  final off = n.data[_offKey];
  return off == 'all' || (off != null && off == _standsAt(n, now));
}

/// Whether the home screen has the strip at all (a kept view).
bool stripShown(BuildContext context) =>
    context.vault.settings.views['homeNext'] != false;

/// The titles that never show in the strip, to be given back.
List<Node> offHomeForGood(Iterable<Node> all) => [
  for (final n in all)
    if (n.data[_offKey] == 'all') n,
];

Future<void> backOnHome(BuildContext context, List<Node> list) async {
  final vault = context.vault;
  for (final n in list) {
    n.data.remove(_offKey);
    await vault.save(n);
  }
}

/// «Продолжить смотреть» on the home screen: posters of what is being
/// watched now, with the next episode and a +1 button.
class ContinueStrip extends StatefulWidget {
  const ContinueStrip({super.key});

  @override
  State<ContinueStrip> createState() => _ContinueStripState();
}

class _ContinueStripState extends State<ContinueStrip> {
  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) => _strip(context),
    );
  }

  Widget _strip(BuildContext context) {
    final vault = context.vault;
    if (!stripShown(context)) return const SizedBox.shrink();
    // Not deleted (nor in a deleted folder), not behind a password.
    final open = vault.allNotes();
    final now = episodeClock();
    final list = [
      ...watchingNow(open),
      for (final n in open)
        if (n.type == NodeType.note &&
            n.data['template'] == 'title' &&
            n.str('kind') != 'Игра' &&
            traditionDue(n, now))
          n,
    ]..removeWhere((n) => offHome(n, now));
    final left = leftOff(
      vault,
      but: {
        for (final n in open)
          if (n.data['template'] == 'title' && offHome(n, now)) n.id,
        for (final n in list) n.id,
      },
    );
    // By when each was touched: what is being read now stands first.
    final cards = <(DateTime, Widget Function(BuildContext, double))>[
      for (final n in list) (n.updatedAt, (c, w) => _card(c, n, width: w)),
      for (final x in left) (x.it.item.at, (c, w) => _leftCard(c, x, width: w)),
    ];
    if (left.isNotEmpty) cards.sort((a, b) => b.$1.compareTo(a.$1));
    if (cards.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('continueStrip'),
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12, right: 4, bottom: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    left.every((x) => !x.isVideo && !x.isSound) &&
                            list.every(
                              (n) => _readKinds.contains(n.str('kind')),
                            )
                        ? 'ПРОДОЛЖИТЬ ЧИТАТЬ'
                        : left.any((x) => !x.isVideo) ||
                              list.any(
                                (n) => _readKinds.contains(n.str('kind')),
                              )
                        ? 'ПРОДОЛЖИТЬ'
                        : 'ПРОДОЛЖИТЬ СМОТРЕТЬ',
                    style: TextStyle(
                      color: NColors.textDim,
                      fontSize: 11.5,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                // What was marked today, a tap away to check it.
                if (watchedOn(open, dayKey(now)) case final today
                    when today.isNotEmpty)
                  TextButton.icon(
                    key: const Key('stripToday'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.today, size: 16),
                    label: Text(
                      'сегодня ${today.fold(0, (a, x) => a + x.$2.count)} ✓',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DayScreen()),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            // Two lines of the name and one more, whatever the letters.
            height: 32 + MediaQuery.textScalerOf(context).scale(60),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: cards.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              // One alone fills the row; several peek out to scroll.
              itemBuilder: (c, i) => cards[i].$2(
                c,
                cards.length == 1 ? MediaQuery.sizeOf(c).width - 16 : 270,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A comic, a story or a video left in the middle: a tap goes on.
  Widget _leftCard(BuildContext context, LeftOff x, {required double width}) =>
      Material(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('left_${x.key}'),
          onTap: () async {
            final n = x.it.note;
            await switch (x) {
              LeftOff(it: (:final file?, item: _, note: _, chapter: _))
                  when isBookFile(file) =>
                readOnce(context, file, n),
              LeftOff(isFile: true) => openRecent(context, x.it),
              LeftOff(next: final c?) => readManga(context, n, c),
              _ => openReader(context, n),
            };
            if (mounted) setState(() {});
          },
          onLongPress: () => openNode(context, x.it.note),
          child: SizedBox(
            width: width,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 0, 0),
                  child: RecentPicture(
                    x.isFile
                        ? x.it
                        : (
                            item: x.it.item,
                            note: x.it.note,
                            file: null,
                            chapter: null,
                          ),
                    size: 72,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          x.isFile ? x.it.file!.name : x.it.note.displayTitle,
                          maxLines: width > 300 ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${x.kind} · ${x.where}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                        if (x.share case final s?) ...[
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: s,
                            minHeight: 4,
                            borderRadius: BorderRadius.circular(2),
                            backgroundColor: NColors.background,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: IconButton(
                    key: Key('leftOff_${x.key}'),
                    tooltip: 'Убрать, пока не откроете снова',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close, size: 18, color: NColors.textDim),
                    onPressed: () {
                      final v = context.vault;
                      takeOffLeft(v, x);
                      Toasts.instance.show(
                        'Убрано, пока не откроете снова',
                        action: ToastAction(
                          'ОТМЕНИТЬ',
                          () => takeOffLeft(v, x, back: true),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  /// Ways to take [n] off the strip.
  Future<void> _takeOff(BuildContext context, Node n) async {
    final vault = context.vault;
    final now = episodeClock();
    final due = traditionDue(n, now);
    final total = progressOf(n).total;
    final word = _readKinds.contains(n.str('kind')) ? 'главы' : 'серии';
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) {
        Widget row(String what, IconData icon, String title, String about) =>
            ListTile(
              key: Key('stripOff_$what'),
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(about),
              onTap: () => Navigator.pop(c, what),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    n.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: const Text('Убрать с главной. Заметка останется'),
                ),
                row(
                  'now',
                  Icons.close,
                  due ? 'Убрать до следующего года' : 'Убрать пока',
                  due
                      ? 'Традиция останется'
                      : 'Вернётся после следующей отмеченной $word',
                ),
                row(
                  'all',
                  Icons.visibility_off_outlined,
                  'Больше не показывать',
                  'Вернуть можно в настройках',
                ),
                if (!due) ...[
                  if (total <= 0 || watchedTotal(n) >= total)
                    row(
                      'Завершено',
                      Icons.check_circle_outline,
                      'Завершено',
                      'Поменяет статус',
                    ),
                  row(
                    'Отложено',
                    Icons.pause_circle_outline,
                    'Отложено',
                    'Поменяет статус',
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (pick == null) return;
    final key = pick == 'now' || pick == 'all' ? _offKey : 'status';
    final before = n.data[key];
    Future<void> put(Object? value) async {
      value == null ? n.data.remove(key) : n.data[key] = value;
      await vault.save(n);
      if (mounted) setState(() {});
    }

    await put(pick == 'now' ? _standsAt(n, now) : pick);
    Toasts.instance.show(
      key == 'status' ? '«${n.displayTitle}»: $pick' : 'Убрано с главной',
      action: ToastAction('ОТМЕНИТЬ', () => put(before)),
    );
  }

  Widget _card(BuildContext context, Node n, {double width = 270}) {
    final total = progressOf(n).total;
    final seen = watchedTotal(n);
    final next = nextEpisode(n);
    final due = traditionDue(n, episodeClock());
    final done = !due && (total > 0 && seen >= total || readWhole(n));
    final airs = nextAiring(n, episodeClock());
    final poster = n.gallery.firstOrNull;
    return Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('continue_${n.id}'),
        onLongPress: () => _takeOff(context, n),
        onTap: () async {
          await openNode(context, n);
          if (mounted) setState(() {});
        },
        child: SizedBox(
          width: width,
          child: Row(
            children: [
              Container(
                width: 62,
                color: NColors.background,
                child: poster == null
                    ? Icon(templateIcon(n), color: NColors.textDim)
                    : EncryptedImage(
                        attachmentId: poster,
                        fit: BoxFit.cover,
                        cacheWidth: 200,
                      ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        n.displayTitle,
                        maxLines: width > 300 ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        due
                            ? 'Традиция · пора пересмотреть'
                            : done && airs != null
                            ? 'новая серия — ${airingLabel(airs, episodeClock())}'
                            : done
                            ? 'всё ${watchWords(n).done}'
                            : episodeLabel(n, next),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: NColors.textDim, fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      if (total > 0)
                        LinearProgressIndicator(
                          value: seen / total,
                          minHeight: 4,
                          borderRadius: BorderRadius.circular(2),
                          backgroundColor: NColors.background,
                        ),
                    ],
                  ),
                ),
              ),
              // One above the other: the name keeps the width.
              Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    key: Key('stripOff_${n.id}'),
                    tooltip: 'Убрать с главной',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close, size: 18, color: NColors.textDim),
                    onPressed: () => _takeOff(context, n),
                  ),
                  if (due)
                    IconButton(
                      key: Key('tradStart_${n.id}'),
                      tooltip: 'Пересмотреть',
                      icon: const Icon(Icons.replay_circle_filled),
                      color: context.accent,
                      onPressed: () async {
                        if (watchedTotal(n) > 0) startRewatch(n);
                        n.data['status'] = 'В процессе';
                        await context.vault.save(n);
                        if (mounted) setState(() {});
                      },
                    )
                  else if (!done)
                    IconButton(
                      key: Key('continuePlus_${n.id}'),
                      tooltip: '+1 ${episodeWord(n).toLowerCase()}',
                      icon: const Icon(Icons.add_circle),
                      color: context.accent,
                      onPressed: () async {
                        toggleWatched(n, next);
                        await context.vault.save(n);
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
