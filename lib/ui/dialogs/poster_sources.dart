import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/tmdb.dart';
import 'dialogs.dart' show promptText, showSnack;

import '../../data/settings.dart';
import '../app_scope.dart';

/// "Shikimori → Kitsu → AniList", the ones that are on (TMDB only with
/// a key).
String posterSourcesLabel(AppSettings s) => s.posterSources
    .where((p) => p != PosterSource.tmdb || s.tmdbKey.isNotEmpty)
    .map((p) => p.label)
    .join(' → ');

/// «Ключ TMDB»: the user's own key, checked with TMDB before it is kept.
Future<void> pickTmdbKey(BuildContext context) async {
  final app = context.app;
  final services = context.services;
  final got = await promptText(
    context,
    'Ключ TMDB',
    initial: app.vault.settings.tmdbKey,
    hint: 'Ключ API — 32 знака',
  );
  if (got == null || !context.mounted) return;
  final key = got.trim();
  final bad = tmdbKeyProblem(key);
  if (bad != null) {
    showSnack(context, bad);
    return;
  }
  var note = key.isEmpty ? 'Ключ TMDB убран' : 'Ключ TMDB подошёл';
  if (key.isNotEmpty) {
    try {
      await services.fetchJson(tmdbCheckUrl(key));
    } on HttpException catch (e) {
      if ('$e'.contains('401')) {
        if (context.mounted) showSnack(context, 'TMDB не принял этот ключ');
        return;
      }
      note = 'Ключ сохранён, но TMDB ответил ошибкой: ${e.message}';
    } catch (e) {
      note = 'Ключ сохранён, но TMDB сейчас не отвечает — проверю позже';
    }
  }
  await app.updateSettings(app.vault.settings.copyWith(tmdbKey: key));
  if (context.mounted) showSnack(context, note);
}

/// «Откуда постеры»: which sources are on and in what order they are tried.
Future<void> pickPosterSources(BuildContext context) async {
  final app = context.app;
  final s = app.vault.settings;
  final got = await showDialog<(List<PosterSource>, Set<PosterSource>)>(
    context: context,
    builder: (c) => _PosterSources(order: s.posterOrder, off: s.posterOff),
  );
  if (got == null) return;
  await app.updateSettings(
    app.vault.settings.copyWith(posterOrder: got.$1, posterOff: got.$2),
  );
}

class _PosterSources extends StatefulWidget {
  const _PosterSources({required this.order, required this.off});
  final List<PosterSource> order;
  final Set<PosterSource> off;

  @override
  State<_PosterSources> createState() => _PosterSourcesState();
}

class _PosterSourcesState extends State<_PosterSources> {
  late final order = List.of(widget.order);
  late final off = Set.of(widget.off);

  static const _about = {
    PosterSource.shiki: 'до 700 px, с логотипом',
    PosterSource.kitsu: '550 × 780',
    PosterSource.anilist: '460 × 650, без логотипа',
    PosterSource.tmdb:
        '780 × 1170; фильмы и сезоны, без рекламы и мелких допов',
  };

  @override
  Widget build(BuildContext context) {
    // Sources that work (TMDB only with a key): the last one stays on.
    final on = order
        .where((p) => !off.contains(p))
        .where((p) => p != PosterSource.tmdb || tmdbKey.isNotEmpty)
        .length;
    return AlertDialog(
      key: const Key('posterSources'),
      title: const Text('Откуда постеры'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      // Scrolls itself when the screen is short or the text large.
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 320,
          minWidth: 320,
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ReorderableListView(
                shrinkWrap: true,
                header: const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Сверху вниз: не пришёл за 5 с — берётся следующий. '
                    'Перетащите, чтобы поменять порядок. Включён один — '
                    'запасного нет',
                  ),
                ),
                buildDefaultDragHandles: false,
                onReorderItem: (a, b) =>
                    setState(() => order.insert(b, order.removeAt(a))),
                children: [
                  for (final (i, p) in order.indexed)
                    CheckboxListTile(
                      key: Key('poster_${p.name}'),
                      controlAffinity: ListTileControlAffinity.leading,
                      value: !off.contains(p),
                      // The last one on stays on.
                      onChanged:
                          !off.contains(p) &&
                              on == 1 &&
                              (p != PosterSource.tmdb || tmdbKey.isNotEmpty)
                          ? null
                          : (v) => setState(
                              () => v == true ? off.remove(p) : off.add(p),
                            ),
                      title: Text(p.label),
                      subtitle: Text(
                        p == PosterSource.tmdb && tmdbKey.isEmpty
                            ? 'Нужен свой ключ: «Ключ TMDB» ниже в настройках'
                            : _about[p]!,
                      ),
                      secondary: ReorderableDragStartListener(
                        index: i,
                        child: const Icon(Icons.drag_handle),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() {
            order
              ..clear()
              ..addAll(PosterSource.values);
            off.clear();
          }),
          child: const Text('Как было'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        TextButton(
          key: const Key('posterSourcesSave'),
          onPressed: () => Navigator.pop(context, (order, off)),
          child: const Text('Готово'),
        ),
      ],
    );
  }
}
