import 'shared_delete.dart';

import 'package:material_ui/material_ui.dart';

import 'widgets/similar_media.dart' show openSimilar;
import 'pdf/scan.dart';
import 'screens/common_data_screen.dart';
import 'web/web_photos_screen.dart' show checkSite, openWebPhotos, sitesOf;
import 'web/web_watch.dart' show canWatch, editWatch;
import '../data/web_watch.dart' show WebWatch;
import '../data/common_data.dart';
import '../data/shrink_plan.dart' show canShrink;
import 'folder_shrink.dart';
import '../data/phone_folder.dart' show phoneFoldersOf;
import 'manga/phone_folder_screen.dart';
import '../data/episodes.dart';
import '../data/folder_rules.dart';
import '../data/media_tags.dart';
import '../data/manga.dart' show readWhole;
import '../data/models.dart';
import 'menus.dart';
import '../data/day_log.dart';
import '../data/story.dart';
import '../data/smart.dart';
import '../data/templates.dart' show TemplateNode, customTemplates;
import '../data/vault.dart';
import 'app_scope.dart';
import 'folder_pack_ui.dart';
import 'pdf_export.dart' show sharePdf;
import 'dialogs/dialogs.dart';
import 'ink/ink_screen.dart';
import 'dialogs/note_info.dart';
import 'dialogs/selection_info.dart';
import 'library_refresh.dart';
import '../data/exported_packs.dart';
import 'screens/exports_screen.dart';
import 'screens/drawer_settings_screen.dart' show CreateSettingsScreen;
import 'screens/compare_screen.dart' show compareWith;
import 'screens/editor_screen.dart';
import 'screens/folder_screen.dart';
import 'screens/board_screen.dart';
import 'screens/smart_folder_screen.dart';
import 'screens/bodies/template_body.dart' show tagDialog;
import 'rated.dart';
import 'theme.dart';
import 'widgets/reminder_dialog.dart';
import 'widgets/icon_picker.dart';
import 'widgets/episode_grid.dart' show episodeLabel;
import 'widgets/item_icon.dart' show emblemById;
import 'widgets/relations_view.dart' show addRelationFlow;
import 'story/reader_screen.dart';
import 'story/story_add.dart';
import 'story/writer_screen.dart';
import 'loved.dart';
import 'folder_clean.dart';
import '../data/phrases.dart' show isPhrases;
import 'words/phrases_screen.dart';
import 'ages/age_mark.dart';

/// [around]: the notes shown next to [node] (a folder's list), in that
/// order: a character's swipe goes through these.
/// A story opens at its text, where it was left; [card] = its note.
Future<void> openNode(
  BuildContext context,
  Node node, {
  List<String>? around,
  bool card = false,
}) async {
  final vault = context.vault;
  final target = node.isFolder ? node : vault.get(node.parentId);
  if (target != null && !await ensureFolderOpen(context, vault, target)) return;
  if (!context.mounted) return;
  // By a link from another note: left out for its age.
  if (vault.isAgeOut(node)) return showSnack(context, 'Сейчас не показывается');
  if (node.isFolder) {
    await Navigator.push(context, folderRoute(node.id));
  } else if (node.isSmart) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => SmartFolderScreen(nodeId: node.id)),
    );
  } else if (!card && isBoard(node)) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => BoardScreen(nodeId: node.id)),
    );
  } else if (!card && isPhrases(node)) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PhrasesScreen(nodeId: node.id)),
    );
  } else if (!card && isStory(node) && hasText(node)) {
    await openReader(context, node);
  } else {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditorScreen(nodeId: node.id, around: around),
      ),
    );
  }
}

/// «Доска»: opens as a board, not as a page.
bool isBoard(Node n) => n.data['template'] == 'board';

/// Opens the folder or note [id] the app was left at, with the folders
/// above it under it, so "back" walks up as it did. Stops before a folder
/// with a password: that is asked for only when the user goes in.
void restorePlace(BuildContext context, String id) {
  final vault = context.vault;
  final n = vault.get(id);
  if (n == null || vault.isHidden(n)) return;
  final nav = Navigator.of(context);
  for (final f in vault.path(n.isFolder ? n.id : n.parentId)) {
    if (!f.isFolder || vault.needsUnlock(f)) return;
    nav.push(folderRoute(f.id));
  }
  if (n.isFolder) return;
  nav.push(
    MaterialPageRoute<void>(
      builder: (_) => n.isSmart
          ? SmartFolderScreen(nodeId: n.id)
          : isBoard(n)
          ? BoardScreen(nodeId: n.id)
          : isPhrases(n)
          ? PhrasesScreen(nodeId: n.id)
          : isStory(n) && hasText(n)
          ? ReaderScreen(nodeId: n.id)
          : EditorScreen(nodeId: n.id),
    ),
  );
}

