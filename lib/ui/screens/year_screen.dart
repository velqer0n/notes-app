import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/year_summary.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/watch_day.dart' show timesLabel;

/// «Итоги года»: episodes, hours, days, by month, genres, best of the year.
class YearScreen extends StatefulWidget {
  final int? year;
  const YearScreen({super.key, this.year});

  @override
  State<YearScreen> createState() => _YearScreenState();
}

class _YearScreenState extends State<YearScreen> {
  int? _year;

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    final all = vault.all.where((n) => !vault.isBehindLock(n)).toList();
    final years = summaryYears(all);
    final year =
        _year ??
        widget.year ??
        (years.isEmpty ? episodeClock().year : years.first);
    final s = yearSummary(all, year);
    return Scaffold(
      appBar: AppBar(title: Text('Итоги $year')),
      body: ListView(
        key: const Key('yearList'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
        children: [
          if (years.length > 1)
            Wrap(
              spacing: 6,
              children: [
                for (final y in years)
                  ChoiceChip(
                    key: Key('year_$y'),
                    label: Text('$y'),
                    selected: y == year,
                    onSelected: (_) => setState(() => _year = y),
                  ),
              ],
            ),
          if (s.episodes == 0 && s.finished.isEmpty && s.rewatched.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'За $year в дневнике пусто. Отмечайте серии — '
                'здесь соберутся итоги.',
                textAlign: TextAlign.center,
                style: TextStyle(color: NColors.textDim),
              ),
            )
          else ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _tile('Серий', '${s.episodes}', 'yearEpisodes'),
                _tile('Часов ≈', '${s.hours}', 'yearHours'),
                _tile('Дней с сериями', '${s.days.length}', 'yearDays'),
                _tile('Досмотрено', '${s.finished.length}', 'yearFinished'),
                _tile('Пересмотрено', '${s.rewatched.length}', 'yearRewatched'),
                _tile('Начато', '${s.started.length}', 'yearStarted'),
              ],
            ),
            if (s.busiestDay.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'Рекорд — ${s.busiestCount} '
                  '${_eps(s.busiestCount)} за день, '
                  '${DateFormat('d MMMM', 'ru').format(DateTime.parse(s.busiestDay))}',
                  key: const Key('yearRecord'),
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            if (s.byMonth.isNotEmpty) ...[
              _header('По месяцам'),
              _bars(context, [
                for (var m = 1; m <= 12; m++)
                  if (s.byMonth[m] != null)
                    (
                      DateFormat.LLLL('ru').format(DateTime(2000, m)),
                      s.byMonth[m]!,
                    ),
              ]),
            ],
            if (s.genres.isNotEmpty) ...[
              _header('Жанры года'),
              _bars(context, [
                for (final e
                    in (s.genres.entries.toList()
                          ..sort((a, b) => b.value.compareTo(a.value)))
                        .take(6))
                  (e.key, e.value),
              ]),
            ],
            if (s.best.isNotEmpty) ...[
              _header('Лучшее за год'),
              for (final n in s.best) _row(context, n, '★ ${n.rating}'),
            ],
            if (s.finished.isNotEmpty) ...[
              _header('Досмотрел'),
              for (final n in s.finished) _row(context, n, ''),
            ],
            if (s.rewatched.isNotEmpty) ...[
              _header('Пересмотрел'),
              for (final n in s.rewatched)
                _row(context, n, timesLabel(n.timesWatched)),
            ],
          ],
        ],
      ),
    );
  }

  static String _eps(int n) {
    final d = n % 10, h = n % 100;
    if (d == 1 && h != 11) return 'серия';
    if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return 'серии';
    return 'серий';
  }

  Widget _tile(String label, String value, String key) => Container(
    key: Key(key),
    width: 110,
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
        Text(label, style: TextStyle(color: NColors.textDim, fontSize: 12)),
      ],
    ),
  );

  Widget _header(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
    child: Text(t, style: const TextStyle(fontSize: 16)),
  );

  Widget _bars(BuildContext context, List<(String, int)> rows) {
    final top = rows.fold(0, (a, r) => r.$2 > a ? r.$2 : a);
    return Column(
      children: [
        for (final (label, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 100,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (c, box) => Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 12,
                        width: top == 0
                            ? 0
                            : (box.maxWidth * v / top).clamp(2.0, box.maxWidth),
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
                  width: 40,
                  child: Text(
                    '$v',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 13, color: NColors.text),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _row(BuildContext context, Node n, String trailing) {
    final poster = n.gallery.firstOrNull;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 2),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: 32,
          height: 46,
          child: poster == null
              ? Container(color: NColors.panel)
              : EncryptedImage(
                  attachmentId: poster,
                  fit: BoxFit.cover,
                  cacheWidth: 100,
                ),
        ),
      ),
      title: Text(n.displayTitle),
      trailing: trailing.isEmpty
          ? null
          : Text(
              trailing,
              style: TextStyle(
                color: trailing.startsWith('★')
                    ? NColors.yellow
                    : NColors.textDim,
              ),
            ),
      onTap: () => openNode(context, n),
    );
  }
}
