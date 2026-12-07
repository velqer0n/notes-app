import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../drawer_items.dart';
import '../theme.dart';

/// "Боковое меню": which items the side menu shows, and in what order.
class DrawerSettingsScreen extends StatefulWidget {
  const DrawerSettingsScreen({super.key});

  @override
  State<DrawerSettingsScreen> createState() => _DrawerSettingsScreenState();
}

class _DrawerSettingsScreenState extends State<DrawerSettingsScreen> {
  /// Every item: the shown ones first, in menu order, then the hidden ones.
  late List<DrawerItem> _all;
  late Set<String> _on;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load(context.vault.settings.drawerItems);
  }

  void _load(List<String>? saved) {
    final shown = visibleDrawerItems(saved);
    _on = {for (final i in shown) i.id};
    _all = [
      ...shown,
      for (final i in drawerItems)
        if (!_on.contains(i.id)) i,
    ];
  }

  Future<void> _save() async {
    final app = context.app;
    final ids = [
      for (final i in _all)
        if (_on.contains(i.id)) i.id,
    ];
    await app.updateSettings(app.vault.settings.copyWith(drawerItems: ids));
  }

  Future<void> _reset() async {
    final app = context.app;
    await app.updateSettings(app.vault.settings.copyWith(resetDrawer: true));
    setState(() => _load(null));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Боковое меню'),
        actions: [
          TextButton(
            key: const Key('drawerReset'),
            onPressed: _reset,
            child: const Text('СБРОСИТЬ'),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              'Переключатель — показывать в меню. Перетащите за полоски '
              'справа, чтобы поменять порядок.',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: _all.length,
              onReorderItem: (a, b) {
                setState(() => _all.insert(b, _all.removeAt(a)));
                _save();
              },
              itemBuilder: (context, i) {
                final item = _all[i];
                final on = _on.contains(item.id);
                return ListTile(
                  key: ValueKey(item.id),
                  leading: Icon(
                    item.icon,
                    color: on ? item.color : NColors.textDim,
                  ),
                  title: Text(
                    item.label,
                    style: TextStyle(color: on ? null : NColors.textDim),
                  ),
                  subtitle: item.required ? const Text('Всегда в меню') : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        key: Key('drawerOn_${item.id}'),
                        value: on,
                        onChanged: item.required
                            ? null
                            : (v) {
                                setState(
                                  () => v
                                      ? _on.add(item.id)
                                      : _on.remove(item.id),
                                );
                                _save();
                              },
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(
                            Icons.drag_handle,
                            color: NColors.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