/// Back to the part being written when the app was locked.
void restoreWriting(
  BuildContext context,
  ({String node, String part, bool isNew, DateTime since}) w,
) {
  final vault = context.vault;
  final n = vault.get(w.node);
  if (n == null || n.isTrashed || vault.isHidden(n)) return;
  final nav = Navigator.of(context);
  for (final f in vault.path(n.parentId)) {
    if (!f.isFolder || vault.needsUnlock(f)) return;
    nav.push(folderRoute(f.id));
  }
  nav.push(
    MaterialPageRoute<void>(
      builder: (_) => WriterScreen(
        nodeId: n.id,
        at: Place(w.part, -1),
        isNew: w.isNew,
        since: w.since,
      ),
    ),
  );
}

MaterialPageRoute<void> folderRoute(String id) => MaterialPageRoute(
  settings: RouteSettings(name: 'folder:$id'),
  builder: (_) => FolderScreen(folderId: id),
);

/// Goes to folder [id] (null = home): back to it if it is open below,
/// otherwise via home.
void goToFolder(BuildContext context, String? id) {
  final nav = Navigator.of(context);
  var found = false;
  nav.popUntil((r) {
    if (id != null && r.settings.name == 'folder:$id') return found = true;
    return r.isFirst;
  });
  if (id != null && !found) nav.push(folderRoute(id));
}

/// Items dropped on a folder (or on "назад", or the path above).
Future<void> dropInto(
  BuildContext context,
  List<String> ids,
  String? folderId,
) async {
  final vault = context.vault;
  final target = vault.get(folderId);
  if (target != null && !await ensureFolderOpen(context, vault, target)) {
    return;
  }
  try {
    final saved = vault.remember(ids);
    await vault.move(ids, folderId);
    final given = _givenWords(await giveMoved(vault, ids, saved));
    logChange(vault, movedWords(vault, ids, folderId), saved);
    if (context.mounted) {
      showSnack(
        context,
        ids.length == 1
            ? 'Перемещено в «${target?.displayTitle ?? 'Главная'}»$given'
            : 'Перемещено (${ids.length}) в '
                  '«${target?.displayTitle ?? 'Главная'}»$given',
      );
    }
  } on VaultException catch (e) {
    if (context.mounted) showSnack(context, e.message);
  }
}

String _givenWords(int n) =>
    n == 0 ? '' : '. Автор и остальное от папки записаны: $n';

/// A note (or several) dropped on another note: put them together into a
/// new folder, or link them ("Рудеус — муж Сильфии").
Future<void> dropOnNote(
  BuildContext context,
  List<String> ids,
  Node target,
) async {
  final vault = context.vault;
  final dragged = ids.map(vault.get).whereType<Node>().toList();
  if (dragged.isEmpty) return;
  final first = dragged.first;
  final names = dragged.length == 1
      ? '«${first.displayTitle}»'
      : '${dragged.length} ${manyWord(dragged.length, 'заметка', 'заметки', 'заметок')}';
  final r = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                '$names и «${target.displayTitle}»',
                style: const TextStyle(fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ),
            _action(
              c,
              'folder',
              Icons.create_new_folder,
              'Сложить вместе в новую папку',
            ),
            if (dragged.length == 1)
              _action(
                c,
                'link',
                Icons.hub,
                'Связать: кем «${first.displayTitle}» приходится '
                    '«${target.displayTitle}»…',
              ),
            _action(c, 'cancel', Icons.close, 'Отмена'),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted) return;
  if (r == 'link') {
    await addRelationFlow(context, target, other: first);
  } else if (r == 'folder') {
    final f = await showFolderDialog(context);
    if (f == null || !context.mounted) return;
    final folder = await vault.createFolder(
      target.parentId,
      f.name,
      color: f.color,
      emblem: f.emblem,
      password: (f.password?.isEmpty ?? true) ? null : f.password,
    );
    final all = [target.id, ...ids];
    final saved = vault.remember(all);
    await vault.move(all, folder.id);
    logChange(vault, movedWords(vault, all, folder.id), saved);
    if (context.mounted) showSnack(context, 'Папка «${folder.displayTitle}»');
  }
}

/// Creates an item of [type] inside [parentId] and opens it.
Future<void> createAndOpen(
  BuildContext context,
  NodeType type,
  String? parentId, {
  String? template,
  Map<String, Object>? preset,
}) async {
  final vault = context.vault;
  if (type == NodeType.folder) {
    final r = await showFolderDialog(context);
    if (r == null) return;
    await vault.createFolder(
      parentId,
      r.name,
      color: r.color,
      emblem: r.emblem,
      password: (r.password?.isEmpty ?? true) ? null : r.password,
    );
    return;
  }
  if (template == 'story') return addStory(context, parentId, preset: preset);
  final n = await vault.createNode(type, parentId, template: template);
  if (preset != null) {
    // Kept at once: left without a word written, it is still a book.
    n.data.addAll(preset);
    await vault.save(n);
  }
  if (!context.mounted) return;
  if (n.isSmart) {
    n.title = 'Умная папка';
    await vault.save(n);
    if (!context.mounted) return;
    if (!await editSmartRule(context, n)) {
      await vault.purge(n.id);
      return;
    }
    if (!context.mounted) return;
    await openNode(context, n);
    return;
  }
  if (isPhrases(n)) {
    n.title = 'Мои слова';
    await vault.save(n);
    if (context.mounted) await openNode(context, n);
    return;
  }
  if (isBoard(n)) {
    n.title = 'Доска';
    await vault.save(n);
    if (context.mounted) await openNode(context, n);
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => EditorScreen(nodeId: n.id, isNew: true)),
  );
  // Only now: an empty one is not kept, and what it is was not known before.
  await takeGiven(vault, n);
}

