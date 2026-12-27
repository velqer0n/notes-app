import 'package:material_ui/material_ui.dart';

import '../../core/natural_sort.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../../data/vault.dart' show VaultException;
import '../app_scope.dart';
import '../navigation.dart' show undoToast;
import '../theme.dart';
import '../widgets/title_picker.dart';
import '../widgets/universe_hub.dart';
import 'dialogs.dart';

bool _hasSource(Node n) =>
    n.template?.fields.any((f) => f.key == 'sourceId') ?? false;

/// "Во вселенную" for selected cards: moves them into a universe folder and
/// links those without a title to one of its titles; or only sets the title.
Future<void> toUniverse(BuildContext context, List<String> ids) async {
  final vault = context.vault;
  final nodes = [for (final id in ids) ?vault.get(id)];
  if (nodes.isEmpty) return;
  final universes =
      vault.all.where((n) => n.isUniverse && !n.isTrashed).toList()
        ..sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
  final r = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('Куда поместить ${nodes.length} шт.?')),
            if (universes.isEmpty)
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Вселенных пока нет'),
                subtitle: Text(
                  'Папку можно сделать вселенной в её меню: «Сделать вселенной»',
                ),
              ),
            for (final u in universes)
              ListTile(
                key: Key('toUniverse_${u.displayTitle}'),
                leading: const Icon(Icons.public, color: NColors.yellow),
                title: Text(u.displayTitle),
                onTap: () => Navigator.pop(c, u),
              ),
            const Divider(),
            ListTile(
              key: const Key('toTitleOnly'),
              leading: const Icon(Icons.link),
              title: const Text('Только привязать к тайтлу…'),
              subtitle: const Text('«Откуда» для всех выбранных, без переноса'),
              onTap: () => Navigator.pop(c, 'title'),
            ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return;
  final saved = vault.remember([for (final n in nodes) n.id]);
  if (r == 'title') {
    final linkable = nodes.where(_hasSource).toList();
    if (linkable.isEmpty) {
      showSnack(context, 'У выбранных нет поля «Откуда»');
      return;
    }
    final t = await showDialog<Node>(
      context: context,
      builder: (_) => TitlePickerDialog(vault: vault, near: linkable.first),
    );
    if (t == null || !context.mounted) return;
    for (final n in linkable) {
      if (n.id == t.id) continue;
      n.data['sourceId'] = t.id;
      await vault.save(n);
    }
    if (context.mounted) {
      undoToast(context, '«${t.displayTitle}»: ${linkable.length} шт.', saved);
    }
    return;
  }
  final u = r as Node;
  try {
    await vault.move([
      for (final n in nodes)
        if (n.id != u.id) n.id,
    ], u.id);
  } on VaultException catch (e) {
    if (context.mounted) showSnack(context, e.message);
    return;
  }
  // Those without a title get one of the universe's.
  final titles = [for (final g in universeTitles(vault, u)) ...g.$2];
  final lonely = [
    for (final n in nodes)
      if (_hasSource(n) && vault.get(n.str('sourceId')) == null) n,
  ];
  if (titles.isNotEmpty && lonely.isNotEmpty && context.mounted) {
    final t = titles.length == 1
        ? titles.first
        : await showModalBottomSheet<Node>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (c) => SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      title: Text('Откуда они? (${lonely.length} без тайтла)'),
                    ),
                    for (final t in titles)
                      ListTile(
                        key: Key('toUniverseTitle_${t.id}'),
                        leading: const Icon(Icons.bookmark),
                        title: Text(t.displayTitle),
                        subtitle: Text(
                          [
                            t.str('kind'),
                            t.str('year'),
                          ].where((x) => x.isNotEmpty).join(' · '),
                        ),
                        onTap: () => Navigator.pop(c, t),
                      ),
                    ListTile(
                      key: const Key('toUniverseNoTitle'),
                      leading: const Icon(Icons.close),
                      title: const Text('Не привязывать'),
                      onTap: () => Navigator.pop(c),
                    ),
                  ],
                ),
              ),
            ),
          );
    if (t != null) {
      for (final n in lonely) {
        n.data['sourceId'] = t.id;
        await vault.save(n);
      }
    }
  }
  if (context.mounted) {
    undoToast(context, 'Во вселенной «${u.displayTitle}»', saved);
  }
}
