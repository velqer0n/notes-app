/// All chapters of a comic looked through: where pages do not open or are
/// poorer than the rest.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_fix.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';
import 'better_pages_screen.dart' show pagesWord;
import 'pages_screen.dart';

Future<void> checkComic(BuildContext context, Node n) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => ComicCheckScreen(nodeId: n.id)),
);

class ComicCheckScreen extends StatefulWidget {
  final String nodeId;
  const ComicCheckScreen({super.key, required this.nodeId});

  @override
  State<ComicCheckScreen> createState() => _ComicCheckScreenState();
}

class _ComicCheckScreenState extends State<ComicCheckScreen> {
  late final Vault _vault;
  bool _started = false, _all = false, _held = false, _running = false;
  String _now = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _vault = context.vault;
    unawaited(_run());
  }

  List<Chapter> get _chapters {
    final n = _vault.isDisposed ? null : _vault.get(widget.nodeId);
    return [
      for (final c in n == null ? const <Chapter>[] : chaptersOf(n))
        if (!c.away) c,
    ];
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    while (mounted && !_held) {
      final c = _chapters.where((c) => pagesSeen(c) == null).firstOrNull;
      if (c == null) break;
      final facts = <PageFacts>[];
      try {
        final z = await PageZip.open(sealed(_vault, c.att));
        final l = z.pages();
        for (final (i, e) in l.indexed) {
          if (!mounted || _held || _vault.isDisposed) break;
          if (i % 5 == 0) {
            setState(() => _now = '${c.label}: ${i + 1} из ${l.length}');
          }
          facts.add(await lookAtPage(PageSource.of(z, e)));
        }
        if (!mounted || _held || _vault.isDisposed) break;
      } catch (_) {
        // No pages to be seen: said so in its line.
        if (!mounted || _vault.isDisposed) break;
        facts.clear();
      }
      rememberPages(c, facts);
      setState(() {});
    }
    _running = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final list = _chapters;
    final seen = {for (final c in list) c.id: ?pagesSeen(c)};
    // Strips are cut to another width than pages, and are not judged by them.
    int wide(bool strip) => PageNorm.of([
      for (final c in list)
        if (c.strip == strip) ...?seen[c.id],
    ]).width;
    final least = {
      for (final s in const [true, false]) s: wide(s),
    };
    final rows = <(Chapter, int, int, int)>[];
    var broken = 0, poor = 0;
    for (final c in list) {
      final l = seen[c.id];
      if (l == null) continue;
      final norm = PageNorm.of(l, least: least[c.strip]!);
      final b = l.where((f) => f.broken).length;
      final w = l.where((f) => norm.poor(f).isNotEmpty).length;
      broken += b;
      poor += w;
      if (_all || b > 0 || w > 0 || l.isEmpty) rows.add((c, b, w, l.length));
    }
    final left = list.length - seen.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Проверка страниц')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (left > 0) ...[
                  LinearProgressIndicator(
                    value: list.isEmpty ? 0 : seen.length / list.length,
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Глав проверено: ${seen.length} из ${list.length}'
                          '${_held || _now.isEmpty ? '' : '\n$_now'}',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                      TextButton(
                        key: const Key('checkHold'),
                        onPressed: () {
                          setState(() => _held = !_held);
                          if (!_held) unawaited(_run());
                        },
                        child: Text(_held ? 'ДАЛЬШЕ' : 'ПАУЗА'),
                      ),
                    ],
                  ),
                  Text(
                    'Можно выйти: что проверено, помнится, пока приложение '
                    'открыто.',
                    style: TextStyle(color: NColors.textDim, fontSize: 12),
                  ),
                ] else
                  Text(
                    key: const Key('checkSum'),
                    broken + poor == 0 && rows.every((r) => r.$4 > 0)
                        ? 'Все страницы открываются, слабых нет'
                        : [
                            if (broken > 0)
                              'не открываются или обрезаны: $broken',
                            if (poor > 0) 'хуже остальных: $poor',
                            if (rows.any((r) => r.$4 == 0))
                              'есть главы с испорченным файлом',
                          ].join(', '),
                  ),
              ],
            ),
          ),
          SwitchListTile(
            key: const Key('checkAll'),
            dense: true,
            title: const Text('Показать и главы без замечаний'),
            value: _all,
            onChanged: (v) => setState(() => _all = v),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final (c, b, w, all) = rows[i];
                final bad = b > 0 || all == 0;
                return ListTile(
                  key: Key('check_${c.id}'),
                  leading: Icon(
                    bad
                        ? Icons.broken_image_outlined
                        : w > 0
                        ? Icons.blur_on
                        : Icons.check,
                    color: bad ? NColors.danger : NColors.textDim,
                  ),
                  title: Text(
                    c.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    all == 0
                        ? 'файл главы испорчен'
                        : [
                            if (b > 0) 'битых: $b',
                            if (w > 0)
                              w == all
                                  ? 'вся глава хуже остальных'
                                  : 'хуже: $w',
                            'всего ${pagesWord(all)}',
                          ].join(' · '),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await openPages(
                      context,
                      _vault.get(widget.nodeId)!,
                      c,
                      least: least[c.strip]!,
                    );
                    if (!mounted) return;
                    setState(() {});
                    unawaited(_run());
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