class CreateOption {
  final NodeType type;
  final String? template;
  final IconData icon;
  final Color color;
  final String label;
  final Map<String, Object>? preset;

  /// Its key when not the kind or template (anime keeps the old 'title').
  final String? id;
  const CreateOption(
    this.type,
    this.template,
    this.icon,
    this.color,
    this.label, [
    this.preset,
    this.id,
  ]);
  String get key => id ?? preset?['kind']?.toString() ?? template ?? type.name;
}

const createOptions = <CreateOption>[
  CreateOption(
    NodeType.folder,
    null,
    Icons.create_new_folder,
    NColors.yellow,
    'Папка',
  ),
  CreateOption(
    NodeType.note,
    null,
    Icons.description,
    Color(0xFFF5F5F5),
    'Заметка',
  ),
  CreateOption(
    NodeType.checklist,
    null,
    Icons.checklist,
    Color(0xFF81C784),
    'Список',
  ),
  CreateOption(
    NodeType.account,
    null,
    Icons.vpn_key,
    Color(0xFFFFB74D),
    'Учётка',
  ),
  CreateOption(
    NodeType.note,
    'card',
    Icons.credit_card,
    Color(0xFF81C784),
    'Банк. карта',
  ),
  CreateOption(
    NodeType.person,
    null,
    Icons.person,
    Color(0xFF7986CB),
    'Человек',
  ),
  CreateOption(
    NodeType.note,
    'title',
    Icons.movie,
    Color(0xFFF06292),
    'Аниме',
    {'kind': 'Аниме'},
    'title',
  ),
  CreateOption(
    NodeType.note,
    'title',
    Icons.import_contacts,
    Color(0xFFFFB74D),
    'Манга / ранобэ',
    {'kind': 'Манга'},
  ),
  CreateOption(
    NodeType.note,
    'title',
    Icons.local_movies,
    Color(0xFF4FC3F7),
    'Фильм / сериал / дорама',
    {'kind': 'Фильм'},
  ),
  CreateOption(
    NodeType.note,
    'title',
    Icons.menu_book,
    Color(0xFFAED581),
    'Книга / фанфик',
    {'kind': 'Книга'},
  ),
  CreateOption(
    NodeType.note,
    'title',
    Icons.sports_esports,
    Color(0xFF7986CB),
    'Игра',
    {'kind': 'Игра'},
  ),
  CreateOption(
    NodeType.note,
    'character',
    Icons.face,
    Color(0xFFBA68C8),
    'Персонаж',
  ),
  CreateOption(
    NodeType.note,
    'group',
    Icons.groups,
    Color(0xFF7986CB),
    'Организация',
  ),
  CreateOption(
    NodeType.note,
    'top',
    Icons.emoji_events,
    Color(0xFFFFB300),
    'Топ',
  ),
  CreateOption(
    NodeType.note,
    'tier',
    Icons.leaderboard,
    Color(0xFFFF7F7F),
    'Тир-лист',
  ),
  CreateOption(
    NodeType.note,
    'technique',
    Icons.auto_fix_high,
    Color(0xFFBA68C8),
    'Техника',
  ),
  CreateOption(
    NodeType.note,
    'location',
    Icons.castle,
    Color(0xFFAED581),
    'Локация',
  ),
  CreateOption(
    NodeType.note,
    'event',
    Icons.flash_on,
    Color(0xFFFF8A65),
    'Событие / бой',
  ),
  CreateOption(
    NodeType.note,
    'creature',
    Icons.pets,
    Color(0xFFA1887F),
    'Существо',
  ),
  CreateOption(
    NodeType.note,
    'item',
    Icons.shield,
    Color(0xFF90CAF9),
    'Предмет',
  ),
  CreateOption(
    NodeType.note,
    'smart',
    Icons.auto_awesome,
    Color(0xFFFFD54F),
    'Умная папка',
  ),
  CreateOption(
    NodeType.note,
    'board',
    Icons.dashboard_customize,
    Color(0xFFFF8A65),
    'Доска',
  ),
  CreateOption(
    NodeType.note,
    'phrases',
    Icons.style,
    Color(0xFF9FA8DA),
    'Набор слов',
  ),
  CreateOption(
    NodeType.note,
    'map',
    Icons.map,
    Color(0xFF4DB6AC),
    'Карта мест',
  ),
  CreateOption(
    NodeType.note,
    'story',
    Icons.auto_stories,
    Color(0xFFCE93D8),
    'Рассказ',
  ),
  CreateOption(
    NodeType.note,
    'recipe',
    Icons.restaurant,
    Color(0xFFFF8A65),
    'Рецепт',
  ),
  CreateOption(NodeType.note, 'wifi', Icons.wifi, Color(0xFF4FC3F7), 'Wi-Fi'),
  CreateOption(
    NodeType.note,
    'doc',
    Icons.badge,
    Color(0xFFBCAAA4),
    'Документ',
  ),
  CreateOption(NodeType.note, 'ecp', Icons.key, Color(0xFF4DB6AC), 'ЭЦП'),
  CreateOption(
    NodeType.note,
    'med',
    Icons.medication,
    Color(0xFFE57373),
    'Лекарство',
  ),
  CreateOption(
    NodeType.note,
    'workout',
    Icons.fitness_center,
    Color(0xFF90A4AE),
    'Тренировка',
  ),
  CreateOption(NodeType.note, 'place', Icons.place, Color(0xFF4DB6AC), 'Место'),
  CreateOption(
    NodeType.note,
    'car',
    Icons.directions_car,
    Color(0xFF90A4AE),
    'Авто',
  ),
];

