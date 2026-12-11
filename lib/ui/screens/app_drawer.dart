import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../drawer_items.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';

/// A screen opened from the side menu keeps the menu: a swipe right from
/// the left part of the screen opens it, as on the folder screens.
class WithDrawer extends StatelessWidget {
  final Widget child;
  const WithDrawer({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Scaffold(
    drawer: const AppDrawer(),
    drawerEdgeDragWidth: MediaQuery.sizeOf(context).width * 0.4,
    body: child,
  );
}

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    return Drawer(
      child: SafeArea(
        child: ListView(
          children: [
            Container(
              margin: const EdgeInsets.all(8),
              padding: const EdgeInsets.all(16),
              color: NColors.panel,
              child: Row(
                children: [
                  SheetGlyph(size: 52),
                  SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Notty', style: TextStyle(fontSize: 22)),
                        Text(
                          'Личные заметки и учётки',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (final item in visibleDrawerItems(
              app.vault.settings.drawerItems,
            ))
              _item(item.icon, item.color, item.label, () {
                Navigator.pop(context);
                item.open(context);
              }, key: Key('drawer_${item.id}')),
            const Divider(),
            _item(Icons.lock, NColors.danger, 'Заблокировать', () {
              Navigator.pop(context);
              app.lock();
            }),
          ],
        ),
      ),
    );
  }

  Widget _item(
    IconData icon,
    Color color,
    String label,
    VoidCallback onTap, {
    Key? key,
  }) => ListTile(
    key: key,
    leading: Icon(icon, color: color),
    title: Text(label),
    onTap: onTap,
  );
}
