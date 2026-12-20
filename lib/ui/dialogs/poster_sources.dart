import 'package:material_ui/material_ui.dart';

import '../../data/settings.dart';
import '../app_scope.dart';

/// "Shikimori → Kitsu → AniList", the ones that are on.
String posterSourcesLabel(AppSettings s) =>
    s.posterSources.map((p) => p.label).join(' → ');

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
  };

  @override
  Widget build(BuildContext context) {
    final on = order.where((p) => !off.contains(p)).length;
    return AlertDialog(
      key: const Key('posterSources'),
      title: const Text('Откуда постеры'),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                'Сверху вниз: не пришёл за 5 с — берётся следующий. '
                'Перетащите, чтобы поменять порядок. Включён один — '
                'запасного нет',
              ),
            ),
            const SizedBox(height: 8),
            ReorderableListView(
              shrinkWrap: true,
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
                    onChanged: !off.contains(p) && on == 1
                        ? null
                        : (v) => setState(
                            () => v == true ? off.remove(p) : off.add(p),
                          ),
                    title: Text(p.label),
                    subtitle: Text(_about[p]!),
                    secondary: ReorderableDragStartListener(
                      index: i,
                      child: const Icon(Icons.drag_handle),
                    ),
                  ),
              ],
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