/// Shown in "+" right away until the user chooses otherwise.
const defaultCreateKeys = [
  'folder',
  'note',
  'checklist',
  'account',
  'card',
  'person',
  'title',
  'character',
  'story',
];

/// Built-in options and the user's own templates.
List<CreateOption> allCreateOptions() => [
  ...createOptions,
  for (final t in customTemplates)
    CreateOption(
      NodeType.note,
      t.id,
      emblemById(t.emblem)?.icon ?? Icons.description,
      Color(t.color ?? 0xFFF5F5F5),
      t.name,
    ),
];

CreateOption? createOptionByKey(String key) {
  for (final o in allCreateOptions()) {
    if (o.key == key) return o;
  }
  return null;
}

/// The "+" menu: (shown right away, under "Ещё"), each in the saved order.
/// Options the settings don't know yet (added in a later version) go to
/// the end of "Ещё".
(List<CreateOption>, List<CreateOption>) arrangeCreateOptions(
  List<String>? shownKeys,
  List<String>? moreKeys,
) {
  final shown = [
    for (final k in shownKeys ?? defaultCreateKeys) ?createOptionByKey(k),
  ];
  final more = [
    for (final k in moreKeys ?? const <String>[])
      if (!(shownKeys ?? defaultCreateKeys).contains(k)) ?createOptionByKey(k),
  ];
  for (final o in allCreateOptions()) {
    if (!shown.any((x) => x.key == o.key) && !more.any((x) => x.key == o.key)) {
      // What came out of «Аниме/фильм/книга» stands next to it.
      final i = _titleFaces.contains(o.key)
          ? shown.indexWhere((x) => x.key == 'title')
          : -1;
      if (i >= 0) {
        var at = i + 1;
        while (at < shown.length && _titleFaces.contains(shown[at].key)) {
          at++;
        }
        shown.insert(at, o);
      } else {
        more.add(o);
      }
    }
  }
  return (shown, more);
}

const _titleFaces = {'Манга', 'Фильм', 'Книга'};

/// Whether "Ещё" in the "+" menu was left open (for this run of the app).
bool _createMoreOpen = false;

@visibleForTesting
void resetCreateMenu() => _createMoreOpen = false;

/// What the «+» of folder [id] makes at once; null = the menu.
CreateOption? plusOf(Vault v, String? id) =>
    createOptionByKey(rulesIn(v, id).plus ?? '');

/// «+»: the folder's own kind of record at once, else the menu.
Future<void> createIn(BuildContext context, String? parentId) async {
  final o = plusOf(context.vault, parentId);
  if (o == null) return showCreateSheet(context, parentId);
  await createAndOpen(
    context,
    o.type,
    parentId,
    template: o.template,
    preset: o.preset,
  );
}

