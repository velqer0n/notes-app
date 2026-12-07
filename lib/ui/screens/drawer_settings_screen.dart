import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../drawer_items.dart';
import '../navigation.dart';
import 'items_order_screen.dart';

/// "Боковое меню": which items the side menu shows, and in what order.
class DrawerSettingsScreen extends StatelessWidget {
  const DrawerSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ItemsOrderScreen(
    title: 'Боковое меню',
    hint:
        'Переключатель — показывать в меню. Перетащите за полоски справа, '
        'чтобы поменять порядок.',
    keyPrefix: 'drawerOn',
    requiredNote: 'Всегда в меню',
    load: (c) {
      final shown = visibleDrawerItems(c.vault.settings.drawerItems);
      final ids = {for (final i in shown) i.id};
      OrderItem item(DrawerItem d) =>
          OrderItem(d.id, d.icon, d.color, d.label, required: d.required);
      return (
        items: [
          for (final d in shown) item(d),
          for (final d in drawerItems)
            if (!ids.contains(d.id)) item(d),
        ],
        shown: ids,
      );
    },
    save: (c, order, shown) {
      final app = c.app;
      return app.updateSettings(
        app.vault.settings.copyWith(
          drawerItems: [
            for (final id in order)
              if (shown.contains(id)) id,
          ],
        ),
      );
    },
    reset: (c) {
      final app = c.app;
      return app.updateSettings(app.vault.settings.copyWith(resetDrawer: true));
    },
  );
}

/// "Меню «+»": which templates are shown right away, the rest go under
/// "Ещё"; both in the chosen order.
class CreateSettingsScreen extends StatelessWidget {
  const CreateSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) => ItemsOrderScreen(
    title: 'Меню «+»',
    hint:
        'Включённые видны сразу, выключенные — под «Ещё». Перетащите за '
        'полоски справа, чтобы поменять порядок.',
    keyPrefix: 'createOn',
    load: (c) {
      final s = c.vault.settings;
      final (shown, more) = arrangeCreateOptions(s.createItems, s.createMore);
      OrderItem item(CreateOption o) =>
          OrderItem(o.key, o.icon, o.color, o.label);
      return (
        items: [for (final o in shown) item(o), for (final o in more) item(o)],
        shown: {for (final o in shown) o.key},
      );
    },
    save: (c, order, shown) {
      final app = c.app;
      return app.updateSettings(
        app.vault.settings.copyWith(
          createItems: [
            for (final id in order)
              if (shown.contains(id)) id,
          ],
          createMore: [
            for (final id in order)
              if (!shown.contains(id)) id,
          ],
        ),
      );
    },
    reset: (c) {
      final app = c.app;
      return app.updateSettings(app.vault.settings.copyWith(resetCreate: true));
    },
  );
}
