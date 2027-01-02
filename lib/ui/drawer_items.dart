import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import 'screens/shelf_screen.dart';
import 'screens/app_drawer.dart' show WithDrawer;
import 'screens/calendar_screen.dart';
import 'screens/day_log_screen.dart';
import 'screens/recent_screen.dart';
import 'screens/tidy_screen.dart';
import 'screens/day_screen.dart';
import 'screens/watch_calendar_screen.dart';
import 'screens/folders_screen.dart';
import 'screens/list_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/stats_screen.dart';
import 'screens/tree_screen.dart' show openTree;
import 'screens/timeline_screen.dart';
import 'screens/translator_screen.dart';
import 'screens/trash_screen.dart';
import 'widgets/gallery_home.dart';
import 'screens/makers_screen.dart';
import 'web/web_news_screen.dart' show openNewChapters;
import 'widgets/work_bar.dart' show WorkScreen;
import 'theme.dart';
import 'widgets/relations_view.dart' show openGraph;
import 'ages/ages_screen.dart';

/// One line of the side menu. [open] is called after the menu has closed.
class DrawerItem {
  final String id;
  final IconData icon;
  final Color color;
  final String label;
  final void Function(BuildContext context) open;

  /// Can't be hidden (the way back to this very setting).
  final bool required;
  const DrawerItem(
    this.id,
    this.icon,
    this.color,
    this.label,
    this.open, {
    this.required = false,
  });
}

void _push(BuildContext context, Widget screen, {bool swipe = true}) =>
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WithDrawer(swipe: swipe, child: screen),
      ),
    );

void _list(BuildContext context, String template) =>
    _push(context, ListScreen(kind: ListKind.template, template: template));