Future<void> showCreateSheet(BuildContext context, String? parentId) async {
  final s = context.vault.settings;
  final (shown, more) = arrangeCreateOptions(s.createItems, s.createMore);
  Widget tile(BuildContext c, CreateOption o) => InkWell(
    key: Key('create_${o.key}'),
    onTap: () => Navigator.pop(c, o),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(o.icon, size: 34, color: o.color),
        const SizedBox(height: 4),
        Flexible(
          child: Text(
            o.label,
            textAlign: TextAlign.center,
            overflow: TextOverflow.fade,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    ),
  );
  Widget grid(BuildContext c, List<CreateOption> list) => GridView.count(
    padding: EdgeInsets.zero,
    physics: const NeverScrollableScrollPhysics(),
    crossAxisCount: 4,
    shrinkWrap: true,
    // Large letters need higher cells.
    childAspectRatio: 0.95 / MediaQuery.textScalerOf(c).scale(1).clamp(1, 2),
    children: [for (final o in list) tile(c, o)],
  );
  final opt = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Expanded, the sheet scrolls, so a swipe down scrolls instead of closing.
    // A drag handle gives a reliable way to swipe the whole sheet away.
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: StatefulBuilder(
        builder: (c, set) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              grid(c, shown),
              ListTile(
                key: const Key('createPhone'),
                leading: const Icon(Icons.phone_android),
                title: const Text('Папка с телефона'),
                subtitle: const Text('манга, манхва, фото, файлы'),
                dense: true,
                onTap: () => Navigator.pop(c, 'phone'),
              ),
              ListTile(
                key: const Key('createWeb'),
                leading: const Icon(Icons.language),
                title: const Text('Фото и файлы с сайта'),
                subtitle: const Text('альбом ВК или страница целиком'),
                dense: true,
                onTap: () => Navigator.pop(c, 'web'),
              ),
              ListTile(
                key: const Key('createScan'),
                leading: const Icon(Icons.document_scanner),
                title: const Text('Снять документ'),
                subtitle: const Text('бумагу в PDF, ровное фото или текст'),
                dense: true,
                onTap: () => Navigator.pop(c, 'scan'),
              ),
              ListTile(
                key: const Key('createInk'),
                leading: const Icon(Icons.draw_outlined),
                title: const Text('Написать от руки'),
                subtitle: const Text('чистый лист: пальцем или стилусом'),
                dense: true,
                onTap: () => Navigator.pop(c, 'ink'),
              ),
              if (more.isNotEmpty)
                InkWell(
                  key: const Key('createMore'),
                  onTap: () => set(() => _createMoreOpen = !_createMoreOpen),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _createMoreOpen
                              ? Icons.expand_less
                              : Icons.expand_more,
                          color: NColors.textDim,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _createMoreOpen ? 'Свернуть' : 'Ещё (${more.length})',
                          style: TextStyle(color: NColors.textDim),
                        ),
                        const Spacer(),
                        TextButton(
                          key: const Key('createSettings'),
                          onPressed: () => Navigator.pop(c, 'settings'),
                          child: const Text('Настроить'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_createMoreOpen) grid(c, more),
            ],
          ),
        ),
      ),
    ),
  );
  if (opt == 'phone' && context.mounted) {
    await addPhoneFolder(context, parentId);
    return;
  }
  if (opt == 'web' && context.mounted) {
    await openWebPhotos(context, parentId: parentId);
    return;
  }
  if (opt == 'scan' && context.mounted) {
    await scanInto(context, parentId: parentId);
    return;
  }
  if (opt == 'ink' && context.mounted) {
    await openInk(context, parentId: parentId);
    return;
  }
  if (opt == 'settings' && context.mounted) {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const CreateSettingsScreen()),
    );
    return;
  }
  if (opt is CreateOption && context.mounted) {
    await createAndOpen(
      context,
      opt.type,
      parentId,
      template: opt.template,
      preset: opt.preset,
    );
  }
}

