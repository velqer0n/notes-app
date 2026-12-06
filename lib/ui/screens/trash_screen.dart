import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

class TrashScreen extends StatelessWidget {
  const TrashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final items = vault.trashed();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Корзина'),
            actions: [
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
                    style: const TextStyle(color: NColors.textDim),
                  ),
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
}
