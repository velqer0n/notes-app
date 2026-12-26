import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart';
import '../../data/episodes.dart';
import '../../data/events.dart';
import '../../data/models.dart';
import '../../data/profile.dart';
import '../../data/templates.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/note_multi_picker.dart';
import '../widgets/quiet_builder.dart';

/// "Сравнить с…": picks up to three more notes of the same kind and opens
/// the comparison.
Future<void> compareWith(BuildContext context, Node node) async {
  final vault = context.vault;
  final picked = await pickNotes(
    context,
    vault,
    exclude: node.id,
    kind: node.template?.id == 'character'
        ? PickKind.characters
        : node.template?.id == 'title'
        ? PickKind.titles
        : PickKind.all,
    near: node,
  );
  if (picked == null || picked.isEmpty || !context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) =>
          CompareScreen(ids: [node.id, for (final n in picked.take(3)) n.id]),
    ),
  );
}

/// One row: label and a value per note; [score] (bigger = better) marks
/// the best one.
class CompareRow {
  final String label;
  final List<String> values;
  final List<double?> score;
  const CompareRow(this.label, this.values, [this.score = const []]);

  int? get best {
    if (score.length < 2) return null;
    int? b;
    for (var i = 0; i < score.length; i++) {
      final s = score[i];
      if (s == null) continue;
      if (b == null || s > score[b]!) b = i;
    }
    if (b == null) return null;
    // A tie is no winner.
    final top = score[b];
    if (score.where((s) => s == top).length > 1) return null;
    return b;
  }
}

/// The rows to compare [nodes] by: ratings, fields, battles, forms…
List<CompareRow> compareRows(Vault v, List<Node> nodes) {
  final s = v.settings;
  final rows = <CompareRow>[];
  String fmt(double x) =>
      x == 0 ? '—' : x.toStringAsFixed(x == x.roundToDouble() ? 0 : 1);
  final personal = [for (final n in nodes) scoreOf(n, ScoreKind.personal, s)];
  if (personal.any((x) => x > 0)) {
    rows.add(
      CompareRow('Оценка', [for (final x in personal) fmt(x)], personal),
    );
  }
  final crit = [for (final n in nodes) criteriaScore(n, s)];
  if (crit.any((x) => x > 0)) {
    rows.add(CompareRow('По критериям', [for (final x in crit) fmt(x)], crit));
  }
  // Template fields, in the first note's order.
  final seen = <String>{};
  for (final n in nodes) {
    for (final f in n.template?.fields ?? const <TemplateField>[]) {
      if (f.key == 'rating' || !seen.add(f.key)) continue;
      String val(Node x) {
        final raw = x.data[f.key];
        if (raw == null) return '';
        return switch (f.kind) {
          FieldKind.link => v.get('$raw')?.displayTitle ?? '',
          FieldKind.tags => raw is List ? raw.join(', ') : '$raw',
          FieldKind.text ||
          FieldKind.number ||
          FieldKind.choice ||
          FieldKind.date => '$raw',
          _ => '',
        };
      }

      final vals = [for (final x in nodes) val(x)];
      if (vals.every((x) => x.isEmpty)) continue;
      final nums = f.kind == FieldKind.number
          ? [for (final x in vals) double.tryParse(x.replaceAll(',', '.'))]
          : const <double?>[];
      rows.add(
        CompareRow(f.label, [for (final x in vals) x.isEmpty ? '—' : x], nums),
      );
    }
  }
  // "Анкета" of characters: height, weight… side by side.
  final keys = <String>{
    for (final n in nodes)
      for (final e in n.profile) e.key,
  };
  for (final k in keys) {
    rows.add(
      CompareRow(k, [
        for (final n in nodes)
          n.profileValue(k).isEmpty ? '—' : n.profileValue(k),
      ]),
    );
  }
  // Progress of titles.
  if (nodes.any((n) => n.template?.id == 'title')) {
    final p = [for (final n in nodes) progressOf(n)];
    if (p.any((x) => x.done > 0 || x.total > 0)) {
      rows.add(
        CompareRow('Прогресс', [
          for (final x in p)
            x.total > 0
                ? '${x.done} / ${x.total}'
                : (x.done > 0 ? '${x.done}' : '—'),
        ]),
      );
    }
    final ep = [for (final n in nodes) episodeStats(n)];
    if (ep.any((e) => e.rated > 0)) {
      rows.add(
        CompareRow(
          'Средняя по сериям',
          [for (final e in ep) e.rated == 0 ? '—' : e.avg.toStringAsFixed(1)],
          [for (final e in ep) e.rated == 0 ? null : e.avg],
        ),
      );
    }
  }
  // Battles and power of characters.
  if (nodes.any((n) => n.template?.id == 'character')) {
    final rec = [for (final n in nodes) battleRecord(v, n)];
    if (rec.any((r) => r.battles > 0)) {
      rows.add(
        CompareRow(
          'Победы – поражения',
          [for (final r in rec) r.battles == 0 ? '—' : '${r.wins}–${r.losses}'],
          [for (final r in rec) r.battles == 0 ? null : r.winRate],
        ),
      );
      rows.add(
        CompareRow(
          'Боёв',
          [for (final r in rec) '${r.battles}'],
          [for (final r in rec) r.battles.toDouble()],
        ),
      );
    }
    final peak = [for (final n in nodes) n.peakLevel];
    if (peak.any((x) => x > 0)) {
      rows.add(
        CompareRow(
          'Пик силы',
          [for (final x in peak) x == 0 ? '—' : '$x / 10'],
          [for (final x in peak) x == 0 ? null : x.toDouble()],
        ),
      );
    }
    final forms = [for (final n in nodes) n.forms];
    if (forms.any((f) => f.isNotEmpty)) {
      rows.add(
        CompareRow('Формы', [
          for (final f in forms)
            f.isEmpty ? '—' : f.map((x) => x.name).join(' → '),
        ]),
      );
    }
  }
  final rels = [for (final n in nodes) v.relationsOf(n).length];
  if (rels.any((x) => x > 0)) {
    rows.add(CompareRow('Связей', [for (final x in rels) '$x']));
  }
  return rows;
}

