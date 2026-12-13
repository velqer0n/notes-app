import 'package:material_ui/material_ui.dart';

import '../../data/stats.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import 'year_screen.dart';

/// "Статистика": what was watched/read/played, ratings, favourite genres.
class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(title: const Text('Статистика')),
      // Rebuilt when a note opened from here is edited.
      body: ListenableBuilder(
        listenable: vault,
        builder: (context, _) => _body(context, computeStats(vault)),
      ),
    );
  }

  Widget _body(BuildContext context, Stats s) => ListView(
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 32),
    children: [
      if (s.titles > 0)
        Card(
          color: NColors.panel,
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            key: const Key('yearSummary'),
            leading: const Icon(Icons.auto_awesome),
            title: const Text('Итоги года'),
            subtitle: const Text('Сколько серий, лучшее, по месяцам'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const YearScreen()),
            ),
          ),
        ),
      // Headline numbers are tiles, not charts.
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _Tile('Тайтлов', s.titles),
          _Tile('Персонажей', s.characters),
          _Tile('Организаций', s.groups),
          _Tile('Связей', s.relations),
          _Tile('Серий / глав', s.episodes),
          _Tile('Часов в играх', s.gameHours),
          _Tile('Рецептов', s.recipes),
          _Tile('Топов', s.tops),
          _Tile('Учёток', s.accounts),
          _Tile('Людей', s.people),
          _Tile('Всего записей', s.notes),
        ],
      ),
      if (s.byKind.isNotEmpty)
        _Bars(title: 'Тайтлы по типам', rows: _sorted(s.byKind)),
      if (s.byStatus.isNotEmpty)
        _Bars(title: 'По статусу', rows: _sorted(s.byStatus)),
      if (s.genres.isNotEmpty)
        _Bars(
          title: 'Любимые жанры',
          rows: [
            for (final e in s.genres.take(10))
              (e.key, e.value.toDouble(), '${e.value}'),
          ],
        ),
      if (s.avgRating.isNotEmpty)
        _Bars(
          title: 'Средняя оценка',
          max: 10,
          rows: [
            for (final e
                in (s.avgRating.entries.toList()
                  ..sort((a, b) => b.value.compareTo(a.value))))
              (e.key, e.value, e.value.toStringAsFixed(1)),
          ],
        ),
      if (s.ratingSpread.isNotEmpty)
        _Bars(
          title: 'Сколько каких оценок',
          rows: [
            for (var r = 10; r >= 1; r--)
              if (s.ratingSpread[r] != null)
                ('★ $r', s.ratingSpread[r]!.toDouble(), '${s.ratingSpread[r]}'),
          ],
        ),
      if (s.best.isNotEmpty) ...[
        const _Header('Лучшее по оценке'),
        for (final n in s.best)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            title: Text(n.displayTitle),
            subtitle: Text(ratingGroup(n)),
            trailing: Text(
              '★ ${n.rating}',
              style: const TextStyle(color: NColors.yellow, fontSize: 16),
            ),
            onTap: () => openNode(context, n),
          ),
      ],
      if (s.titles == 0)
        Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Добавьте аниме, фильмы, книги или игры через ＋ — '
            'здесь появятся жанры, оценки и прогресс.',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
        ),
    ],
  );

  static List<(String, double, String)> _sorted(Map<String, int> m) {
    final l = m.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final e in l) (e.key, e.value.toDouble(), '${e.value}')];
  }
}

class _Tile extends StatelessWidget {
  final String label;
  final int value;
  const _Tile(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 108,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
          ),
          Text(label, style: TextStyle(fontSize: 12, color: NColors.textDim)),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
    child: Text(text, style: const TextStyle(fontSize: 16)),
  );
}

/// One series of horizontal bars: label, thin bar, value in text colour.
class _Bars extends StatelessWidget {
  final String title;
  final List<(String, double, String)> rows;
  final double? max;
  const _Bars({required this.title, required this.rows, this.max});

  @override
  Widget build(BuildContext context) {
    final top =
        max ?? rows.map((r) => r.$2).fold<double>(0, (a, b) => a > b ? a : b);
    final accent = context.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(title),
        for (final (label, v, text) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 110,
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
                        width: top <= 0
                            ? 0
                            : (box.maxWidth * (v / top)).clamp(
                                2.0,
                                box.maxWidth,
                              ),
                        decoration: BoxDecoration(
                          color: accent,
                          // Rounded at the data end, square at the baseline.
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
                    text,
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
}