/// Everything the menu can show, in the default order.
final drawerItems = <DrawerItem>[
  DrawerItem(
    'all',
    Icons.description,
    const Color(0xFFF5F5F5),
    'Все заметки',
    (c) => _push(c, const ListScreen(kind: ListKind.allNotes)),
  ),
  DrawerItem(
    'recent',
    Icons.history,
    const Color(0xFF90CAF9),
    'Недавнее',
    (c) => _push(c, const RecentScreen()),
  ),
  DrawerItem(
    'ages',
    Icons.visibility_outlined,
    const Color(0xFFA5D6A7),
    'Что показывать',
    openAges,
  ),
  DrawerItem(
    'folders',
    Icons.folder,
    NColors.yellow,
    'Папки',
    (c) => _push(c, const FoldersScreen()),
  ),
  DrawerItem(
    'favorites',
    Icons.star,
    NColors.yellow,
    'Избранное',
    (c) => _push(c, const ListScreen(kind: ListKind.favorites)),
  ),
  DrawerItem(
    'reading',
    Icons.auto_stories,
    const Color(0xFFCE93D8),
    'Чтение',
    (c) => _push(c, const ShelfScreen()),
  ),
  DrawerItem(
    'gallery',
    Icons.photo_library,
    const Color(0xFF4FC3F7),
    'Галерея',
    (c) => _push(c, const GalleryHome()),
  ),
  DrawerItem(
    'translate',
    Icons.translate,
    const Color(0xFF9FA8DA),
    'Переводчик',
    (c) => _push(c, const TranslatorScreen()),
  ),
  DrawerItem(
    'accounts',
    Icons.vpn_key,
    const Color(0xFFB8860B),
    'Учётки',
    (c) =>
        _push(c, const ListScreen(kind: ListKind.type, type: NodeType.account)),
  ),
  DrawerItem(
    'cards',
    Icons.credit_card,
    const Color(0xFF81C784),
    'Карты',
    (c) => _list(c, 'card'),
  ),
  DrawerItem(
    'docs',
    Icons.badge,
    const Color(0xFFBCAAA4),
    'Документы',
    (c) => _list(c, 'doc'),
  ),
  DrawerItem(
    'meds',
    Icons.medication,
    const Color(0xFFE57373),
    'Лекарства',
    (c) => _list(c, 'med'),
  ),
  DrawerItem(
    'people',
    Icons.person,
    const Color(0xFF7986CB),
    'Люди',
    (c) =>
        _push(c, const ListScreen(kind: ListKind.type, type: NodeType.person)),
  ),
  DrawerItem(
    'calendar',
    Icons.calendar_month,
    const Color(0xFF80CBC4),
    'Календарь',
    (c) => _push(c, const CalendarScreen(), swipe: false),
  ),
  DrawerItem(
    'graph',
    Icons.hub,
    const Color(0xFF90CAF9),
    'Граф связей',
    (c) => openGraph(c, null),
  ),
  DrawerItem(
    'trees',
    Icons.account_tree,
    const Color(0xFFF48FB1),
    'Семейные древа',
    (c) => openTree(c, null),
  ),
  DrawerItem(
    'timeline',
    Icons.timeline,
    const Color(0xFFFF8A65),
    'Хронология',
    (c) => _push(c, const TimelineScreen()),
  ),
  DrawerItem(
    'stats',
    Icons.insights,
    const Color(0xFFFFB74D),
    'Статистика',
    (c) => _push(c, const StatsScreen()),
  ),
  DrawerItem(
    'tidy',
    Icons.cleaning_services_outlined,
    const Color(0xFF80CBC4),
    'Разобрать',
    (c) => _push(c, const TidyScreen()),
  ),
  DrawerItem(
    'done',
    Icons.manage_history,
    const Color(0xFFBCAAA4),
    'Что я сделал',
    (c) => _push(c, const DayLogScreen()),
  ),
  DrawerItem(
    'trash',
    Icons.delete,
    const Color(0xFF7986CB),
    'Корзина',
    (c) => _push(c, const TrashScreen()),
  ),
  DrawerItem(
    'settings',
    Icons.settings,
    const Color(0xFFCE93D8),
    'Настройки',
    (c) => _push(c, const SettingsScreen()),
    required: true,
  ),
  // Not shown until switched on in "Боковое меню".
  DrawerItem(
    'titles',
    Icons.movie,
    const Color(0xFFE57373),
    'Тайтлы (аниме, фильмы…)',
    (c) => _list(c, 'title'),
  ),
  DrawerItem(
    'watching',
    Icons.play_circle_outline,
    const Color(0xFF81C784),
    'Смотрю сейчас',
    (c) => _push(
      c,
      const ListScreen(
        kind: ListKind.template,
        template: 'title',
        status: 'В процессе',
      ),
    ),
  ),
  DrawerItem(
    'today',
    Icons.today,
    const Color(0xFF81C784),
    'Сегодня посмотрел',
    (c) => _push(c, const DayScreen()),
  ),
  DrawerItem(
    'watchCalendar',
    Icons.calendar_month,
    const Color(0xFF81C784),
    'Календарь просмотров',
    (c) => _push(c, const WatchCalendarScreen(), swipe: false),
  ),
  DrawerItem(
    'waiting',
    Icons.hourglass_top_rounded,
    const Color(0xFF64B5F6),
    'Жду продолжения',
    (c) => _push(
      c,
      const ListScreen(
        kind: ListKind.template,
        template: 'title',
        status: 'Жду',
      ),
    ),
  ),
  DrawerItem(
    'maybe',
    Icons.lightbulb_outline,
    NColors.yellow,
    'Может посмотрю',
    (c) => _push(
      c,
      const ListScreen(
        kind: ListKind.template,
        template: 'title',
        status: 'Может быть',
      ),
    ),
  ),
  DrawerItem(
    'characters',
    Icons.face,
    const Color(0xFFBA68C8),
    'Персонажи',
    (c) => _list(c, 'character'),
  ),
  DrawerItem(
    'waifu',
    Icons.favorite,
    const Color(0xFFF48FB1),
    'Вайфу',
    (c) => _push(c, const ListScreen(kind: ListKind.mark, mark: 'Вайфу')),
  ),
  DrawerItem(
    'makers',
    Icons.star_half,
    NColors.yellow,
    'Авторы и студии',
    (c) => _push(c, const MakersScreen()),
  ),
  DrawerItem(
    'newChapters',
    Icons.auto_stories,
    const Color(0xFF4DB6AC),
    'Новые главы',
    (c) => unawaited(openNewChapters(c)),
  ),
  DrawerItem(
    'downloads',
    Icons.download_for_offline,
    const Color(0xFF64B5F6),
    'Загрузки',
    (c) => _push(c, const WorkScreen()),
  ),
  DrawerItem(
    'groups',
    Icons.groups,
    const Color(0xFF9575CD),
    'Группы, кланы',
    (c) => _list(c, 'group'),
  ),
  DrawerItem(
    'tiers',
    Icons.leaderboard,
    const Color(0xFFFF8A65),
    'Тир-листы',
    (c) => _list(c, 'tier'),
  ),
  DrawerItem(
    'techniques',
    Icons.auto_fix_high,
    const Color(0xFF4FC3F7),
    'Техники',
    (c) => _list(c, 'technique'),
  ),
  DrawerItem(
    'locations',
    Icons.castle,
    const Color(0xFFA1887F),
    'Локации',
    (c) => _list(c, 'location'),
  ),
  DrawerItem(
    'stories',
    Icons.auto_stories,
    const Color(0xFFCE93D8),
    'Рассказы',
    (c) => _list(c, 'story'),
  ),
  DrawerItem(
    'recipes',
    Icons.restaurant,
    const Color(0xFFFFB74D),
    'Рецепты',
    (c) => _list(c, 'recipe'),
  ),
  DrawerItem(
    'places',
    Icons.place,
    const Color(0xFF4DB6AC),
    'Места',
    (c) => _list(c, 'place'),
  ),
  DrawerItem(
    'tops',
    Icons.emoji_events,
    NColors.yellow,
    'Топы',
    (c) => _list(c, 'top'),
  ),
  DrawerItem(
    'wifi',
    Icons.wifi,
    const Color(0xFF64B5F6),
    'Wi‑Fi',
    (c) => _list(c, 'wifi'),
  ),
  DrawerItem(
    'keys',
    Icons.key,
    const Color(0xFF4DB6AC),
    'ЭЦП',
    (c) => _list(c, 'ecp'),
  ),
  DrawerItem(
    'cars',
    Icons.directions_car,
    const Color(0xFF90A4AE),
    'Авто',
    (c) => _list(c, 'car'),
  ),
  DrawerItem(
    'workouts',
    Icons.fitness_center,
    const Color(0xFFFF8A65),
    'Тренировки',
    (c) => _list(c, 'workout'),
  ),
];

