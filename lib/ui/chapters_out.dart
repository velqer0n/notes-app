/// Asks MangaUpdates how many chapters are out, and a word by hand.
library;

import 'package:material_ui/material_ui.dart';

import '../data/chapters_out.dart';
import '../data/episodes.dart' show refreshDone;
import '../data/models.dart';
import '../data/templates.dart' show progressOf, setProgressTotal;
import '../services/platform_services.dart';
import 'dialogs/dialogs.dart';
import 'app_scope.dart';

/// Null = not known there either. Throws when there is no way to it.
Future<ChaptersOut?> findChaptersOut(
  PlatformServices s,
  List<String> names, {
  int year = 0,
}) async {
  final tidy = {
    for (final n in names)
      if (n.trim().isNotEmpty) n.trim(),
  }.toList();
  // Known there by Latin letters first.
  tidy.sort((a, b) {
    int cyr(String s) => RegExp('[А-Яа-яЁё]').hasMatch(s) ? 1 : 0;
    return cyr(a) - cyr(b);
  });
  for (final n in tidy.take(3)) {
    final hit = sameSeries(
      parseSeriesSearch(
        await s.postJson('$mangaUpdates/series/search', {
          'search': n,
          'perpage': 15,
        }),
      ),
      tidy,
      year: year,
    );
    if (hit == null) continue;
    final out = parseChaptersOut(
      await s.fetchJson('$mangaUpdates/series/${hit.id}'),
    );
    if (out != null) return out;
  }
  return null;
}

/// What was found goes into [n]: the whole count of a finished title, else
/// how many are out by now.
void keepChaptersOut(Node n, ChaptersOut out, DateTime now) {
  if (out.all && progressOf(n).total == 0) {
    setProgressTotal(n, out.count);
    setChaptersOut(n, 0);
    refreshDone(n);
  } else {
    setChaptersOut(n, out.count, by: 'MangaUpdates', at: now);
  }
}

List<String> namesOf(Node n) => [
  n.title,
  for (final a in (n.data['aliases'] as List?) ?? const []) '$a',
];

/// «Узнать в интернете» from the title itself. True = something has changed.
Future<bool> learnChaptersOut(BuildContext context, Node n) async {
  final v = context.vault, s = context.services;
  try {
    final out = await findChaptersOut(
      s,
      namesOf(n),
      year: int.tryParse(n.str('year')) ?? 0,
    );
    if (!context.mounted) return false;
    if (out == null) {
      showSnack(context, 'Там этого тайтла нет. Число можно вписать самому');
      return false;
    }
    keepChaptersOut(n, out, v.clock());
    await v.save(n);
    if (context.mounted) {
      showSnack(
        context,
        out.all ? 'Всего глав: ${out.count}' : 'Вышло глав: ${out.count}',
      );
    }
    return true;
  } catch (_) {
    if (context.mounted) {
      showSnack(context, 'Не удалось узнать — проверьте интернет');
    }
    return false;
  }
}

/// How many are out, by hand.
Future<bool> typeChaptersOut(BuildContext context, Node n) async {
  final v = context.vault;
  final now = chaptersOut(n);
  final t = await promptText(
    context,
    'Сколько глав вышло',
    initial: now > 0 ? '$now' : '',
    check: (x) =>
        x.trim().isEmpty || RegExp(r"^[1-9][0-9]{0,3}$").hasMatch(x.trim())
        ? null
        : 'Нужно число',
  );
  if (t == null) return false;
  setChaptersOut(n, int.tryParse(t.trim()) ?? 0, at: v.clock());
  await v.save(n);
  return true;
}
