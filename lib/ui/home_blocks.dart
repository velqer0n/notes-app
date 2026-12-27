/// What stands on the home screen around the folders, and in what order.
library;

import 'package:material_ui/material_ui.dart';

import '../data/day_log.dart';
import '../data/settings.dart';
import '../data/vault.dart';
import 'app_scope.dart';
import 'navigation.dart';
import 'screens/day_log_screen.dart' show clockWord;
import 'screens/items_order_screen.dart';
import 'screens/recent_screen.dart';
import 'theme.dart';
import 'widgets/quiet_builder.dart';

const homeKey = 'homeBlocks';

enum HomeBlock {
  birthdays(Icons.cake, 'Дни рождения'),
  releases(Icons.new_releases_outlined, 'Сегодня выходит'),
  reminders(Icons.alarm, 'Напоминания'),
  next(Icons.play_circle_outline, 'Продолжить'),
  recent(Icons.history, 'Недавнее'),
  folders(Icons.folder, 'Папки и заметки');

  final IconData icon;
  final String label;
  const HomeBlock(this.icon, this.label);
}

/// Every block in the user's order, and whether it is shown.
List<(HomeBlock, bool)> homeBlocks(AppSettings s) {
  final saved = [
    for (final x in s.views[homeKey] as List? ?? const [])
      if (x is String) x,
  ];
  final by = {for (final b in HomeBlock.values) b.name: b};
  bool on(HomeBlock b, bool shown) => switch (b) {
    // These two have a switch of their own as well.
    HomeBlock.next => s.views['homeNext'] != false,
    HomeBlock.releases => s.releaseBanner,
    HomeBlock.folders => true,
    _ => shown,
  };
  final out = <(HomeBlock, bool)>[
    for (final x in saved)
      if (by.remove(x.startsWith('-') ? x.substring(1) : x) case final b?)
        (b, on(b, !x.startsWith('-'))),
  ];
  for (final b in HomeBlock.values) {
    if (!by.containsKey(b.name)) continue;
    final i = b.index == 0
        ? -1
        : out.indexWhere((e) => e.$1 == HomeBlock.values[b.index - 1]);
    // Not asked for by anyone yet: the list is in the side menu.
    out.insert(i + 1, (b, on(b, b != HomeBlock.recent)));
  }
  return out;
}

class HomeBlocksScreen extends StatelessWidget {
  const HomeBlocksScreen({super.key});

  @override
  Widget build(BuildContext context) => ItemsOrderScreen(
    title: 'Блоки Главной',
    hint:
        'Переключатель — показывать на Главной. Перетащите за полоски '
        'справа, чтобы поменять порядок. Пустой блок места не занимает.',
    keyPrefix: 'homeOn',
    requiredNote: 'Всегда на Главной',
    load: (c) {
      final all = homeBlocks(c.vault.settings);
      return (
        items: [
          for (final (b, _) in all)
            OrderItem(
              b.name,
              b.icon,
              NColors.yellow,
              b.label,
              required: b == HomeBlock.folders,
            ),
        ],
        shown: {
          for (final (b, on) in all)
            if (on) b.name,
        },
      );
    },
    save: (c, order, shown) {
      final app = c.app, s = c.vault.settings;
      return app.updateSettings(
        s.copyWith(
          releaseBanner: shown.contains(HomeBlock.releases.name),
          views: {
            ...s.views,
            'homeNext': shown.contains(HomeBlock.next.name),
            homeKey: [for (final id in order) shown.contains(id) ? id : '-$id'],
          },
        ),
      );
    },
    reset: (c) {
      final app = c.app, s = c.vault.settings;
      return app.updateSettings(
        s.copyWith(
          releaseBanner: true,
          views: {...s.views, 'homeNext': true}..remove(homeKey),
        ),
      );
    },
  );
}

/// Reminders of today and tomorrow, those of today that rang included.
List<CalendarEvent> remindersSoon(Vault v) {
  final now = v.clock();
  final day = DateTime(now.year, now.month, now.day);
  return [
    for (final e in v.events(day, DateTime(now.year, now.month, now.day + 2)))
      if (e.kind == CalendarEventKind.reminder) e,
  ];
}

class RemindersBlock extends StatelessWidget {
  const RemindersBlock({super.key});

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: context.vault,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final v = context.vault;
    final list = remindersSoon(v);
    if (list.isEmpty) return const SizedBox.shrink();
    final now = v.clock();
    return Card(
      key: const Key('homeReminders'),
      color: NColors.panel,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Column(
        children: [
          for (final e in list.take(4))
            ListTile(
              dense: true,
              leading: Icon(
                Icons.alarm,
                color: e.at.isBefore(now) ? NColors.textDim : context.accent,
              ),
              title: Text(
                e.node.reminder!.text.isEmpty
                    ? e.node.displayTitle
                    : e.node.reminder!.text,
              ),
              subtitle: Text(
                '${e.at.day == now.day ? 'сегодня' : 'завтра'} '
                '${clockWord(e.at)}'
                '${e.at.isBefore(now) ? ' · уже было' : ''}'
                '${e.node.reminder!.text.isEmpty ? '' : ' · ${e.node.displayTitle}'}',
              ),
              onTap: () => openNode(context, e.node),
            ),
          if (list.length > 4)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'и ещё ${list.length - 4}',
                style: TextStyle(color: NColors.textDim),
              ),
            ),
        ],
      ),
    );
  }
}

class RecentBlock extends StatelessWidget {
  const RecentBlock({super.key});

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: context.vault,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final list = recentOf(context.vault);
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('homeRecent'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Text('Недавнее'),
        ),
        SizedBox(
          height: 112,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            itemCount: list.length,
            itemBuilder: (_, i) => InkWell(
              key: Key('homeRecent_$i'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => openRecent(context, list[i]),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: SizedBox(
                  width: 76,
                  child: Column(
                    children: [
                      RecentPicture(list[i], size: 68),
                      const SizedBox(height: 4),
                      Text(
                        recentTitle(list[i]),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 11, height: 1.15),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
