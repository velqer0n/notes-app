/// How much was read: today, the week, days in a row, by books.
library;

import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/reading_log.dart';
import '../../data/story.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/quiet_builder.dart';

/// «ещё 3 ч, при вашем темпе 4 дня» for a story not read to its end.
String finishWords(Node n, int pace) {
  if (!isStory(n)) return '';
  final read = readParts(n);
  final words = storyParts(n)
      .where((s) => !read.contains(s.id))
      .fold(0, (a, s) => a + s.words);
  if (words == 0) return '';
  final seconds = words * 60 ~/ readingSpeed;
  final left = 'осталось ${spentWords(seconds)}';
  if (pace < 60) return left;
  final days = math.max(1, (seconds / pace).ceil());
  return '$left, при вашем темпе $days '
      '${manyWord(days, 'день', 'дня', 'дней')}';
}

class ReadingStatsScreen extends StatelessWidget {
  const ReadingStatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return Scaffold(
      appBar: AppBar(title: const Text('Сколько прочитано')),
      body: QuietBuilder(
        listenable: v,
        builder: (context, _) => _body(context, v, readingSum(v)),
      ),
    );
  }

  Widget _body(BuildContext context, Vault v, ReadingSum s) {
    if (s.total == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Время считается, пока открыта читалка и вы листаете. '
            'Почитайте немного, и оно появится здесь.',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
        ),
      );
    }
    Widget tile(String value, String label) => Expanded(
      child: Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
        decoration: BoxDecoration(
          color: NColors.panel,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            FittedBox(
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: NColors.textDim),
            ),
          ],
        ),
      ),
    );
    final most = s.week.fold(1, (a, d) => math.max(a, d.$2));
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Row(
          children: [
            tile(spentWords(s.today), 'сегодня'),
            tile(
              '${s.streak} ${manyWord(s.streak, 'день', 'дня', 'дней')}',
              'подряд',
            ),
            tile(spentWords(s.total), 'всего'),
          ],
        ),
        const SizedBox(height: 12),
        const Text('За неделю', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        for (final (day, sec) in s.week)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 62,
                  child: Text(
                    DateFormat('E, d', 'ru').format(day),
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: sec / most,
                      child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                          color: context.accent,
                          borderRadius: const BorderRadius.horizontal(
                            right: Radius.circular(4),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 92,
                  child: Text(
                    sec == 0 ? '–' : spentWords(sec),
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        const Text('По книгам', style: TextStyle(fontWeight: FontWeight.w600)),
        for (final (n, sec) in s.books.take(50))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CoverIcon(node: n, vault: v, size: 44),
            title: Text(
              n.displayTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: switch (finishWords(n, s.pace)) {
              '' => null,
              final t => Text(t),
            },
            trailing: Text(spentWords(sec)),
            onTap: () => openNode(context, n),
          ),
      ],
    );
  }
}
