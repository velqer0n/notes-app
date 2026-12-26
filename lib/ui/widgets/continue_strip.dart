import 'package:material_ui/material_ui.dart';

import '../../data/title_parts.dart';
import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../screens/day_screen.dart';
import '../theme.dart';
import 'attachments_view.dart' show EncryptedImage;
import 'item_icon.dart' show templateIcon;
import 'episode_grid.dart' show episodeLabel, episodeWord;
import 'quiet_builder.dart';

const _readKinds = readKinds;

/// Titles in progress, most recently touched first. Games have no
/// episodes to continue: they are not here.
List<Node> watchingNow(Iterable<Node> all) {
  final list = [
    for (final n in all)
      if (n.type == NodeType.note &&
          n.data['template'] == 'title' &&
          n.str('kind') != 'Игра' &&
          n.str('status') == 'В процессе')
        n,
  ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return list;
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
    ];
    if (list.isEmpty) return const SizedBox.shrink();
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
                    list.every((n) => _readKinds.contains(n.str('kind')))
                        ? 'ПРОДОЛЖИТЬ ЧИТАТЬ'
                        : list.any((n) => _readKinds.contains(n.str('kind')))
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
            height: 92,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              itemCount: list.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (c, i) => _card(
                c,
                list[i],
                // One alone fills the row; several peek out to scroll.
                width: list.length == 1 ? MediaQuery.sizeOf(c).width - 16 : 270,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, Node n, {double width = 270}) {
    final total = progressOf(n).total;
    final seen = watchedTotal(n);
    final next = nextEpisode(n);
    final due = traditionDue(n, episodeClock());
    final done = !due && total > 0 && seen >= total;
    final airs = nextAiring(n, episodeClock());
    final poster = n.gallery.firstOrNull;
    return Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('continue_${n.id}'),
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
        ),
      ),
    );
  }
}
