import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../drawer_items.dart';
import '../theme.dart';
import '../widgets/item_icon.dart';
import '../widgets/pinch.dart';

/// A screen opened from the side menu keeps the menu: a swipe right from
/// most of the screen opens it, the same as on the folder screens.
class WithDrawer extends StatelessWidget {
  final Widget child;

  /// A swipe right from anywhere; off where the screen itself is turned
  /// with a finger (the edge and «☰» are left).
  final bool swipe;
  const WithDrawer({super.key, required this.child, this.swipe = true});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: SwipeHold.instance,
    child: child,
    builder: (context, child) => Scaffold(
      drawer: const AppDrawer(),
      drawerEnableOpenDragGesture: !SwipeHold.instance.on,
      drawerEdgeDragWidth: swipe ? drawerSwipeWidth(context) : null,
      body: child,
    ),
  );
}

/// How far from the left a swipe right still opens the side menu (the
/// very edge belongs to the phone's back gesture).
double drawerSwipeWidth(BuildContext context) =>
    MediaQuery.sizeOf(context).width * 0.6;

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
                          'Заметки, учётки и аниме',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (final (i, (sec, items)) in drawerGroups(
              app.vault.settings.drawerItems,
            ).indexed) ...[
              if (i > 0) const Divider(height: 8),
              if (sec.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: Text(
                    sec.toUpperCase(),
                    style: TextStyle(
                      color: NColors.textDim,
                      fontSize: 11,
                      letterSpacing: 1,
                    ),
                  ),
                ),
              for (final item in items)
                _item(item.icon, item.color, item.label, () {
                  Navigator.pop(context);
                  item.open(context);
                }, key: Key('drawer_${item.id}')),
            ],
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