/// Long-press menu for an item. [onSelect] enables "select several";
/// [inside]: called from the open folder itself.
Future<void> showItemActions(
  BuildContext context,
  Node node, {
  VoidCallback? onSelect,
  bool inside = false,
}) async {
  final vault = context.vault;
  final services = context.services;
  // Shown once known: the menu itself opens at once.
  final kept = !node.isSmart
      ? services.appDir().then((d) => exportOf(d, node.id))
      : null;
  Map<String, Widget> lines(BuildContext c) => {
    // A title being watched: the next episode right from the list.
    if (node.data['template'] == 'title' &&
        node.hasEpisodes &&
        !allDone(node) &&
        !readWhole(node) &&
        node.str('status') != 'Может быть')
      'plusOne': _action(
        c,
        'plusOne',
        Icons.add_circle_outline,
        '+1: ${episodeLabel(node, nextEpisode(node))}',
      ),
    if (!inside) 'open': _action(c, 'open', Icons.open_in_new, 'Открыть'),
    'rename': _action(
      c,
      'rename',
      Icons.edit,
      node.isFolder ? 'Изменить папку' : 'Переименовать',
    ),
    'tags': _action(
      c,
      'tags',
      Icons.label_outline,
      node.tags.isEmpty ? 'Теги' : 'Теги · ${node.tags.length}',
    ),
    if (!node.isFolder && node.type == NodeType.note && node.template == null)
      'rating': _action(
        c,
        'rating',
        Icons.star_half,
        node.rating == 0 ? 'Поставить оценку' : 'Оценка · ${node.shownRating}',
      ),
    if (node.isFolder || node.type == NodeType.note)
      'reminder': _action(
        c,
        'reminder',
        Icons.alarm,
        node.reminder == null ? 'Напоминание' : 'Изменить напоминание',
      ),
    if (node.isFolder)
      'about': _action(c, 'about', Icons.notes, 'Описание папки'),
    if (!node.isFolder)
      'icon': _action(c, 'icon', Icons.palette, 'Значок и цвет'),
    'age': _action(
      c,
      'age',
      Icons.eighteen_up_rating_outlined,
      switch (vault.media.ageNotes[node.id]) {
        null => 'Возраст',
        final a => 'Возраст · ${a.label}',
      },
    ),
    'info': _action(c, 'info', Icons.info_outline, 'Сведения'),
    if (node.isFolder)
      'clean': _action(
        c,
        'clean',
        Icons.cleaning_services_outlined,
        'Освободить место, кроме избранного',
      ),
    if (node.isFolder || node.attachments.any(canShrink))
      'shrink': _action(
        c,
        'shrink',
        Icons.compress,
        node.isFolder ? 'Сжать фото и видео внутри' : 'Сжать фото и видео',
      ),
    if (node.isFolder || node.attachments.any((a) => a.hasBlob))
      'same': _action(
        c,
        'same',
        Icons.filter_none,
        node.isFolder
            ? 'Найти одинаковые файлы внутри'
            : 'Найти одинаковые файлы',
      ),
    if (node.isFolder && !node.isSmart)
      'authorAll': _action(
        c,
        'authorAll',
        Icons.edit_note,
        'Общие данные для всего внутри',
      ),
    if (node.isFolder && hasShikiAnime(vault, node.id))
      'shikiRefresh': _action(
        c,
        'shikiRefresh',
        Icons.sync,
        'Обновить из Shikimori',
      ),
    'star': _action(
      c,
      'star',
      node.starred ? Icons.star_border : Icons.star,
      node.starred ? 'Убрать из избранного' : 'В избранное',
    ),
    'pin': _action(
      c,
      'pin',
      Icons.push_pin,
      node.pinned ? 'Открепить' : 'Закрепить сверху',
    ),
    if (node.isFolder)
      'universe': _action(
        c,
        'universe',
        Icons.public,
        node.data['universe'] == true
            ? 'Обычная папка (не вселенная)'
            : 'Сделать вселенной (тайтлы, древа…)',
      ),
    if (!node.isSmart)
      'packOut': _action(
        c,
        'packOut',
        Icons.ios_share,
        'Выгрузить в файл (с паролем)',
      ),
    if (kept != null)
      'packLast': FutureBuilder<ExportedPack?>(
        future: kept,
        builder: (c2, snap) {
          final p = snap.data;
          if (p == null) return const SizedBox.shrink();
          return _action(
            c,
            'packLast',
            Icons.folder_zip,
            'Выгруженный файл (хранится ещё '
                '${p.expires.difference(DateTime.now()).inHours} ч)',
          );
        },
      ),
    if (!node.isSmart)
      'pdf': _action(
        c,
        'pdf',
        Icons.picture_as_pdf,
        node.isFolder ? 'Сохранить всё в PDF' : 'Сохранить в PDF',
      ),
    if (node.isFolder)
      'packIn': _action(
        c,
        'packIn',
        Icons.download,
        'Загрузить папку из файла сюда',
      ),
    if (node.isFolder)
      'phoneIn': _action(
        c,
        'phoneIn',
        Icons.phone_android,
        'Добавить папку с телефона',
      ),
    if (sitesOf(node).isNotEmpty)
      'siteNew': _action(c, 'siteNew', Icons.sync, 'Проверить новое на сайте'),
    if (canWatch(vault, node))
      'siteWatch': _action(
        c,
        'siteWatch',
        Icons.schedule,
        WebWatch.of(node) == null
            ? 'Проверять новые главы по расписанию'
            : 'Новые главы: ${WebWatch.of(node)!.words}',
      ),
    if (node.isFolder && phoneFoldersOf(node).isNotEmpty)
      'phoneNew': _action(
        c,
        'phoneNew',
        Icons.sync,
        'Проверить новое в папке телефона',
      ),
    if (!node.isFolder && !node.isSmart && node.template != null)
      'compare': _action(c, 'compare', Icons.compare_arrows, 'Сравнить с…'),
    'move': _action(c, 'move', Icons.drive_file_move, 'Переместить'),
    'copy': _action(c, 'copy', Icons.copy, 'Создать копию'),
    if (onSelect != null)
      'select': _action(c, 'select', Icons.checklist_rtl, 'Выбрать несколько'),
    'delete': _action(
      c,
      'delete',
      Icons.delete,
      'Удалить',
      color: NColors.danger,
    ),
  };
  var open = false;
  final action = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => StatefulBuilder(
      builder: (c, set) {
        final all = lines(c);
        final (now, more) = splitMenu(OwnMenu.hold, vault.settings, {
          ...all.keys,
        });
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    node.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_pathLabel(vault, node)),
                ),
                const Divider(height: 1),
                for (final id in now) all[id]!,
                if (open)
                  for (final id in more) all[id]!,
                ListTile(
                  key: const Key('actionMore'),
                  leading: Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    color: NColors.textDim,
                  ),
                  title: Text(
                    open ? 'Свернуть' : 'Ещё',
                    style: TextStyle(color: NColors.textDim),
                  ),
                  trailing: TextButton(
                    key: const Key('actionOrder'),
                    onPressed: () => Navigator.pop(c, '#order'),
                    child: const Text('Настроить'),
                  ),
                  onTap: () => set(() => open = !open),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case '#order':
      openMenuOrder(context, OwnMenu.hold);
    case 'phoneIn':
      await addPhoneFolder(context, node.id);
    case 'siteNew':
      await checkSite(context, node);
    case 'siteWatch':
      await editWatch(context, node);
    case 'phoneNew':
      await checkPhoneFolder(context, node);
    case 'plusOne':
      final i = nextEpisode(node);
      final saved = jsonClone(node.data);
      toggleWatched(node, i);
      await vault.save(node);
      Toasts.instance.show(
        '${episodeLabel(node, i)} ✓',
        action: ToastAction('ОТМЕНИТЬ', () async {
          node.data = jsonClone(saved);
          await vault.save(node);
        }),
      );
    case 'open':
      await openNode(context, node);
    case 'rename':
      if (node.isFolder) {
        await editFolder(context, node);
      } else {
        final t = await promptText(context, 'Название', initial: node.title);
        if (t != null) await vault.rename(node.id, t);
      }
    case 'tags':
      await editTags(context, node);
    case 'rating':
      await rateNote(context, node);
    case 'reminder':
      await setReminder(context, node);
    case 'about':
      await editFolderAbout(context, node);
    case 'icon':
      if (await pickNoteIcon(context, node)) await vault.save(node);
    case 'age':
      await markAgeOfNotes(context, [node]);
    case 'info':
      if (node.isFolder) {
        await showSelectionInfo(context, [node.id], title: node.displayTitle);
      } else {
        await showNoteInfo(context, node);
      }
    case 'clean':
      await openFolderClean(context, [node.id]);
    case 'shrink':
      await openFolderShrink(context, [node.id]);
    case 'authorAll':
      await openCommonData(context, [node.id]);
    case 'same':
      await openSimilar(context, [node.id]);
    case 'packLast':
      await openExports(context, folderId: node.id);
    case 'shikiRefresh':
      await runLibraryRefresh(
        context,
        only: selectionContents(vault, [node.id]),
      );
    case 'star':
      await vault.toggleStar(node.id);
    case 'pin':
      await vault.togglePin(node.id);
    case 'universe':
      if (node.data['universe'] == true) {
        node.data.remove('universe');
      } else {
        node.data['universe'] = true;
      }
      await vault.save(node);
    case 'packOut':
      await exportFolderFlow(context, node);
    case 'packIn':
      await importFolderFlow(context, node.id);
    case 'pdf':
      await sharePdf(context, node);
    case 'compare':
      await compareWith(context, node);
    case 'move':
      await moveItems(context, [node.id]);
    case 'copy':
      await vault.duplicate(node.id);
      if (context.mounted) showSnack(context, 'Копия создана');
    case 'select':
      onSelect?.call();
    case 'delete':
      await deleteItems(context, [node.id]);
  }
}

