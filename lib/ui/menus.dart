/// The menus the user arranges: which lines are seen at once, which are under
/// «Ещё», and in what order.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/settings.dart';
import 'app_scope.dart';
import 'screens/items_order_screen.dart';
import 'theme.dart';

/// A line a menu may have; [more] = under «Ещё» until said otherwise.
typedef MenuLine = ({String id, IconData icon, String label, bool more});

MenuLine _l(String id, IconData icon, String label, [bool more = false]) =>
    (id: id, icon: icon, label: label, more: more);

enum OwnMenu {
  note('menuNote', 'Меню заметки'),
  hold('menuHold', 'Меню долгого нажатия');

  final String key, title;
  const OwnMenu(this.key, this.title);

  List<MenuLine> get lines => switch (this) {
    note => _note,
    hold => _hold,
  };
}

final _note = [
  _l('shiki', Icons.sync, 'Заполнить из Shikimori'),
  _l('web', Icons.travel_explore, 'Заполнить из интернета'),
  _l('siteAbout', Icons.description_outlined, 'Описание с сайта'),
  _l('siteNew', Icons.sync, 'Проверить новое на сайте'),
  _l('attach', Icons.attach_file, 'Прикрепить (фото, файл, голос…)'),
  _l('pin', Icons.push_pin, 'Закрепить сверху'),
  _l('tags', Icons.label_outline, 'Теги'),
  _l('rating', Icons.star_half, 'Поставить оценку'),
  _l('reminder', Icons.alarm, 'Напоминание'),
  _l('section', Icons.playlist_add, 'Добавить раздел'),
  _l('relation', Icons.add_link, 'Добавить связь'),
  _l('move', Icons.drive_file_move, 'Переместить'),
  _l('keepWatched', Icons.done_all, 'Оставить только просмотренное', true),
  _l('story', Icons.auto_stories, 'Сделать рассказом', true),
  _l('storyTxt', Icons.save_alt, 'Сохранить в .txt', true),
  _l('plain', Icons.notes, 'Всё одним текстом', true),
  _l('replace', Icons.find_replace, 'Найти и заменить', true),
  _l('graph', Icons.hub, 'Граф связей', true),
  _l('image', Icons.image_outlined, 'Поделиться картинкой', true),
  _l('icon', Icons.palette, 'Значок и цвет', true),
  _l('history', Icons.history, 'История версий', true),
  _l('age', Icons.eighteen_up_rating_outlined, 'Возраст', true),
  _l('info', Icons.info_outline, 'Сведения', true),
  _l('same', Icons.filter_none, 'Найти одинаковые файлы', true),
  _l('shrink', Icons.compress, 'Сжать фото и видео', true),
  _l('packOut', Icons.ios_share, 'Выгрузить в файл (с паролем)', true),
  _l('compare', Icons.compare_arrows, 'Сравнить с…', true),
  _l('copyText', Icons.copy, 'Скопировать как текст', true),
  _l('share', Icons.share, 'Поделиться текстом', true),
  _l('pdf', Icons.picture_as_pdf, 'Сохранить в PDF', true),
  _l('duplicate', Icons.file_copy_outlined, 'Создать копию', true),
  _l('delete', Icons.delete, 'Удалить'),
];

final _hold = [
  _l('plusOne', Icons.add_circle_outline, '+1 серия или глава'),
  _l('open', Icons.open_in_new, 'Открыть'),
  _l('rename', Icons.edit, 'Переименовать'),
  _l('star', Icons.star, 'В избранное'),
  _l('pin', Icons.push_pin, 'Закрепить сверху'),
  _l('siteNew', Icons.sync, 'Проверить новое на сайте'),
  _l('siteWatch', Icons.schedule, 'Проверять новые главы самому'),
  _l('phoneNew', Icons.sync, 'Проверить новое в папке телефона'),
  _l('move', Icons.drive_file_move, 'Переместить'),
  _l('select', Icons.checklist_rtl, 'Выбрать несколько'),
  _l('tags', Icons.label_outline, 'Теги', true),
  _l('rating', Icons.star_half, 'Поставить оценку', true),
  _l('reminder', Icons.alarm, 'Напоминание', true),
  _l('about', Icons.notes, 'Описание папки', true),
  _l('icon', Icons.palette, 'Значок и цвет', true),
  _l('age', Icons.eighteen_up_rating_outlined, 'Возраст', true),
  _l('info', Icons.info_outline, 'Сведения', true),
  _l(
    'clean',
    Icons.cleaning_services_outlined,
    'Освободить место, кроме избранного',
    true,
  ),
  _l('shrink', Icons.compress, 'Сжать фото и видео', true),
  _l('same', Icons.filter_none, 'Найти одинаковые файлы', true),
  _l('authorAll', Icons.edit_note, 'Общие данные для всего внутри', true),
  _l('shikiRefresh', Icons.sync, 'Обновить из Shikimori', true),
  _l('universe', Icons.public, 'Сделать вселенной', true),
  _l('phoneIn', Icons.phone_android, 'Добавить папку с телефона', true),
  _l('packOut', Icons.ios_share, 'Выгрузить в файл (с паролем)', true),
  _l('packLast', Icons.folder_zip, 'Выгруженный файл', true),
  _l('packIn', Icons.download, 'Загрузить папку из файла', true),
  _l('pdf', Icons.picture_as_pdf, 'Сохранить всё в PDF', true),
  _l('compare', Icons.compare_arrows, 'Сравнить с…', true),
  _l('copy', Icons.copy, 'Создать копию', true),
  _l('delete', Icons.delete, 'Удалить'),
];

