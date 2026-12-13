import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import '../widgets/node_grid.dart';

class TrashScreen extends StatelessWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final items = vault.trashed();
        final asList = vault.settings.trashList;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Корзина'),
            actions: [
              if (items.isNotEmpty)
                IconButton(
                  key: const Key('trashView'),
                  tooltip: asList ? 'Сеткой' : 'Списком',
                  icon: Icon(asList ? Icons.grid_view : Icons.view_list),
                  onPressed: () => vault.saveSettings(
                    vault.settings.copyWith(trashList: !asList),
                  ),
                ),
              if (items.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    if (await confirm(
                      context,
                      'Очистить корзину?',
                      message: 'Всё будет удалено навсегда, вместе с фото и файлами.',
                      ok: 'УДАЛИТЬ',
                      danger: true,
                    )) {
                      await vault.emptyTrash();
                    }
                  },
                  child: const Text('ОЧИСТИТЬ'),
                ),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Text(
                    'Корзина пуста.\nУдалённое хранится ${vault.settings.trashDays} дней.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: NColors.textDim),
                  ),
                )
              : !asList
              ? NodeGrid(
                  nodes: items,
                  onTap: (n) => _actions(context, n),
                  onLongPress: (n) => _actions(context, n),
                )
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (c, i) {
                    final n = items[i];
                    final inside = n.isFolder ? vault.childCount(n.id) : 0;
                    return ListTile(
                      leading: SizedBox(
                        width: 40,
                        child: ItemIcon(node: n, size: 34),
                      ),
                      title: Text(n.displayTitle),
                      subtitle: Text(
                        [
                          'Удалено ${DateFormat('d MMM yyyy, HH:mm', 'ru').format(n.deletedAt!)}',
                          if (inside > 0) 'внутри: $inside',
                        ].join(' · '),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Восстановить',
                            icon: const Icon(Icons.restore, color: NColors.ok),
                            onPressed: () async {
                              await vault.restore(n.id);
                              if (context.mounted) {
                                showSnack(context, 'Восстановлено');
                              }
                            },
                          ),
                          IconButton(
                            tooltip: 'Удалить навсегда',
                            icon: const Icon(
                              Icons.delete_forever,
                              color: NColors.danger,
                            ),
                            onPressed: () async {
                              if (await confirm(
                                context,
                                'Удалить навсегда?',
                                message: n.displayTitle,
                                ok: 'УДАЛИТЬ',
                                danger: true,
                              )) {
                                await vault.purge(n.id);
                              }
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
        );
      },
    );
  }

  static String _when(BuildContext context, Node n) {
    final inside = n.isFolder ? context.vault.childCount(n.id) : 0;
    return [
      'Удалено ${DateFormat('d MMM yyyy, HH:mm', 'ru').format(n.deletedAt!)}',
      if (inside > 0) 'внутри: $inside',
    ].join(' · ');
  }

  /// A tap in the grid: restore or delete for good.
  Future<void> _actions(BuildContext context, Node n) async {
    final vault = context.vault;
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: SizedBox(width: 40, child: ItemIcon(node: n, size: 34)),
              title: Text(n.displayTitle),
              subtitle: Text(_when(context, n)),
            ),
            ListTile(
              key: const Key('trashRestore'),
              leading: const Icon(Icons.restore, color: NColors.ok),
              title: const Text('Восстановить'),
              onTap: () => Navigator.pop(c, 'restore'),
            ),
            ListTile(
              key: const Key('trashDelete'),
              leading: const Icon(Icons.delete_forever, color: NColors.danger),
              title: const Text(
                'Удалить навсегда',
                style: TextStyle(color: NColors.danger),
              ),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'restore') {
      await vault.restore(n.id);
      if (context.mounted) showSnack(context, 'Восстановлено');
    } else if (await confirm(
      context,
      'Удалить навсегда?',
      message: n.displayTitle,
      ok: 'УДАЛИТЬ',
      danger: true,
    )) {
      await vault.purge(n.id);
    }
  }
}