/// Shown by default: everything up to "Настройки".
final defaultDrawerIds = [
  for (final i in drawerItems.take(
    drawerItems.indexWhere((e) => e.id == 'settings') + 1,
  ))
    i.id,
];

DrawerItem? drawerItemById(String id) {
  for (final i in drawerItems) {
    if (i.id == id) return i;
  }
  return null;
}

/// What the menu shows, in order. [saved] is the setting (null = default).
/// Unknown ids are dropped; "Настройки" is always there.
String drawerSectionOf(String id) => switch (id) {
  'accounts' ||
  'cards' ||
  'docs' ||
  'meds' ||
  'people' ||
  'recipes' ||
  'places' ||
  'wifi' ||
  'keys' ||
  'cars' ||
  'workouts' => 'Личное',
  'titles' ||
  'watching' ||
  'today' ||
  'waiting' ||
  'maybe' ||
  'characters' ||
  'waifu' ||
  'makers' ||
  'newChapters' ||
  'downloads' ||
  'groups' ||
  'tiers' ||
  'techniques' ||
  'locations' ||
  'tops' ||
  'graph' ||
  'trees' ||
  'timeline' ||
  'stats' => 'Аниме и истории',
  'tidy' || 'done' || 'trash' || 'settings' => 'Приложение',
  _ => '',
};

/// The visible items under their sections (own order inside each). A
/// section comes where its first item was put: moving "Тайтлы" to the top
/// brings its section up.
List<(String, List<DrawerItem>)> drawerGroups(List<String>? saved) {
  final items = visibleDrawerItems(saved);
  final order = <String>[];
  for (final i in items) {
    final sec = drawerSectionOf(i.id);
    if (!order.contains(sec)) order.add(sec);
  }
  return [
    for (final sec in order)
      (
        sec,
        [
          for (final i in items)
            if (drawerSectionOf(i.id) == sec) i,
        ],
      ),
  ];
}

/// Items added after a menu could be set up by hand, with the item they
/// come after: shown once to whoever set the menu up before they existed.
/// A hidden item is saved as «-id», so hiding it sticks.
const _addedLater = {
  'gallery': 'favorites',
  'recent': 'all',
  'makers': 'waifu',
  'newChapters': 'makers',
  'downloads': 'newChapters',
  'tidy': 'settings',
  'done': 'tidy',
};

List<DrawerItem> visibleDrawerItems(List<String>? saved) {
  final ids = [...saved ?? defaultDrawerIds];
  if (saved != null) {
    for (final MapEntry(key: id, value: after) in _addedLater.entries) {
      if (ids.contains(id) || ids.contains('-$id')) continue;
      ids.insert(ids.indexOf(after) + 1, id);
    }
  }
  final out = [for (final id in ids) ?drawerItemById(id)];
  for (final i in drawerItems) {
    if (i.required && !out.contains(i)) out.add(i);
  }
  return out;
}
