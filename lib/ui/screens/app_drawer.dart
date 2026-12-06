import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import 'list_screen.dart';
import 'settings_screen.dart';
import 'trash_screen.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    void go(Widget screen) {
      Navigator.pop(context);
      Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    }

    return Drawer(
      child: SafeArea(
        child: ListView(
          children: [
            Container(
              margin: const EdgeInsets.all(8),
              padding: const EdgeInsets.all(16),
              color: NColors.panel,
              child: const Row(
                children: [
                  SheetGlyph(size: 52),
                  SizedBox(width: 16),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Notty', style: TextStyle(fontSize: 22)),
                      Text(
                        'Личные заметки и учётки',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            _item(
              Icons.description,
              const Color(0xFFF5F5F5),
              'Все заметки',
              () => go(const ListScreen(kind: ListKind.allNotes)),
            ),
            _item(
              Icons.folder,
              NColors.yellow,
              'Папки',
              () => Navigator.pop(context),
            ),
            _item(
              Icons.star,
              NColors.yellow,
              'Избранное',
              () => go(const ListScreen(kind: ListKind.favorites)),
            ),
            _item(
              Icons.vpn_key,
              const Color(0xFFB8860B),
              'Учётки',
              () => go(
                const ListScreen(kind: ListKind.type, type: NodeType.account),
              ),
            ),
            _item(
              Icons.person,
              const Color(0xFF7986CB),
              'Люди',
              () => go(
                const ListScreen(kind: ListKind.type, type: NodeType.person),
              ),
            ),
            _item(
              Icons.delete,
              const Color(0xFF7986CB),
              'Корзина',
              () => go(const TrashScreen()),
            ),
            _item(
              Icons.settings,
              const Color(0xFFCE93D8),
              'Настройки',
              () => go(const SettingsScreen()),
            ),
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

  Widget _item(IconData icon, Color color, String label, VoidCallback onTap) =>
      ListTile(
        leading: Icon(icon, color: color),
        title: Text(label),
        onTap: onTap,
      );
}
