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
import 'picked_screen.dart';

/// «Итоги года»: episodes, hours, days, by month, genres, best of the year.
class YearScreen extends StatefulWidget {
  final int? year;
  const YearScreen({super.key, this.year});

  @override
  State<YearScreen> createState() => _YearScreenState();
}

class _YearScreenState extends State<YearScreen> {
  int? _year;

  /// Only anime, films, books… (null = everything).
  String? _group;

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    // Not what is in the bin (an old copy of a title would show up).
    final all = vault.allNotes();
    final years = summaryYears(all);
    final year =
        _year ??
        widget.year ??
        (years.isEmpty ? episodeClock().year : years.first);
    final groups = summaryGroupsIn(all, year);
    final group = groups.contains(_group) ? _group : null;
    final s = yearSummary(all, year, group: group);
    final read = group != null && _readGroups.contains(group);
    final what = group == null ? '' : ' · ${group.toLowerCase()}';
    void open(String label, List<Node> list) => openPicked(
      context,
      '$label в $year$what',
      [for (final n in list) n.id],
    );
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
          if (groups.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    key: const Key('yearGroup_all'),
                    label: const Text('Всё'),
                    selected: group == null,
                    onSelected: (_) => setState(() => _group = null),
                  ),
                  for (final g in groups)
                    ChoiceChip(
                      key: Key('yearGroup_$g'),
                      label: Text(g),
                      selected: group == g,
                      onSelected: (_) => setState(() => _group = g),
                    ),
                ],
              ),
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
                _tile(read ? 'Глав' : 'Серий', '${s.episodes}', 'yearEpisodes'),
                if (!read) _tile('Часов ≈', '${s.hours}', 'yearHours'),
                _tile(
                  read ? 'Дней с чтением' : 'Дней с сериями',
                  '${s.days.length}',
                  'yearDays',
                ),
                _tile(
                  read ? 'Дочитано' : 'Досмотрено',
                  '${s.finished.length}',
                  'yearFinished',
                  () => open(read ? 'Дочитано' : 'Досмотрено', s.finished),
                ),
                _tile(
                  read ? 'Перечитано' : 'Пересмотрено',
                  '${s.rewatched.length}',
                  'yearRewatched',
                  () => open(read ? 'Перечитано' : 'Пересмотрено', s.rewatched),
                ),
                _tile(
                  'Начато',
                  '${s.started.length}',
                  'yearStarted',
                  () => open('Начато', s.started),
                ),
                _tile(
                  'Тайтлов',
                  '${s.touched.length}',
                  'yearTouched',
                  () => open('Всё', s.touched.toList()),
                ),
              ],
            ),
            if (s.busiestDay.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'Рекорд — ${s.busiestCount} '
                  '${read ? _chapters(s.busiestCount) : _eps(s.busiestCount)} за день, '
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
              for (final n in s.best) _row(context, n, '★ ${n.shownRating}'),
            ],
            if (s.finished.isNotEmpty) ...[
              _header(read ? 'Дочитал' : 'Досмотрел'),
              for (final n in s.finished) _row(context, n, ''),
            ],
            if (s.rewatched.isNotEmpty) ...[
              _header(read ? 'Перечитал' : 'Пересмотрел'),
              for (final n in s.rewatched)
                _row(context, n, timesLabel(n.timesWatched)),
            ],
          ],
        ],
      ),
    );
  }

  static const _readGroups = {'Манга', 'Книги', 'Фанфики'};

  static String _chapters(int n) {
    final d = n % 10, h = n % 100;
    if (d == 1 && h != 11) return 'глава';
    if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return 'главы';
    return 'глав';
  }

  static String _eps(int n) {
    final d = n % 10, h = n % 100;
    if (d == 1 && h != 11) return 'серия';
    if (d >= 2 && d <= 4 && (h < 12 || h > 14)) return 'серии';
    return 'серий';
  }

  /// A number; with [onTap] (and something to show) it opens the list.
  Widget _tile(String label, String value, String key, [VoidCallback? onTap]) {
    final tap = value != '0' ? onTap : null;
    return Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key(key),
        borderRadius: BorderRadius.circular(10),
        onTap: tap,
        child: Container(
          width: 110,
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (tap != null)
                    Icon(Icons.chevron_right, size: 18, color: NColors.textDim),
                ],
              ),
              Text(
                label,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
