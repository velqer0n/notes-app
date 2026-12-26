import 'package:material_ui/material_ui.dart';

import '../../data/criteria.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/quiet_builder.dart';

/// Which criteria each kind of note is rated by: waifus, villains, anime…
class CriteriaSettingsScreen extends StatelessWidget {
  const CriteriaSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final s = vault.settings;
        return Scaffold(
          appBar: AppBar(title: const Text('Критерии оценок')),
          body: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Набор выбирается сам: по метке «Вайфу», роли персонажа '
                  'или типу тайтла. В карточке его можно сменить вручную.',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              for (final set in criteriaSets)
                ListTile(
                  key: Key('critEdit_${set.id}'),
                  title: Text(
                    s.criteriaSets.containsKey(set.id)
                        ? '${set.name} · изменён'
                        : set.name,
                  ),
                  subtitle: Text(
                    '${set.who}\n${setItems(set.id, s).join(', ')}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => _SetEditor(set: set),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SetEditor extends StatelessWidget {
  final CriteriaSet set;
  const _SetEditor({required this.set});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final vault = context.vault;
    Future<void> save(List<String>? items) {
      final m = {...vault.settings.criteriaSets};
      if (items == null) {
        m.remove(set.id);
      } else {
        m[set.id] = items;
      }
      return app.updateSettings(vault.settings.copyWith(criteriaSets: m));
    }

    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final items = setItems(set.id, vault.settings);
        final changed = vault.settings.criteriaSets.containsKey(set.id);
        return Scaffold(
          appBar: AppBar(
            title: Text(set.name),
            actions: [
              if (changed)
                TextButton(
                  key: const Key('critSetReset'),
                  onPressed: () => save(null),
                  child: const Text('Как было'),
                ),
            ],
          ),
          body: ReorderableListView(
            buildDefaultDragHandles: false,
            header: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Для: ${set.who}. Нажмите, чтобы переименовать, '
                'перетащите за ≡, чтобы поменять порядок. Уже поставленные '
                'оценки не теряются.',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ),
            footer: Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const Key('critItemAdd'),
                  icon: const Icon(Icons.add),
                  label: const Text('Добавить критерий'),
                  onPressed: () async {
                    final t = (await promptText(
                      context,
                      'Что оценивать?',
                    ))?.trim();
                    if (t == null || t.isEmpty || items.contains(t)) return;
                    await save([...items, t]);
                  },
                ),
              ),
            ),
            onReorderItem: (a, b) {
              final l = [...items];
              l.insert(b, l.removeAt(a));
              save(l);
            },
            children: [
              for (final (i, c) in items.indexed)
                ListTile(
                  key: Key('critItem_$c'),
                  leading: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle),
                  ),
                  title: Text(c),
                  onTap: () async {
                    final t = (await promptText(
                      context,
                      'Переименовать',
                      initial: c,
                    ))?.trim();
                    if (t == null || t.isEmpty || items.contains(t)) return;
                    await save([...items]..[i] = t);
                  },
                  trailing: IconButton(
                    key: Key('critItemDel_$c'),
                    tooltip: 'Убрать',
                    icon: const Icon(Icons.close),
                    onPressed: () => save([...items]..removeAt(i)),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