class CompareScreen extends StatelessWidget {
  final List<String> ids;
  const CompareScreen({super.key, required this.ids});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return Scaffold(
      appBar: AppBar(title: const Text('Сравнение')),
      body: QuietBuilder(
        listenable: vault,
        builder: (context, _) {
          final nodes = [for (final id in ids) ?vault.get(id)];
          final rows = compareRows(vault, nodes);
          final wins = List.filled(nodes.length, 0);
          for (final r in rows) {
            final b = r.best;
            if (b != null) wins[b]++;
          }
          const labelW = 104.0;
          final colW =
              ((MediaQuery.sizeOf(context).width - labelW - 16) / nodes.length)
                  .clamp(96.0, 220.0);
          final accent = context.accent;
          return SingleChildScrollView(
            key: const Key('compareTable'),
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 32),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const SizedBox(width: labelW),
                      for (final (i, n) in nodes.indexed)
                        SizedBox(
                          width: colW,
                          child: InkWell(
                            key: Key('cmp_${n.id}'),
                            onTap: () => openNode(context, n),
                            child: Column(
                              children: [
                                CoverIcon(node: n, vault: vault, size: 64),
                                const SizedBox(height: 4),
                                Text(
                                  n.displayTitle,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (wins[i] > 0)
                                  Text(
                                    'лучше в ${wins[i]}',
                                    key: Key('cmpWins_$i'),
                                    style: TextStyle(
                                      color: accent,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final (k, r) in rows.indexed)
                    Container(
                      color: k.isEven ? NColors.panel : null,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: labelW,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(
                                r.label,
                                style: TextStyle(
                                  color: NColors.textDim,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ),
                          for (final (i, val) in r.values.indexed)
                            SizedBox(
                              width: colW,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (r.best == i)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 3,
                                        ),
                                        child: Icon(
                                          Icons.emoji_events,
                                          size: 14,
                                          color: accent,
                                        ),
                                      ),
                                    Flexible(
                                      child: Text(
                                        val,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontWeight: r.best == i
                                              ? FontWeight.w700
                                              : null,
                                          color: r.best == i ? accent : null,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
