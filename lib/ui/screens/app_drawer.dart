import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import '../widgets/relations_view.dart' show openGraph;
import 'calendar_screen.dart';
import 'list_screen.dart';
import 'stats_screen.dart';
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
              Icons.credit_card,
              const Color(0xFF81C784),
              'Карты',
              () => go(
                const ListScreen(kind: ListKind.template, template: 'card'),
              ),
            ),
            _item(
              Icons.badge,
              const Color(0xFFBCAAA4),
              'Документы',
              () => go(
                const ListScreen(kind: ListKind.template, template: 'doc'),
              ),
            ),
            _item(
              Icons.medication,
              const Color(0xFFE57373),
              'Лекарства',
              () => go(
                const ListScreen(kind: ListKind.template, template: 'med'),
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
              Icons.calendar_month,
              const Color(0xFF80CBC4),
              'Календарь',
              () => go(const CalendarScreen()),
            ),
            _item(Icons.hub, const Color(0xFF90CAF9), 'Граф связей', () {
              Navigator.pop(context);
              openGraph(context, null);
            }),
            _item(
              Icons.insights,
              const Color(0xFFFFB74D),
              'Статистика',
              () => go(const StatsScreen()),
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