/// Tags of a note or a folder; those used elsewhere are offered.
Future<void> editTags(BuildContext context, Node node) async {
  final v = context.vault;
  final picked = await tagDialog(
    context,
    title: 'Теги',
    options: knownTags(v),
    current: node.tags,
  );
  if (picked == null) return;
  node.tags = picked;
  await v.save(node);
}

/// Tags of photos, videos and other files; of several, those they share.
/// Returns whether anything was chosen.
Future<bool> editFileTags(BuildContext context, List<Attachment> files) async {
  final v = context.vault;
  final had = commonTags(files);
  final got = await tagDialog(
    context,
    title: files.length == 1 ? 'Теги' : 'Теги на выбранные: ${files.length}',
    options: knownTags(v),
    current: had,
  );
  if (got == null) return false;
  await tagFiles(
    v,
    {for (final a in files) a.id},
    add: got.where((t) => !had.contains(t)),
    drop: had.where((t) => !got.contains(t)),
  );
  return true;
}

Future<void> rateNote(BuildContext context, Node node) async {
  final v = context.vault;
  final r = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              node.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(c).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (var i = 1; i <= 11; i++)
                  ChoiceChip(
                    key: Key('rate_$i'),
                    label: Text('$i'),
                    selected: node.shownRating == i,
                    onSelected: (_) => Navigator.pop(c, i),
                  ),
              ],
            ),
            if (node.rating != 0)
              TextButton(
                key: const Key('rate_0'),
                onPressed: () => Navigator.pop(c, 0),
                child: const Text('УБРАТЬ ОЦЕНКУ'),
              ),
          ],
        ),
      ),
    ),
  );
  if (r == null) return;
  r == 0 ? node.data.remove('rating') : node.data['rating'] = r;
  await v.save(node);
  afterRating(v, node);
}

///
/// With none yet, [repeat] and [text] are offered.
Future<void> setReminder(
  BuildContext context,
  Node node, {
  Repeat repeat = Repeat.none,
  String text = '',
}) async {
  final v = context.vault, services = context.services;
  final r = await editReminder(context, node, repeat: repeat, text: text);
  if (r == null) return;
  node.reminder = r.reminder;
  await v.save(node);
  if (r.reminder == null) return;
  if (!await services.requestNotificationPermission() && context.mounted) {
    showSnack(
      context,
      'Уведомления запрещены: разрешите их для Notty в настройках телефона',
    );
  }
}

/// What a folder is about: seen above what is in it.
Future<void> editFolderAbout(BuildContext context, Node node) async {
  final v = context.vault;
  final t = await promptText(
    context,
    'Описание папки',
    initial: node.text,
    hint: 'О чём она, что с ней делать',
    multiline: true,
  );
  if (t == null || t.trim() == node.text) return;
  node.text = t.trim();
  await v.save(node);
}

Widget _action(
  BuildContext c,
  String id,
  IconData icon,
  String label, {
  Color? color,
}) => ListTile(
  key: Key('action_$id'),
  leading: Icon(icon, color: color),
  title: Text(label, style: TextStyle(color: color)),
  onTap: () => Navigator.pop(c, id),
);