/// All lines in the user's order, and whether each is under «Ещё». Lines
/// that came with a newer version stand where they do by default.
List<(MenuLine, bool)> arrangeMenu(OwnMenu m, AppSettings s) {
  final saved = [
    for (final x in s.views[m.key] as List? ?? const [])
      if (x is String) x,
  ];
  final by = {for (final l in m.lines) l.id: l};
  final out = <(MenuLine, bool)>[
    for (final x in saved)
      if (by.remove(x.startsWith('-') ? x.substring(1) : x) case final l?)
        (l, x.startsWith('-')),
  ];
  for (final (i, l) in m.lines.indexed) {
    if (!by.containsKey(l.id)) continue;
    final before = i == 0
        ? -1
        : out.indexWhere((e) => e.$1.id == m.lines[i - 1].id);
    out.insert(before + 1, (l, l.more));
  }
  return out;
}

/// [there]: the lines that suit this very note. Those seen at once and those
/// under «Ещё»; one alone is not worth an «Ещё».
(List<String>, List<String>) splitMenu(
  OwnMenu m,
  AppSettings s,
  Set<String> there,
) {
  final all = [
    for (final (l, more) in arrangeMenu(m, s))
      if (there.contains(l.id)) (l.id, more),
  ];
  return (
    [
      for (final (id, more) in all)
        if (!more) id,
    ],
    [
      for (final (id, more) in all)
        if (more) id,
    ],
  );
}

const _quickKey = 'noteQuick';

/// The user's own buttons over a note, in their order; none until chosen.
List<MenuLine> quickLines(AppSettings s) {
  final by = {for (final l in OwnMenu.note.lines) l.id: l};
  return [for (final x in s.views[_quickKey] as List? ?? const []) ?by[x]];
}

/// Which lines of the note's menu stand over it as buttons.
class QuickButtonsScreen extends StatelessWidget {
  const QuickButtonsScreen({super.key});

  @override
  Widget build(BuildContext context) => ItemsOrderScreen(
    title: 'Кнопки в заметке',
    hint:
        'Включённые стоят рядом под названием экрана, удобно 4–5. '
        'Перетащите за полоски справа, чтобы поменять порядок. Остальное, '
        'как и раньше, в меню. Кнопка видна только там, где она к месту.',
    keyPrefix: 'quickOn',
    load: (c) {
      final on = quickLines(c.vault.settings);
      final ids = {for (final l in on) l.id};
      return (
        items: [
          for (final l in [
            ...on,
            ...OwnMenu.note.lines.where((l) => !ids.contains(l.id)),
          ])
            OrderItem(l.id, l.icon, NColors.yellow, l.label),
        ],
        shown: ids,
      );
    },
    save: (c, order, shown) async => c.app.keepView(_quickKey, [
      for (final id in order)
        if (shown.contains(id)) id,
    ]),
    reset: (c) async => c.app.keepView(_quickKey, const <String>[]),
  );
}

void openQuickButtons(BuildContext context) => unawaited(
  Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => const QuickButtonsScreen()),
  ),
);

class MenuOrderScreen extends StatelessWidget {
  final OwnMenu menu;
  const MenuOrderScreen(this.menu, {super.key});

  @override
  Widget build(BuildContext context) => ItemsOrderScreen(
    title: menu.title,
    hint:
        'Включённые видны сразу, выключенные — под «Ещё». Перетащите за '
        'полоски справа, чтобы поменять порядок. Строка появляется только '
        'там, где она к месту.',
    keyPrefix: '${menu.key}On',
    load: (c) {
      final all = arrangeMenu(menu, c.vault.settings);
      return (
        items: [
          for (final (l, more) in all)
            if (!more) OrderItem(l.id, l.icon, NColors.yellow, l.label),
          for (final (l, more) in all)
            if (more) OrderItem(l.id, l.icon, NColors.yellow, l.label),
        ],
        shown: {
          for (final (l, more) in all)
            if (!more) l.id,
        },
      );
    },
    save: (c, order, shown) async => c.app.keepView(menu.key, [
      for (final id in order) shown.contains(id) ? id : '-$id',
    ]),
    reset: (c) async => c.app.keepView(menu.key, const <String>[]),
  );
}

void openMenuOrder(BuildContext context, OwnMenu m) => unawaited(
  Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => MenuOrderScreen(m)),
  ),
);