String _pathLabel(Vault v, Node n) {
  final p = v.path(n.parentId).map((x) => x.displayTitle).toList();
  return p.isEmpty ? 'Главная' : p.join(' / ');
}

String pathLabel(Vault v, Node n) => _pathLabel(v, n);

Future<void> editFolder(BuildContext context, Node folder) async {
  final vault = context.vault;
  if (!await ensureFolderOpen(context, vault, folder)) return;
  if (!context.mounted) return;
  final r = await showFolderDialog(context, existing: folder);
  if (r == null) return;
  final saved = vault.remember([folder.id]);
  final was = folder.displayTitle;
  folder.title = r.name;
  folder.data['color'] = r.color;
  if (r.emblem == null) {
    folder.data.remove('emblem');
  } else {
    folder.data['emblem'] = r.emblem;
  }
  r.rules?.writeTo(folder);
  await vault.save(folder);
  logChange(
    vault,
    was == folder.displayTitle
        ? 'Вид папки «$was»'
        : 'Папка: «$was» → «${folder.displayTitle}»',
    saved,
  );
  if (r.password != null) await vault.setFolderPassword(folder.id, r.password);
}

/// "Сделано — ОТМЕНИТЬ" for a few seconds after a change to several notes.
void undoToast(
  BuildContext context,
  String message,
  Map<String, Map<String, dynamic>> saved, {
  String? log,
}) {
  final vault = context.vault;
  final entry = logChange(vault, log ?? message, saved);
  Toasts.instance.show(
    message,
    action: ToastAction('ОТМЕНИТЬ', () async {
      await vault.putBack(saved);
      forgetChange(vault, entry);
    }),
  );
}

Future<void> moveItems(BuildContext context, List<String> ids) async {
  final vault = context.vault;
  final r = await pickFolder(context, vault, moving: ids.toSet());
  if (r == null) return;
  final saved = vault.remember(ids);
  try {
    await vault.move(ids, r.$2);
    final given = _givenWords(await giveMoved(vault, ids, saved));
    if (context.mounted) {
      undoToast(
        context,
        'Перемещено: ${ids.length}$given',
        saved,
        log: movedWords(vault, ids, r.$2),
      );
    }
  } on VaultException catch (e) {
    if (context.mounted) showSnack(context, e.message);
  }
}

Future<void> deleteItems(BuildContext context, List<String> ids) async {
  final vault = context.vault;
  final nodes = ids.map(vault.get).whereType<Node>().toList();
  if (nodes.isEmpty) return;
  final folders = nodes.where((n) => n.isFolder).toList();
  final loved = lovedIn(vault, nodes);
  final title = nodes.length > 1
      ? 'Удалить ${nodes.length} шт.?'
      : nodes.first.isFolder
      ? 'Удалить папку «${nodes.first.displayTitle}»?'
      : 'Удалить «${nodes.first.displayTitle}»?';
  final message =
      '${folders.isEmpty ? '' : 'Всё содержимое тоже попадёт в корзину. '}'
      'Восстановить можно в течение ${vault.settings.trashDays} дней.'
      '${vault.agesHideIn(ids) ? '\n\n$agesInside удалится тоже.' : ''}';
  // Files inside that other notes show too.
  final inside = <String, Node>{
    for (final n in nodes)
      for (final x in n.isFolder ? vault.notesUnder(n.id) : [n])
        if (!vault.isHidden(x) && !vault.isClosed(x)) x.id: x,
  };
  final shared = SharedFiles.of(vault, [
    for (final n in inside.values)
      for (final a in n.attachments) (n, a),
  ]);
  var also = const <(Node, Attachment)>[];
  if (!shared.isEmpty) {
    final r = await askShared(
      context,
      shared,
      title: title,
      message: message,
      node: true,
      here: folders.isEmpty && nodes.length == 1
          ? 'Удалить только эту заметку'
          : 'Удалить только выбранное',
      loved: loved.length,
    );
    if (r == null) return;
    if (r == DeleteFrom.everywhere) also = shared.rest;
  } else if (folders.isNotEmpty || loved.isNotEmpty || vault.agesHideIn(ids)) {
    final ok = await confirmLoved(
      context,
      title,
      loved: loved,
      message: message,
    );
    if (!ok) return;
  }
  await vault.trashAttachments(also);
  for (final n in nodes) {
    await vault.trash(n.id);
  }
  if (!context.mounted) return;
  Toasts.instance.show(
    nodes.length == 1
        ? 'Удалено: ${nodes.first.displayTitle}'
        : 'Удалено: ${nodes.length} шт.',
    color: NColors.danger,
    action: ToastAction('ОТМЕНА', () async {
      for (final n in nodes) {
        await vault.restore(n.id);
      }
      final gone = {for (final (n, a) in also) (n.id, a.id)};
      if (gone.isEmpty) return;
      await vault.restoreAll([
        for (final t in vault.media.trash)
          if (gone.contains((t.nodeId, t.attachment.id))) t,
      ]);
    }),
  );
}
