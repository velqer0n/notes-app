import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../part_lock.dart';
import '../compare/compare_screen.dart';
import '../video_shrink.dart' show openShrink;
import '../../core/natural_sort.dart';
import '../../data/media_library.dart';
import '../../data/media_tags.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../../editor/photo_sets.dart';
import '../../editor/video_editor_screen.dart';
import '../app_scope.dart';
import '../frames/framed_grid.dart';
import '../frames/frames.dart';
import '../frames/sort_frames_screen.dart';
import '../manga/make_comic.dart' show canBeComic, makeComic;
import '../dialogs/dialogs.dart';
import '../../data/trash_rules.dart';
import '../trash_filter_ui.dart';
import '../theme.dart';
import 'attachments_view.dart';
import 'media_gallery.dart';
import 'media_grid.dart';
import 'media_notes.dart';
import 'pinch.dart';
import 'similar_media.dart';
import 'sounds_tab.dart';
import 'video_view.dart';
import 'quiet_builder.dart';
import '../loved.dart';
import '../navigation.dart' show editFileTags;
import '../photo_translate.dart' show translateMedia;
import '../folder_pack_ui.dart' show exportAlbumFlow;
import '../pdf/scan.dart' show albumToPdf;
import '../who/photo_search.dart';
import '../who/who_pick.dart';
import '../who/who_screen.dart';
import '../ages/age_mark.dart';
import '../ages/prove.dart';
import '../../data/age_states.dart';
import '../ages/age_chip.dart';
import 'media_facts.dart';

/// Every photo and video of the vault (sounds with [audio]), outside the
/// trash, locked folders and hidden albums that are not open.
List<MediaItem> allMedia(
  Vault v, {
  bool audio = false,
  bool hiddenOnly = false,
}) {
  final hidden = v.hiddenMedia;
  final off = v.media.hidden;
  return [
    for (final n in v.all)
      if (!n.isFolder && !v.isHidden(n) && !v.isClosed(n))
        for (final a in n.attachments)
          if ((a.kind == AttachmentKind.image ||
                  a.kind == AttachmentKind.video ||
                  (audio && a.kind == AttachmentKind.audio)) &&
              !hidden.contains(a.id) &&
              off.contains(a.id) == hiddenOnly)
            (n, a),
  ];
}

/// Each file once: it may stand in several notes. The first one stays.
List<MediaItem> eachOnce(Iterable<MediaItem> items) {
  final seen = <String>{};
  return [
    for (final it in items)
      if (seen.add(it.$2.id)) it,
  ];
}

/// How the gallery is ordered, and so grouped.
enum GallerySort {
  added('По дате добавления'),
  note('По заметкам'),
  episode('По сериям'),
  size('По размеру'),
  name('По названию');

  final String label;
  const GallerySort(this.label);
}

/// What the headings of a gallery by date stand for.
enum DateSplit {
  day('По дням'),
  month('По месяцам'),
  year('По годам');

  final String label;
  const DateSplit(this.label);

  /// The one chosen, for every gallery and list of sounds.
  static DateSplit of(BuildContext context) =>
      values.asNameMap()[context.app.settings.views['dateSplit']] ?? day;

  /// «Сегодня», «Вчера», «Позавчера», «24 декабря, чт»; «Декабрь 2026»; «2026».
  String title(DateTime at, DateTime now) {
    final d = at.toLocal(), n = now.toLocal();
    switch (this) {
      case year:
        return '${d.year}';
      case month:
        return _cap(DateFormat('LLLL y', 'ru').format(d));
      case day:
        // By the calendar: a day of a clock change has other than 24 hours.
        final ago = DateTime.utc(
          n.year,
          n.month,
          n.day,
        ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
        return switch (ago) {
          0 => 'Сегодня',
          1 => 'Вчера',
          2 => 'Позавчера',
          _ => DateFormat(
            d.year == n.year ? 'd MMMM, EE' : 'd MMMM y',
            'ru',
          ).format(d),
        };
    }
  }
}

/// The choice of [DateSplit] at the end of a menu of orders.
List<PopupMenuEntry<T>> dateSplitItems<T>(
  BuildContext context,
  T Function(DateSplit s) value, {
  required bool byDate,
}) => [
  const PopupMenuDivider(),
  PopupMenuItem(
    enabled: false,
    height: 32,
    child: Text(
      'Заголовки по дате',
      style: TextStyle(color: NColors.textDim, fontSize: 12),
    ),
  ),
  for (final s in DateSplit.values)
    CheckedPopupMenuItem(
      key: Key('dateSplit_${s.name}'),
      value: value(s),
      checked: byDate && DateSplit.of(context) == s,
      child: Text(s.label),
    ),
];

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// «1,8 ГБ»: all of [items] together, each file once.
String mediaSize(List<MediaItem> items) => formatSize(
  {for (final it in items) it.$2.id: it.$2.size}.values
      .fold(0, (a, b) => a + b),
);

/// Whether [q] (small letters) is in the name of [it], what is written
/// about it or the name of its note.
bool mediaMatches(MediaItem it, String q) =>
    q.isEmpty ||
    it.$2.name.toLowerCase().contains(q) ||
    it.$2.caption.toLowerCase().contains(q) ||
    (q.length > 1 || !q.startsWith('#')) &&
        tagFits(it.$2, q.startsWith('#') ? q.substring(1) : q) ||
    it.$1.displayTitle.toLowerCase().contains(q);

String _sizeGroup(int bytes) {
  const steps = [100, 50, 20, 10, 5, 1];
  final mb = bytes / 1000000;
  for (final (i, x) in steps.indexed) {
    if (mb >= x) return i == 0 ? 'Больше $x МБ' : '$x–${steps[i - 1]} МБ';
  }
  return 'Меньше 1 МБ';
}

/// Sorts [items] and says the heading of each, as [sort] wants.
(List<MediaItem>, String? Function(MediaItem)?) sortMedia(
  List<MediaItem> items,
  GallerySort sort, [
  DateSplit split = DateSplit.month,
]) {
  final l = [...items];
  switch (sort) {
    case GallerySort.added:
      l.sort((a, b) => b.$2.createdAt.compareTo(a.$2.createdAt));
      final now = DateTime.now();
      return (l, (it) => split.title(it.$2.createdAt, now));
    case GallerySort.note:
      // The place of each, kept inside its note.
      final at = {for (final (i, it) in items.indexed) it: i};
      l.sort((a, b) {
        final t = naturalCompare(a.$1.displayTitle, b.$1.displayTitle);
        if (t != 0) return t;
        // Two notes of one name stay apart.
        final n = a.$1.id.compareTo(b.$1.id);
        return n != 0 ? n : at[a]!.compareTo(at[b]!);
      });
      return (l, (it) => it.$1.displayTitle);
    case GallerySort.episode:
      int ep(MediaItem it) => episodeOf(it.$2) ?? 1 << 20;
      l.sort((a, b) {
        final e = ep(a).compareTo(ep(b));
        return e != 0 ? e : naturalCompare(a.$2.name, b.$2.name);
      });
      return (
        l,
        (it) =>
            episodeOf(it.$2) == null ? 'Другое' : 'Серия ${episodeOf(it.$2)}',
      );
    case GallerySort.size:
      l.sort((a, b) => b.$2.size.compareTo(a.$2.size));
      return (l, (it) => _sizeGroup(it.$2.size));
    case GallerySort.name:
      l.sort((a, b) => naturalCompare(a.$2.name, b.$2.name));
      return (l, null);
  }
}

/// «Звук из видео»: the sound of each video as an ordinary audio of the
/// same note, next to it; the video stays as it is.
Future<void> extractAudio(BuildContext context, List<MediaItem> videos) async {
  final vault = context.vault;
  final services = context.services;
  final list = [
    for (final it in videos)
      if (it.$2.kind == AttachmentKind.video) it,
  ];
  if (list.isEmpty) return;
  Toasts.instance.show(
    list.length == 1 ? 'Достаю звук…' : 'Достаю звук: ${list.length}…',
  );
  var ok = 0, silent = 0, failed = 0;
  final dir = await services.tempDir();
  for (final (n, a) in list) {
    if (!context.mounted) return;
    final src = await decryptToTemp(context, a);
    final out = File('${dir.path}/${a.id}_sound.m4a');
    final r = await services.videoAudio(src.path, out);
    if (r == 'ok') {
      final base = a.name.replaceFirst(RegExp(r'\.\w+$'), '');
      await vault.addFileAttachment(
        n,
        out,
        kind: AttachmentKind.audio,
        name: '$base (звук).m4a',
      );
      ok++;
    } else if (r == 'none') {
      silent++;
    } else {
      failed++;
    }
  }
  Toasts.instance.show(
    [
      if (ok > 0)
        ok == 1 ? 'Звук добавлен рядом с видео' : 'Звук добавлен: $ok',
      if (silent > 0) 'Без звука: $silent',
      if (failed > 0) 'Не вышло: $failed',
    ].join('\n'),
  );
}

/// The bar while tiles are picked: what can be done with them.
PreferredSizeWidget mediaSelectionBar(
  BuildContext context,
  MediaSelection sel,
  List<MediaItem> items, {
  MediaAlbum? album,
  bool hiddenSet = false,
  String? who,
}) {
  // By notes a file shows under each: it is still one picked.
  final picked = eachOnce(sel.of(items));
  final vault = context.vault;
  final allFav =
      picked.isNotEmpty &&
      picked.every((it) => vault.media.favorites.contains(it.$2.id));
  final videos = picked.where((it) => it.$2.kind == AttachmentKind.video);
  return AppBar(
    key: const Key('pickBar'),
    leading: IconButton(
      tooltip: 'Отменить выбор',
      icon: const Icon(Icons.close),
      onPressed: sel.clear,
    ),
    title: Column(
      children: [
        // The number is never cut off, however many buttons stand by it.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('Выбрано ${picked.length}'),
        ),
        // How much room it would give back.
        Text(
          mediaSize(picked),
          style: TextStyle(color: NColors.textDim, fontSize: 12),
        ),
      ],
    ),
    actions: [
      IconButton(
        key: const Key('pickAll'),
        tooltip: 'Выбрать все',
        icon: const Icon(Icons.select_all),
        onPressed: () => pickAllBut(vault, sel, items),
      ),
      IconButton(
        key: const Key('pickFavorite'),
        tooltip: allFav ? 'Убрать из избранного' : 'В избранное',
        icon: Icon(allFav ? Icons.favorite : Icons.favorite_border),
        onPressed: () async {
          for (final it in picked) {
            final has = vault.media.favorites.contains(it.$2.id);
            if (has == allFav) {
              allFav
                  ? vault.media.favorites.remove(it.$2.id)
                  : vault.media.favorites.add(it.$2.id);
            }
          }
          await vault.saveMedia();
        },
      ),
      IconButton(
        key: const Key('pickAlbum'),
        tooltip: 'В альбом',
        icon: const Icon(Icons.photo_album_outlined),
        onPressed: () async {
          // Done with these: the next hold starts a new pick.
          if (await pickAlbumFor(context, picked)) sel.clear();
        },
      ),
      PopupMenuButton<String>(
        key: const Key('pickMore'),
        onSelected: (v) async {
          switch (v) {
            case 'info':
              // They stay picked: looked at and gone on with.
              return showMediaFacts(context, picked);
            case 'download':
              await downloadAttachments(context, [
                for (final it in picked) it.$2,
              ]);
            case 'share':
              await shareAttachment(context, picked.single.$2);
            case 'shrink':
              await openShrink(context, picked);
            case 'compare':
              await compareMedia(context, picked[0], picked[1]);
            case 'sound':
              await extractAudio(context, picked);
            case 'cover':
              album!.cover = picked.single.$2.id;
              await vault.saveMedia();
            case 'hide':
              vault.media.hidden.addAll([for (final it in picked) it.$2.id]);
              await vault.saveMedia();
              Toasts.instance.show(
                'Скрыто из галереи: ${picked.length}. В заметках осталось; '
                'вернуть — «Альбомы › Скрытые»',
              );
            case 'unhide':
              vault.media.hidden.removeAll([for (final it in picked) it.$2.id]);
              await vault.saveMedia();
              Toasts.instance.show('Снова в галерее: ${picked.length}');
            case 'out':
              final ids = {for (final it in picked) it.$2.id};
              await vault.takeFromAlbum(album!, ids);
              Toasts.instance.show('Убрано из альбома: ${ids.length}');
            case 'tags':
              if (!await editFileTags(context, [
                for (final it in picked) it.$2,
              ])) {
                return;
              }
            case 'age':
              if (!await markAgeFor(context, [
                for (final it in picked) it.$2,
              ])) {
                return;
              }
            case 'who':
              if (!await markWhoFor(context, picked)) return;
            case 'notWho':
              final ids = {for (final it in picked) it.$2.id};
              await vault.markWho(ids, who!, on: false);
              // Not offered again right away.
              await vault.notWho(ids, who);
              Toasts.instance.show(
                'Отметка снята: ${ids.length}',
                action: ToastAction(
                  'ОТМЕНИТЬ',
                  () => unawaited(vault.markWho(ids, who)),
                ),
              );
            case 'frames':
              if (!await framesMenu(context, picked)) return;
            case 'comic':
              if (!await makeComic(context, eachOnce(sel.inOrder(items)))) {
                return;
              }
            case 'words':
              await translateMedia(context, [
                for (final it in picked)
                  if (it.$2.kind == AttachmentKind.image) it,
              ]);
            case 'look':
              if (!await lookForAll(context, picked)) return;
            case 'collage':
              if (await makeCollage(context, picked) == null) return;
            case 'join':
              if (await joinMedia(context, sel.inOrder(items)) == null) return;
            case 'trash':
              if (!await trashFromGallery(context, picked)) return;
            case 'note':
              if (!await addMediaToNotes(context, [
                for (final it in picked) it.$2,
              ])) {
                return;
              }
          }
          sel.clear();
        },
        itemBuilder: (c) => [
          const PopupMenuItem(
            key: Key('pickInfo'),
            value: 'info',
            child: Text('Сведения'),
          ),
          const PopupMenuItem(
            key: Key('pickNote'),
            value: 'note',
            child: Text('Добавить в заметку'),
          ),
          const PopupMenuItem(
            key: Key('pickTags'),
            value: 'tags',
            child: Text('Теги'),
          ),
          const PopupMenuItem(
            key: Key('pickAge'),
            value: 'age',
            child: Text('Возраст'),
          ),
          const PopupMenuItem(
            key: Key('pickWho'),
            value: 'who',
            child: Text('Кто на фото'),
          ),
          if (videos.length < picked.length)
            const PopupMenuItem(
              key: Key('pickWords'),
              value: 'words',
              child: Locked({
                Needs.pages,
                Needs.translate,
              }, child: Text('Перевести надписи')),
            ),
          if (canFrames(picked))
            const PopupMenuItem(
              key: Key('pickFrames'),
              value: 'frames',
              child: Text('Вариации и группы'),
            ),
          if (canBeComic(picked))
            const PopupMenuItem(
              key: Key('pickComic'),
              value: 'comic',
              child: Text('Собрать в комикс'),
            ),
          if (who != null)
            PopupMenuItem(
              key: const Key('pickNotWho'),
              value: 'notWho',
              child: Text('Это не ${vault.whoName(who) ?? 'он'}'),
            ),
          if (videos.isEmpty &&
              picked.length > 1 &&
              picked.length <= collageMost)
            const PopupMenuItem(
              key: Key('pickCollage'),
              value: 'collage',
              child: Text('Коллаж'),
            ),
          if (picked.length > 1)
            const PopupMenuItem(
              key: Key('pickJoin'),
              value: 'join',
              child: Text('Склеить в видео'),
            ),
          if (videos.length < picked.length)
            const PopupMenuItem(
              key: Key('pickLook'),
              value: 'look',
              child: Text('Фильтр на фото'),
            ),
          const PopupMenuItem(value: 'download', child: Text('Скачать')),
          if (picked.length == 1)
            const PopupMenuItem(value: 'share', child: Text('Поделиться')),
          if (picked.length == 2 && picked[0].$2.kind == picked[1].$2.kind)
            const PopupMenuItem(
              key: Key('pickCompare'),
              value: 'compare',
              child: Text('Сравнить'),
            ),
          if (videos.isNotEmpty)
            PopupMenuItem(
              key: const Key('pickShrink'),
              value: 'shrink',
              child: Text(
                videos.length == 1
                    ? 'Сжать видео'
                    : 'Сжать видео (${videos.length})',
              ),
            ),
          if (videos.isNotEmpty)
            PopupMenuItem(
              key: const Key('pickSound'),
              value: 'sound',
              child: Text(
                videos.length == 1
                    ? 'Сохранить звук из видео'
                    : 'Сохранить звук из видео (${videos.length})',
              ),
            ),
          PopupMenuItem(
            key: Key(hiddenSet ? 'pickUnhide' : 'pickHide'),
            value: hiddenSet ? 'unhide' : 'hide',
            child: Text(hiddenSet ? 'Вернуть в галерею' : 'Скрыть из галереи'),
          ),
          if (album != null && picked.length == 1)
            const PopupMenuItem(
              value: 'cover',
              child: Text('Сделать обложкой альбома'),
            ),
          if (album != null)
            const PopupMenuItem(
              key: Key('pickOut'),
              value: 'out',
              child: Text('Убрать из альбома'),
            ),
          PopupMenuItem(
            key: const Key('pickTrash'),
            value: 'trash',
            child: Text('В корзину', style: TextStyle(color: NColors.danger)),
          ),
        ],
      ),
    ],
  );
}

/// «Галерея» in the side menu: every photo and video of the notes in one
/// place, and albums — own ones and those made by themselves.
class GalleryHome extends StatefulWidget {
  const GalleryHome({super.key});

  @override
  State<GalleryHome> createState() => _GalleryHomeState();
}

class _GalleryHomeState extends State<GalleryHome>
    with SingleTickerProviderStateMixin {
  // Kept while the app runs, like a phone's gallery.
  static int _tabIndex = 0;
  GallerySort get _sort =>
      GallerySort.values.asNameMap()[context.app.settings.views['gallery']] ??
      GallerySort.added;
  static String _kind = 'all';
  static bool _fav = false;
  static AgeState? _age;

  late final TabController _tab = TabController(
    length: 3,
    vsync: this,
    initialIndex: _tabIndex,
  )..addListener(_turned);

  /// Another tab: what was picked here is let go, and the bar changes.
  void _turned() {
    if (_tab.index == _tabIndex) return;
    _tabIndex = _tab.index;
    _sel.clear();
    setState(() {});
  }

  final _sel = MediaSelection();
  final _query = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    _tab.dispose();
    _sel.dispose();
    _query.dispose();
    super.dispose();
  }

  List<MediaItem> _filter(Vault v) {
    final q = _query.text.trim().toLowerCase();
    return [
      for (final it in allMedia(v))
        if ((_kind == 'all' ||
                (_kind == 'photo' && it.$2.kind == AttachmentKind.image) ||
                (_kind == 'video' && it.$2.kind == AttachmentKind.video)) &&
            (!_fav || v.media.favorites.contains(it.$2.id)) &&
            (_age == null || ageStateOf(v, it.$1, it.$2) == _age) &&
            mediaMatches(it, q))
          it,
    ];
  }

  Widget _chip(String label, String kind) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      key: Key('galleryKind_$kind'),
      label: Text(label),
      selected: _kind == kind,
      onSelected: (_) => setState(() => _kind = kind),
    ),
  );

  PreferredSizeWidget _bar(BuildContext context) => AppBar(
    title: _searching
        ? TextField(
            key: const Key('gallerySearch'),
            controller: _query,
            autofocus: true,
            decoration: InputDecoration(
              hintText: _tab.index == 1
                  ? 'Название альбома'
                  : 'Название или заметка',
              border: InputBorder.none,
            ),
            onChanged: (_) => setState(() {}),
          )
        : const Text('Галерея'),
    actions: [
      if (!_searching && _tab.index != 2)
        IconButton(
          key: const Key('galleryByPhoto'),
          tooltip: 'Найти по фото',
          icon: const Icon(Icons.image_search),
          onPressed: () => searchByPhoto(context),
        ),
      IconButton(
        tooltip: _searching ? 'Закрыть поиск' : 'Поиск',
        icon: Icon(_searching ? Icons.close : Icons.search),
        onPressed: () => setState(() {
          _searching = !_searching;
          if (!_searching) _query.clear();
        }),
      ),
      if (_tab.index != 1)
        PopupMenuButton<Object>(
          key: const Key('galleryMenu'),
          icon: const Icon(Icons.sort),
          tooltip: 'Порядок',
          onSelected: (v) {
            if (v is GallerySort) {
              setState(() => context.app.keepView('gallery', v.name));
            } else if (v is DateSplit) {
              // Headings by date go with the order by date.
              context.app.keepViews({
                'gallery': GallerySort.added.name,
                'dateSplit': v.name,
              });
              setState(() {});
            }
          },
          itemBuilder: (c) => [
            for (final s in GallerySort.values)
              CheckedPopupMenuItem(
                key: Key('gallerySort_${s.name}'),
                value: s,
                checked: _sort == s,
                child: Text(s.label),
              ),
            ...dateSplitItems<Object>(
              context,
              (s) => s,
              byDate: _sort == GallerySort.added,
            ),
          ],
        ),
      IconButton(
        key: const Key('galleryTrash'),
        tooltip: 'Корзина',
        icon: const Icon(Icons.delete_outline),
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MediaTrashScreen()),
        ),
      ),
    ],
    bottom: TabBar(
      controller: _tab,
      tabs: const [
        Tab(key: Key('galleryTabAll'), text: 'Все'),
        Tab(key: Key('galleryTabAlbums'), text: 'Альбомы'),
        Tab(key: Key('galleryTabSounds'), text: 'Звуки'),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    return QuietBuilder(
      listenable: Listenable.merge([context.vault, _sel]),
      builder: (context, _) {
        final v = context.vault;
        // By notes, a file is shown under each of its notes.
        final found = _filter(v);
        final (items, groupOf) = sortMedia(
          _sort == GallerySort.note ? found : eachOnce(found),
          _sort,
          DateSplit.of(context),
        );
        return PopScope(
          canPop: !_sel.active,
          onPopInvokedWithResult: (did, _) {
            if (!did) _sel.clear();
          },
          child: Scaffold(
            appBar: _sel.active
                ? mediaSelectionBar(context, _sel, items)
                : _bar(context),
            body: ListenableBuilder(
              listenable: SwipeHold.instance,
              builder: (context, _) => TabBarView(
                controller: _tab,
                // While picking or pinching the tabs stay where they are.
                physics: _sel.active || SwipeHold.instance.on
                    ? const NeverScrollableScrollPhysics()
                    : null,
                children: [
                  MediaGrid(
                    items: items,
                    selection: _sel,
                    groupOf: groupOf,
                    header: [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Row(
                          children: [
                            _chip('Все', 'all'),
                            _chip('Фото', 'photo'),
                            _chip('Видео', 'video'),
                            AgeChip(
                              value: _age,
                              onChanged: (x) => setState(() {
                                _sel.clear();
                                _age = x;
                              }),
                            ),
                            const SizedBox(width: 8),
                            // With the others: only the videos one likes.
                            FilterChip(
                              key: const Key('galleryKind_fav'),
                              avatar: _fav
                                  ? null
                                  : const Icon(Icons.favorite, size: 18),
                              label: const Text('Избранное'),
                              selected: _fav,
                              onSelected: (x) => setState(() => _fav = x),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 2, 14, 2),
                        child: Text(
                          'Щипок — крупнее или мельче · удержание — выбрать, '
                          'ведите пальцем дальше',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                    empty: _Empty(
                      _query.text.isNotEmpty || _age != null
                          ? 'Ничего не нашлось'
                          : 'Фото и видео из заметок появятся здесь',
                    ),
                  ),
                  _AlbumsTab(query: _query.text),
                  SoundsTab(query: _query.text, sort: _sort),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: NColors.textDim),
    ),
  );
}

/// A set of media to open as an album: own ([album]) or made by itself.
class _Set {
  final String title;
  final IconData icon;
  final List<MediaItem> items;
  final MediaAlbum? album;

  /// Opens in this order, with these headings.
  final GallerySort? sort;
  final String? note;

  /// «Скрытые»: picked ones go back to the gallery.
  final bool hiddenSet;

  /// A folder (or a note) whose media, its subfolders' included, make the
  /// album; it opens with the albums of what is inside.
  final String? folderId;

  /// «Избранное»: kept up to date, with an order of its own.
  final bool loved;

  /// Photos where this one is marked.
  final String? who;

  /// Photos with this tag.
  final String? tag;
  const _Set(
    this.title,
    this.icon,
    this.items, {
    this.album,
    this.sort,
    this.note,
    this.hiddenSet = false,
    this.folderId,
    this.loved = false,
    this.who,
    this.tag,
  });
}

/// Photos and videos with the tag [tag].
List<MediaItem> taggedMedia(Vault v, String tag) => [
  for (final it in allMedia(v))
    if (it.$2.tags.contains(tag)) it,
];

/// What lies under [id]: the media of its notes, in its subfolders too.
List<MediaItem> folderMedia(Vault v, String id, [List<MediaItem>? all]) => [
  for (final it in all ?? allMedia(v))
    if (it.$1.id == id || v.isDescendantOrSelf(it.$1.parentId, id)) it,
];

/// The albums inside [id]: each subfolder and note that has media (with
/// what is under it), folders first, then the fullest.
List<_Set> _innerSets(Vault v, String id, List<MediaItem> items) {
  final under = <String, List<MediaItem>>{};
  for (final it in items) {
    if (it.$1.id == id) continue;
    // The step right under [id] on the way to the note.
    final path = [...v.path(it.$1.parentId), it.$1];
    final i = path.indexWhere((n) => n.id == id);
    if (i < 0 || i + 1 >= path.length) continue;
    (under[path[i + 1].id] ??= []).add(it);
  }
  final sets = [
    for (final e in under.entries)
      if (v.get(e.key) case final n?)
        _Set(
          n.displayTitle,
          n.isFolder ? Icons.folder : Icons.person,
          eachOnce(e.value),
          folderId: n.id,
        ),
  ];
  sets.sort((a, b) {
    final fa = v.get(a.folderId)!.isFolder, fb = v.get(b.folderId)!.isFolder;
    if (fa != fb) return fa ? -1 : 1;
    return b.items.length.compareTo(a.items.length);
  });
  return sets;
}

/// Photos and videos with a heart, the newest mark first. Sounds have a
/// list of their own (favoriteSounds).
List<MediaItem> lovedMedia(Vault v) {
  final by = {for (final it in allMedia(v).reversed) it.$2.id: it};
  return [for (final id in v.media.favorites.toList().reversed) ?by[id]];
}

/// All that stands in it is left out for its age: not even its name shows.
bool _emptiedByAge(Vault v, MediaAlbum al) =>
    v.ages.files.isNotEmpty &&
    v.media.filesOf(al).isNotEmpty &&
    v.media.filesOf(al).every(v.ages.files.contains);

class _AlbumsTab extends StatelessWidget {
  final String query;
  const _AlbumsTab({this.query = ''});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final all = allMedia(v);
    List<MediaItem> where(bool Function(MediaItem) f) => eachOnce(all.where(f));

    final own = [
      for (final al in [
        ...v.media.albums.where((a) => a.pinned),
        ...v.media.albums.where((a) => !a.pinned),
      ])
        if (!al.isPlaylist && !_emptiedByAge(v, al))
          _Set(
            al.name,
            Icons.photo_album,
            v.albumOpen(al) ? albumItems(v, al) : const [],
            album: al,
          ),
    ];
    final heavy = eachOnce(all)..sort((a, b) => b.$2.size.compareTo(a.$2.size));
    final picks = [
      _Set('Избранное', Icons.favorite, lovedMedia(v), loved: true),
      _Set(
        'Видео',
        Icons.movie,
        where((it) => it.$2.kind == AttachmentKind.video),
      ),
      _Set(
        'Мои кадры',
        Icons.crop_original,
        where((it) => it.$2.name.startsWith('Кадр')),
        note: 'Кадры, снятые кнопкой «кадр» в видео',
      ),
      _Set(
        'Тяжёлые',
        Icons.sd_storage,
        heavy.take(100).toList(),
        sort: GallerySort.size,
        note: 'Самые большие файлы: что удалить, чтобы освободить место',
      ),
    ];

    // Made by themselves: by episode, folder and kind of note.
    final eps = <int, List<MediaItem>>{};
    for (final it in all) {
      final e = episodeOf(it.$2);
      if (e != null) (eps[e] ??= []).add(it);
    }
    final folders = <String, List<MediaItem>>{};
    final folderNames = <String, String>{};
    for (final it in all) {
      final top = v.path(it.$1.parentId).firstOrNull;
      if (top == null) continue;
      (folders[top.id] ??= []).add(it);
      folderNames[top.id] = top.displayTitle;
    }
    List<_Set> byTemplate(String t) {
      final m = <String, List<MediaItem>>{};
      for (final it in all) {
        if (it.$1.data['template'] == t) (m[it.$1.id] ??= []).add(it);
      }
      final l = [
        // Named after the note itself: the same file may stand in others too.
        for (final e in m.entries)
          _Set(e.value.first.$1.displayTitle, Icons.person, e.value),
      ]..sort((a, b) => b.items.length.compareTo(a.items.length));
      return l;
    }

    final tagged = <String, List<MediaItem>>{};
    for (final it in all) {
      for (final t in it.$2.tags) {
        (tagged[t] ??= []).add(it);
      }
    }
    final rows = <(String, List<_Set>)>[
      (
        'Теги',
        [
          for (final e in tagged.entries)
            _Set('#${e.key}', Icons.label, eachOnce(e.value), tag: e.key),
        ]..sort((a, b) => b.items.length.compareTo(a.items.length)),
      ),
      (
        'Серии',
        [
          for (final e in (eps.keys.toList()..sort()))
            _Set(
              'Серия $e',
              Icons.tv,
              eachOnce(eps[e]!),
              sort: GallerySort.episode,
            ),
        ],
      ),
      (
        'Папки',
        [
          for (final e in folders.entries)
            _Set(
              folderNames[e.key]!,
              Icons.folder,
              eachOnce(e.value),
              folderId: e.key,
            ),
        ]..sort((a, b) => b.items.length.compareTo(a.items.length)),
      ),
      ('Персонажи', byTemplate('character')),
      ('Бои и события', byTemplate('event')),
      ('Техники', byTemplate('technique')),
    ];

    final people = [
      for (final e in v.whoShown().entries)
        _Set(v.whoName(e.key)!, Icons.face, e.value, who: e.key),
    ];

    final q = query.trim().toLowerCase();
    if (q.isNotEmpty) {
      bool fits(_Set s) => s.title.toLowerCase().contains(q);
      own.removeWhere((s) => !fits(s));
      picks.removeWhere((s) => !fits(s));
      people.removeWhere((s) => !fits(s));
      for (final (_, sets) in rows) {
        sets.removeWhere((s) => !fits(s));
      }
      if (own.isEmpty &&
          picks.isEmpty &&
          people.isEmpty &&
          rows.every((r) => r.$2.isEmpty)) {
        return const _Empty('Ничего не нашлось');
      }
    }

    return _PinchAlbums(
      builder: (context, pinching) => ListView(
        key: const Key('albumsList'),
        padding: const EdgeInsets.only(bottom: 32),
        physics: pinching ? const NeverScrollableScrollPhysics() : null,
        children: [
          if (q.isEmpty || own.isNotEmpty)
            _SectionTitle(
              own.isEmpty ? 'Мои альбомы' : 'Мои альбомы · ${own.length}',
              onAll: own.length < 3
                  ? null
                  : () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => _AllSets('Мои альбомы', own),
                      ),
                    ),
            ),
          if (q.isEmpty || own.isNotEmpty)
            SizedBox(
              height: _AlbumSide.rowOf(context),
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  if (q.isEmpty) _NewAlbumCard(),
                  for (final s in own) _AlbumCard(s),
                ],
              ),
            ),
          if (q.isEmpty || picks.isNotEmpty) _SectionTitle('Подборки'),
          if (q.isEmpty || picks.isNotEmpty)
            SizedBox(
              height: _AlbumSide.rowOf(context),
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  // An empty pick says nothing; favourites show how to fill.
                  for (final s in picks)
                    if (s.items.isNotEmpty || s.title == 'Избранное')
                      _AlbumCard(s),
                  if (q.isEmpty && v.media.hidden.isNotEmpty)
                    _AlbumCard(
                      _Set(
                        'Скрытые',
                        Icons.visibility_off_outlined,
                        allMedia(v, hiddenOnly: true),
                        hiddenSet: true,
                        note:
                            'Есть в заметках, но не в галерее. Выберите и '
                            '«⋮ › Вернуть в галерею»',
                      ),
                    ),
                  if (q.isEmpty) const _SimilarCard(),
                  if (q.isEmpty) _TrashCard(count: trashShown(v).length),
                ],
              ),
            ),
          if (q.isEmpty || people.isNotEmpty)
            _SectionTitle('Кто на фото', onAll: () => openWho(context)),
          if (q.isEmpty || people.isNotEmpty)
            SizedBox(
              height: _AlbumSide.rowOf(context),
              child: ListView(
                key: const Key('whoAlbums'),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  if (q.isEmpty) const _WhoCard(),
                  for (final s in people) _AlbumCard(s),
                ],
              ),
            ),
          for (final (title, sets) in rows)
            if (sets.isNotEmpty) ...[
              _SectionTitle(
                '$title · ${sets.length}',
                onAll: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => _AllSets(title, sets)),
                ),
              ),
              SizedBox(
                height: _AlbumSide.rowOf(context),
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: sets.length,
                  itemBuilder: (_, i) => _AlbumCard(sets[i]),
                ),
              ),
            ],
        ],
      ),
    );
  }
}

/// What an own album points at that still exists, in its own order.
List<MediaItem> albumItems(Vault v, MediaAlbum al) => v.albumMedia(al);

/// A new order of an own album or playlist, with a way back. What is not
/// shown now (locked, in the trash) stays in it, at the end.
Future<void> orderAlbum(
  Vault v,
  MediaAlbum al,
  List<MediaItem> order,
  String done,
) async {
  final was = [...al.items];
  void put(List<MediaRef> first) {
    final now = {for (final r in al.items) r.att};
    final given = {for (final r in first) r.att};
    al.items = [
      for (final r in first)
        if (now.contains(r.att) || al.gathers) r,
      for (final r in al.items)
        if (!given.contains(r.att)) r,
    ];
  }

  put([for (final (n, a) in order) MediaRef(n.id, a.id)]);
  await v.saveMedia();
  Toasts.instance.show(
    done,
    action: ToastAction('ВЕРНУТЬ', () {
      put(was);
      unawaited(v.saveMedia());
    }),
  );
}

class _SectionTitle extends StatelessWidget {
  final String text;

  /// Shows the whole row as a grid.
  final VoidCallback? onAll;
  const _SectionTitle(this.text, {super.key, this.onAll});

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onAll,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
          if (onAll != null)
            Text('Показать все', style: TextStyle(color: context.accent)),
        ],
      ),
    ),
  );
}

/// How wide the album cards are: as many in a row as were pinched.
class _AlbumSide extends InheritedWidget {
  final int columns;
  const _AlbumSide({required this.columns, required super.child});

  static double of(BuildContext context) {
    final n =
        context.dependOnInheritedWidgetOfExactType<_AlbumSide>()?.columns ??
        _keptColumns(context);
    return (MediaQuery.sizeOf(context).width - 16) / n - 8;
  }

  /// A card with the two lines under it.
  static double rowOf(BuildContext context) =>
      of(context) + 6 + MediaQuery.textScalerOf(context).scale(44);

  @override
  bool updateShouldNotify(_AlbumSide old) => columns != old.columns;
}

int _keptColumns(BuildContext context) {
  final n = context.app.settings.views['albumColumns'];
  return n is num ? n.toInt().clamp(2, 6) : 3;
}

/// Two fingers make the album cards inside bigger or smaller.
class _PinchAlbums extends StatelessWidget {
  final Widget Function(BuildContext context, bool pinching) builder;
  const _PinchAlbums({required this.builder});

  @override
  Widget build(BuildContext context) => PinchColumns(
    columns: _keptColumns(context),
    onSet: (n) => context.app.keepView('albumColumns', n),
    builder: (context, n, pinching) => _AlbumSide(
      columns: n,
      child: DefaultTextStyle.merge(
        style: n > 4 ? const TextStyle(fontSize: 11) : null,
        child: Builder(builder: (context) => builder(context, pinching)),
      ),
    ),
  );
}

/// One row of albums («Папки», «Персонажи», those inside a folder) as a
/// grid, with a search and an order.
class _AllSets extends StatefulWidget {
  final String title;
  final List<_Set> sets;
  const _AllSets(this.title, this.sets);

  @override
  State<_AllSets> createState() => _AllSetsState();
}

class _AllSetsState extends State<_AllSets> {
  final _q = TextEditingController();

  /// Null: both; else only folders, or only notes.
  bool? _folders;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  bool _folder(_Set s) =>
      s.folderId != null && (context.vault.get(s.folderId!)?.isFolder ?? false);

  @override
  Widget build(BuildContext context) {
    final byName = context.app.settings.views['allSetsSort'] == 'name';
    final q = _q.text.trim().toLowerCase();
    final folders = widget.sets.where(_folder).length;
    final mixed = folders > 0 && folders < widget.sets.length;
    final sets = [
      for (final s in widget.sets)
        if (s.title.toLowerCase().contains(q) &&
            (!mixed || _folders == null || _folder(s) == _folders))
          s,
    ];
    if (byName) {
      sets.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    }
    Widget only(String label, bool? of) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _folders == of,
        onSelected: (_) => setState(() => _folders = of),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.title} · ${widget.sets.length}'),
        actions: [
          PopupMenuButton<String>(
            key: const Key('allSetsSort'),
            tooltip: 'Порядок',
            icon: const Icon(Icons.sort),
            initialValue: byName ? 'name' : 'own',
            onSelected: (v) {
              context.app.keepView('allSetsSort', v);
              setState(() {});
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'own', child: Text('Как в галерее')),
              PopupMenuItem(value: 'name', child: Text('По названию')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              key: const Key('allSetsFind'),
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                hintText: 'Найти альбом',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: q.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Очистить',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(_q.clear),
                      ),
              ),
            ),
          ),
          if (mixed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  children: [
                    only('Все', null),
                    only('Папки · $folders', true),
                    only('Заметки · ${widget.sets.length - folders}', false),
                  ],
                ),
              ),
            ),
          Expanded(
            child: sets.isEmpty
                ? const _Empty('Ничего не нашлось')
                : _PinchAlbums(
                    builder: (context, pinching) => GridView.builder(
                      key: const Key('allSets'),
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 32),
                      physics: pinching
                          ? const NeverScrollableScrollPhysics()
                          : null,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount:
                            ((MediaQuery.sizeOf(context).width - 16) /
                                    (_AlbumSide.of(context) + 8))
                                .round(),
                        mainAxisExtent: _AlbumSide.rowOf(context),
                      ),
                      itemCount: sets.length,
                      itemBuilder: (_, i) => _AlbumCard(sets[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _AlbumCard extends StatelessWidget {
  final _Set set;
  const _AlbumCard(this.set);

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final al = set.album;
    final locked = al != null && !v.albumOpen(al);
    final items = set.items;
    final coverId = al?.cover;
    final cover =
        items.where((it) => it.$2.id == coverId).firstOrNull ??
        items.firstOrNull;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        width: _AlbumSide.of(context),
        child: InkWell(
          key: Key('albumCard_${set.title}'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => _openSet(context, set),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    color: NColors.panel,
                    child: locked || cover == null
                        ? Icon(
                            locked ? Icons.lock : set.icon,
                            color: NColors.textDim,
                            size: 36,
                          )
                        : cover.$2.kind == AttachmentKind.video
                        ? VideoStill(attachment: cover.$2)
                        : EncryptedImage(attachmentId: cover.$2.id),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(set.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                locked ? 'скрыт' : '${items.length}',
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewAlbumCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(
      width: _AlbumSide.of(context),
      child: InkWell(
        key: const Key('albumCreate'),
        borderRadius: BorderRadius.circular(8),
        onTap: () async {
          final vault = context.vault;
          final name = await promptText(
            context,
            'Новый альбом',
            hint: 'Название',
            ok: 'СОЗДАТЬ',
            required: true,
          );
          if (name == null || name.trim().isEmpty) return;
          await vault.createAlbum(name.trim());
          Toasts.instance.show(
            'Альбом создан. Выберите фото в «Все» и нажмите «В альбом»',
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: NColors.panelLight, width: 2),
                ),
                child: Icon(Icons.add, color: NColors.textDim, size: 36),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Новый альбом',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    ),
  );
}

class _WhoCard extends StatelessWidget {
  const _WhoCard();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(
      width: _AlbumSide.of(context),
      child: InkWell(
        key: const Key('albumWho'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => openWho(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: NColors.panel,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.person_search,
                  color: NColors.textDim,
                  size: 36,
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text('Найти', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              'и собрать альбом',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SimilarCard extends StatelessWidget {
  const _SimilarCard();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(
      width: _AlbumSide.of(context),
      child: InkWell(
        key: const Key('albumSimilar'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SimilarScreen()),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: NColors.panel,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.filter_none,
                  color: NColors.textDim,
                  size: 36,
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text('Похожие', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              'одинаковые кадры',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TrashCard extends StatelessWidget {
  final int count;
  const _TrashCard({required this.count});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(
      width: _AlbumSide.of(context),
      child: InkWell(
        key: const Key('albumTrash'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MediaTrashScreen()),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: NColors.panel,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.delete_outline,
                  color: NColors.textDim,
                  size: 36,
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text('Корзина', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              '$count',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Whether [al], an album or a playlist, may be looked into: a hidden one
/// asks for its password.
Future<bool> openedAlbum(BuildContext context, MediaAlbum al) async {
  final v = context.vault;
  if (v.albumOpen(al)) return true;
  if (AskAt.folders.on(context)) {
    if (await askFinger(context, 'Открыть «${al.name}»') ?? false) {
      v.openAlbumByOwner(al);
      return true;
    }
    if (!context.mounted) return false;
  }
  final pw = await promptText(
    context,
    al.isPlaylist ? 'Пароль плейлиста' : 'Пароль альбома',
    obscure: true,
    required: true,
    ok: 'ОТКРЫТЬ',
    check: (s) async => await v.unlockAlbum(al, s) ? null : 'Неверный пароль',
  );
  return pw != null;
}

/// Hides [al] behind a password, or puts it back in sight.
Future<void> lockAlbum(BuildContext context, MediaAlbum al) async {
  final v = context.vault;
  final list = al.isPlaylist;
  if (al.isLocked) {
    await v.setAlbumPassword(al, null);
    Toasts.instance.show('${list ? 'Плейлист' : 'Альбом'} больше не скрыт');
    return;
  }
  final pw = await promptText(
    context,
    list ? 'Пароль для плейлиста' : 'Пароль для альбома',
    hint: list
        ? 'Его звуки не видны среди всех'
        : 'Скрытый альбом не виден в общей галерее',
    obscure: true,
    ok: 'СКРЫТЬ',
    required: true,
  );
  if (pw == null || pw.isEmpty) return;
  await v.setAlbumPassword(al, pw);
  Toasts.instance.show(
    list
        ? 'Плейлист скрыт: его звуки не видны среди всех, пока он не открыт'
        : 'Альбом скрыт: его фото не видны в «Все», пока он не открыт',
  );
}

Future<void> _openSet(BuildContext context, _Set set) async {
  final al = set.album;
  if (al != null && !await openedAlbum(context, al)) return;
  if (!context.mounted) return;
  if (set.hiddenSet &&
      !await proveIf(context, AskAt.hidden, 'Скрытое из галереи')) {
    return;
  }
  if (!context.mounted) return;
  if (set.folderId case final id?) return openFolderAlbum(context, id);
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AlbumScreen(
        title: set.title,
        album: al,
        items: al == null ? set.items : null,
        sort: set.sort,
        note: set.note,
        hiddenSet: set.hiddenSet,
        loved: set.loved,
        who: set.who,
        tag: set.tag,
      ),
    ),
  );
}

/// The album of a folder (or note): back to it when it is open further
/// up already («Блич › Готей 13»), else opened anew.
Future<void> openFolderAlbum(BuildContext context, String id) async {
  final name = 'folderAlbum:$id';
  if (_openFolderAlbums.contains(id)) {
    Navigator.popUntil(context, (r) => r.settings.name == name || r.isFirst);
    return;
  }
  final title = context.vault.get(id)?.displayTitle ?? '';
  await Navigator.push(
    context,
    MaterialPageRoute(
      settings: RouteSettings(name: name),
      builder: (_) => AlbumScreen(title: title, folderId: id),
    ),
  );
}

/// One album: own ([album], its order, kept up to date) or a ready set.
class AlbumScreen extends StatefulWidget {
  final String title;
  final MediaAlbum? album;
  final List<MediaItem>? items;
  final GallerySort? sort;
  final String? note;
  final bool hiddenSet;

  /// A folder's album: all under it, with the albums inside on top.
  final String? folderId;

  /// «Избранное».
  final bool loved;

  /// Photos where this one is marked; kept up to date.
  final String? who;

  /// Those with this tag; kept up to date.
  final String? tag;
  const AlbumScreen({
    super.key,
    required this.title,
    this.album,
    this.items,
    this.sort,
    this.note,
    this.hiddenSet = false,
    this.folderId,
    this.loved = false,
    this.who,
    this.tag,
  });

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

/// Folder albums open now, top last: a step of the path goes back there.
final _openFolderAlbums = <String>[];

/// [items] without what was deleted since the set was opened; a file taken
/// out of its note only is shown with another note that has it.
List<MediaItem> aliveMedia(
  Vault v,
  List<MediaItem> items, {
  bool audio = false,
}) {
  final now = <String, List<MediaItem>>{};
  for (final it in allMedia(v, audio: audio)) {
    (now[it.$2.id] ??= []).add(it);
  }
  return [
    for (final it in items)
      if (now[it.$2.id] case final l?)
        l.firstWhere((x) => x.$1.id == it.$1.id, orElse: () => l.first),
  ];
}

class _AlbumScreenState extends State<AlbumScreen> {
  final _sel = MediaSelection();
  final _query = TextEditingController();
  bool _searching = false;
  bool _order = false;

  /// Only photos, or only videos; null = everything.
  AttachmentKind? _only;

  /// Only what has all of these tags.
  final _tags = <String>{};
  AgeState? _age;

  @override
  void initState() {
    super.initState();
    if (widget.folderId case final id?) _openFolderAlbums.add(id);
  }

  @override
  void dispose() {
    if (widget.folderId case final id?) _openFolderAlbums.remove(id);
    _sel.dispose();
    _query.dispose();
    super.dispose();
  }

  MediaAlbum? get album => widget.album;

  /// Where the chosen order is kept: each ready album has its own, those of
  /// notes and folders share one (their names stay out of the settings).
  String get _sortKey => widget.loved
      ? 'lovedSort'
      : widget.sort == GallerySort.episode
      ? 'sortEpisode'
      : switch (widget.title) {
          'Видео' when widget.folderId == null => 'sortVideo',
          'Тяжёлые' when widget.folderId == null => 'sortHeavy',
          _ => 'sortAlbum',
        };

  void _search(bool on) => setState(() {
    _searching = on;
    _query.clear();
    _sel.clear();
  });

  Future<void> _menu(String v, List<MediaItem> items) async {
    final vault = context.vault;
    if (v == 'pick') return pickAllBut(vault, _sel, items);
    if (v == 'list') {
      final on = context.app.settings.views['albumList'] == true;
      return context.app.keepView('albumList', !on);
    }
    if (v == 'frames') {
      final on = context.app.settings.views['albumFrames'] == true;
      return context.app.keepView('albumFrames', !on);
    }
    if (v == 'sortFrames') {
      final app = context.app;
      if (await sortFrames(context, items)) app.keepView('albumFrames', true);
      return;
    }
    if (widget.who case final who? when v.startsWith('who_')) {
      return whoAction(context, v.substring(4), who);
    }
    switch (v) {
      case 'out_download':
        return downloadAttachments(context, [for (final it in items) it.$2]);
      case 'out_pack':
        return exportAlbumFlow(context, widget.title, items);
      case 'out_pdf':
        return albumToPdf(context, widget.title, [
          for (final it in items)
            if (it.$2.kind == AttachmentKind.image) it.$2,
        ]);
      case 'out_same':
        return Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => SimilarScreen(
              only: [
                ...{for (final it in items) it.$1.id},
              ],
              files: {for (final it in items) it.$2.id},
              title: widget.title,
            ),
          ),
        );
      case 'out_shrink':
        return openShrink(context, items);
    }
    final al = album!;
    switch (v) {
      case 'pin':
        al.pinned = !al.pinned;
        return vault.saveMedia();
      case 'gather':
        await gatherAlbum(context, album: al);
      case 'order':
        setState(() => _order = true);
      case 'shuffle':
        await orderAlbum(
          vault,
          al,
          albumItems(vault, al)..shuffle(math.Random()),
          'Перемешано',
        );
      case 'episode' || 'added' || 'note' || 'size' || 'name':
        final sort = GallerySort.values.byName(v);
        final (sorted, _) = sortMedia(albumItems(vault, al), sort);
        await orderAlbum(vault, al, sorted, 'Порядок изменён');
      case 'rename':
        final t = await promptText(context, 'Название', initial: al.name);
        if (t != null && t.trim().isNotEmpty) {
          al.name = t.trim();
          await vault.saveMedia();
        }
      case 'lock':
        await lockAlbum(context, al);
      case 'delete':
        if (!mounted) return;
        if (await confirm(
          context,
          'Удалить альбом «${al.name}»?',
          message: 'Фото и видео останутся в своих заметках.',
          ok: 'УДАЛИТЬ',
          danger: true,
        )) {
          await vault.deleteAlbum(al);
          if (mounted) Navigator.pop(context);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return QuietBuilder(
      listenable: Listenable.merge([context.vault, _sel]),
      builder: (context, _) {
        final v = context.vault;
        final al = album;
        final folder = widget.folderId;
        final raw = al != null
            ? albumItems(v, al)
            : widget.hiddenSet
            // Kept fresh: one put back leaves the list at once.
            ? allMedia(v, hiddenOnly: true)
            : widget.loved
            ? lovedMedia(v)
            : widget.who != null
            ? whoMedia(v, widget.who!)
            : widget.tag != null
            ? taggedMedia(v, widget.tag!)
            : folder != null
            ? folderMedia(v, folder)
            : aliveMedia(v, widget.items!);
        final inner = folder == null
            ? const <_Set>[]
            : _innerSets(v, folder, raw);
        final crumbs = folder == null ? const <Node>[] : v.path(folder);
        final all = eachOnce(raw);
        final kinds = {for (final it in all) it.$2.kind};
        // The last video is gone: its button is gone as well.
        final views = context.app.settings.views;
        final want = widget.loved
            ? AttachmentKind.values.asNameMap()[views['lovedKind']]
            : _only;
        final only = kinds.length > 1 && kinds.contains(want) ? want : null;
        int count(AttachmentKind? k) =>
            all.where((it) => k == null || it.$2.kind == k).length;
        final sounds = widget.loved ? favoriteSounds(context).length : 0;
        final asList = views['albumList'] == true;
        // An own album keeps the order it was given (its menu).
        final sort = al != null
            ? null
            : GallerySort.values.asNameMap()[views[_sortKey]] ?? widget.sort;
        final back = al == null && views['${_sortKey}Back'] == true;
        final q = _query.text.trim().toLowerCase();
        final tagCount = <String, int>{};
        for (final it in all) {
          for (final t in it.$2.tags) {
            if (t != widget.tag) tagCount[t] = (tagCount[t] ?? 0) + 1;
          }
        }
        final tags = tagCount.keys.toList()
          ..sort((a, b) => tagCount[b]!.compareTo(tagCount[a]!));
        // The last photo with it is gone: so is the tag.
        final must = _tags.where(tagCount.containsKey).toSet();
        final shown = [
          for (final it in all)
            if ((only == null || it.$2.kind == only) &&
                must.every(it.$2.tags.contains) &&
                (_age == null || ageStateOf(v, it.$1, it.$2) == _age) &&
                mediaMatches(it, q))
              it,
        ];
        final (inOrder, groupOf) = sort == null
            ? (shown, null)
            : sortMedia(shown, sort, DateSplit.of(context));
        final items = back ? inOrder.reversed.toList() : inOrder;
        final framed = hasFrames(v.media, items);
        final tiles = framed && views['albumFrames'] == true
            ? frameTiles(v.media, items)
            : null;
        final bar = _sel.active
            ? mediaSelectionBar(
                context,
                _sel,
                items,
                album: al,
                hiddenSet: widget.hiddenSet,
                who: widget.who,
              )
            : AppBar(
                title: _searching
                    ? TextField(
                        key: const Key('albumSearch'),
                        controller: _query,
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: 'Название или заметка',
                          border: InputBorder.none,
                        ),
                        onChanged: (_) => setState(() {}),
                      )
                    : Text(
                        al?.name ??
                            (widget.who == null
                                ? widget.title
                                : v.whoName(widget.who!) ?? widget.title),
                      ),
                actions: [
                  if (!_order && (_searching || all.length > 1))
                    IconButton(
                      key: const Key('albumFind'),
                      tooltip: _searching ? 'Закрыть поиск' : 'Поиск',
                      icon: Icon(_searching ? Icons.close : Icons.search),
                      onPressed: () => _search(!_searching),
                    ),
                  if (_order)
                    TextButton(
                      key: const Key('albumOrderDone'),
                      onPressed: () => setState(() => _order = false),
                      child: const Text('ГОТОВО'),
                    ),
                  if (al == null && all.length > 1)
                    PopupMenuButton<String>(
                      key: const Key('lovedSort'),
                      icon: const Icon(Icons.sort),
                      tooltip: 'Порядок',
                      onSelected: (s) => s == 'back'
                          ? context.app.keepView('${_sortKey}Back', !back)
                          : s.startsWith('split_')
                          ? context.app.keepViews({
                              _sortKey: GallerySort.added.name,
                              'dateSplit': s.substring(6),
                            })
                          : context.app.keepView(_sortKey, s),
                      itemBuilder: (_) => [
                        if (widget.sort == null)
                          CheckedPopupMenuItem(
                            value: 'marked',
                            checked: sort == null,
                            child: Text(
                              widget.loved
                                  ? 'Недавно отмеченные'
                                  : 'Как в заметках',
                            ),
                          ),
                        for (final s in GallerySort.values)
                          CheckedPopupMenuItem(
                            key: Key('lovedSort_${s.name}'),
                            value: s.name,
                            checked: sort == s,
                            child: Text(s.label),
                          ),
                        ...dateSplitItems<String>(
                          context,
                          (s) => 'split_${s.name}',
                          byDate: sort == GallerySort.added,
                        ),
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem(
                          key: const Key('lovedSort_back'),
                          value: 'back',
                          checked: back,
                          child: const Text('В обратном порядке'),
                        ),
                      ],
                    ),
                  if (!_order && (al != null || all.isNotEmpty))
                    PopupMenuButton<String>(
                      key: const Key('albumMenu'),
                      onSelected: (x) => _menu(x, items),
                      itemBuilder: (c) => [
                        PopupMenuItem(
                          key: const Key('albumPickAll'),
                          value: 'pick',
                          enabled: items.isNotEmpty,
                          child: Text(
                            q.isEmpty && only == null
                                ? 'Выбрать все'
                                : 'Выбрать найденные: ${items.length}',
                          ),
                        ),
                        CheckedPopupMenuItem(
                          key: const Key('albumAsList'),
                          value: 'list',
                          checked: asList,
                          child: const Text('Списком, с названиями'),
                        ),
                        if (framed)
                          CheckedPopupMenuItem(
                            key: const Key('albumFrames'),
                            value: 'frames',
                            checked: tiles != null,
                            child: const Text('Вариации — одной картинкой'),
                          ),
                        if (count(AttachmentKind.image) > 1)
                          const PopupMenuItem(
                            key: Key('albumSortFrames'),
                            value: 'sortFrames',
                            child: Text('Разложить по вариациям'),
                          ),
                        if (widget.who case final who?) ...[
                          const PopupMenuDivider(),
                          const PopupMenuItem(
                            key: Key('whoToAlbum'),
                            value: 'who_gather',
                            child: Text('Собрать альбом'),
                          ),
                          if (v.get(who) != null)
                            const PopupMenuItem(
                              value: 'who_open',
                              child: Text('Открыть заметку'),
                            )
                          else ...[
                            const PopupMenuItem(
                              value: 'who_name',
                              child: Text('Переименовать'),
                            ),
                            const PopupMenuItem(
                              value: 'who_link',
                              child: Text('Связать с заметкой'),
                            ),
                          ],
                          PopupMenuItem(
                            value: 'who_forget',
                            child: Text(
                              'Снять все отметки',
                              style: TextStyle(color: NColors.danger),
                            ),
                          ),
                        ],
                        if (items.isNotEmpty) ...[
                          const PopupMenuDivider(),
                          const PopupMenuItem(
                            key: Key('album_download'),
                            value: 'out_download',
                            child: Text('Скачать всё на телефон'),
                          ),
                          const PopupMenuItem(
                            key: Key('album_pack'),
                            value: 'out_pack',
                            child: Text('Выгрузить в файл (с паролем)'),
                          ),
                          if (kinds.contains(AttachmentKind.image))
                            const PopupMenuItem(
                              key: Key('album_pdf'),
                              value: 'out_pdf',
                              child: Text('Собрать в PDF'),
                            ),
                          const PopupMenuItem(
                            key: Key('album_same'),
                            value: 'out_same',
                            child: Text('Найти одинаковые файлы'),
                          ),
                          if (kinds.contains(AttachmentKind.video))
                            const PopupMenuItem(
                              key: Key('album_shrink'),
                              value: 'out_shrink',
                              child: Text('Сжать видео'),
                            ),
                        ],
                        if (al != null) ...[
                          const PopupMenuDivider(),
                          if (al.gathers)
                            const PopupMenuItem(
                              key: Key('albumGather'),
                              value: 'gather',
                              child: Text('Кого собирать'),
                            ),
                          const PopupMenuItem(
                            value: 'order',
                            child: Text('Поменять порядок'),
                          ),
                          const PopupMenuItem(
                            key: Key('albumShuffle'),
                            value: 'shuffle',
                            child: Text('Перемешать'),
                          ),
                          const PopupMenuItem(
                            value: 'episode',
                            child: Text('Упорядочить по сериям'),
                          ),
                          const PopupMenuItem(
                            value: 'note',
                            child: Text('Упорядочить по заметкам'),
                          ),
                          const PopupMenuItem(
                            value: 'added',
                            child: Text('Упорядочить по дате'),
                          ),
                          const PopupMenuItem(
                            value: 'size',
                            child: Text('Упорядочить по размеру'),
                          ),
                          const PopupMenuItem(
                            value: 'name',
                            child: Text('Упорядочить по названию'),
                          ),
                          PopupMenuItem(
                            key: const Key('albumPin'),
                            value: 'pin',
                            child: Text(
                              al.pinned ? 'Открепить' : 'Закрепить первым',
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'rename',
                            child: Text('Переименовать'),
                          ),
                          PopupMenuItem(
                            value: 'lock',
                            child: Text(
                              al.isLocked ? 'Не скрывать' : 'Скрыть паролем',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(
                              'Удалить альбом',
                              style: TextStyle(color: NColors.danger),
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              );
        return PopScope(
          canPop: !_sel.active && !_searching,
          onPopInvokedWithResult: (did, _) {
            if (did) return;
            _sel.active ? _sel.clear() : _search(false);
          },
          child: Scaffold(
            appBar: bar,
            body: _order && al != null
                ? _OrderList(album: al, items: all)
                : framedGrid(
                    context,
                    tiles,
                    items: items,
                    selection: _sel,
                    groupOf: groupOf,
                    list: asList,
                    header: [
                      if (kinds.length > 1 ||
                          sounds > 0 ||
                          kinds.contains(AttachmentKind.image) ||
                          kinds.contains(AttachmentKind.video))
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                          child: Row(
                            children: [
                              for (final (label, kind) in [
                                ('Все', null),
                                ('Фото', AttachmentKind.image),
                                ('Видео', AttachmentKind.video),
                                ('Звуки', AttachmentKind.audio),
                              ])
                                if (kinds.length > 1 &&
                                    (kind == null
                                        ? all.isNotEmpty
                                        : kinds.contains(kind)))
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ChoiceChip(
                                      key: Key(
                                        'albumKind_${kind?.name ?? 'all'}',
                                      ),
                                      label: Text(
                                        widget.loved
                                            ? '$label · ${count(kind)}'
                                            : label,
                                      ),
                                      selected: only == kind,
                                      onSelected: (_) => setState(() {
                                        // What is out of sight is not picked.
                                        _sel.clear();
                                        _only = kind;
                                        if (widget.loved) {
                                          context.app.keepView(
                                            'lovedKind',
                                            kind?.name ?? 'all',
                                          );
                                        }
                                      }),
                                    ),
                                  ),
                              AgeChip(
                                value: _age,
                                onChanged: (x) => setState(() {
                                  _sel.clear();
                                  _age = x;
                                }),
                              ),
                              const SizedBox(width: 8),
                              // Heard, not looked at: a list of their own.
                              if (sounds > 0)
                                ActionChip(
                                  key: const Key('lovedSounds'),
                                  avatar: const Icon(Icons.music_note),
                                  label: Text('Звуки · $sounds'),
                                  onPressed: () => openLovedSounds(context),
                                ),
                            ],
                          ),
                        ),
                      if (tags.isNotEmpty)
                        SizedBox(
                          height: 48,
                          child: ListView.separated(
                            key: const Key('albumTags'),
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            itemCount: tags.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 8),
                            itemBuilder: (c, i) => FilterChip(
                              key: Key('albumTag_${tags[i]}'),
                              label: Text('#${tags[i]} · ${tagCount[tags[i]]}'),
                              selected: must.contains(tags[i]),
                              onSelected: (on) => setState(() {
                                // What is out of sight is not picked.
                                _sel.clear();
                                on ? _tags.add(tags[i]) : _tags.remove(tags[i]);
                              }),
                            ),
                          ),
                        ),
                      if (crumbs.length > 1 && !_searching)
                        SingleChildScrollView(
                          key: const Key('folderAlbumPath'),
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                          child: Row(
                            children: [
                              for (final (i, n) in crumbs.indexed) ...[
                                if (i > 0)
                                  Icon(
                                    Icons.chevron_right,
                                    size: 16,
                                    color: NColors.textDim,
                                  ),
                                InkWell(
                                  onTap: i == crumbs.length - 1
                                      ? null
                                      : () => openFolderAlbum(context, n.id),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      n.displayTitle,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: i == crumbs.length - 1
                                            ? null
                                            : context.accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      if (inner.isNotEmpty && !_searching) ...[
                        _SectionTitle(
                          'Внутри · ${inner.length}',
                          key: const Key('innerAll'),
                          onAll: inner.length < 3
                              ? null
                              : () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        _AllSets(widget.title, inner),
                                  ),
                                ),
                        ),
                        SizedBox(
                          key: const Key('folderAlbumInner'),
                          height: _AlbumSide.rowOf(context),
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            itemCount: inner.length,
                            itemBuilder: (_, i) => _AlbumCard(inner[i]),
                          ),
                        ),
                      ],
                      if (folder != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                          child: Text(
                            inner.isEmpty
                                ? '${items.length} · ${mediaSize(items)}'
                                : 'Всё в «${widget.title}» · ${items.length} · '
                                      '${mediaSize(items)}',
                            style: TextStyle(
                              color: NColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (widget.who case final who? when !_searching)
                        MoreOfWho(who),
                      if (folder == null && items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                          child: Text(
                            [
                              '${items.length} · ${mediaSize(items)}',
                              if (al != null && al.gathers)
                                'собирается сам: '
                                    '${gatherLabel(v, al.who, al.whoAll)}'
                              else if (al != null)
                                'ссылки на файлы заметок: порядок и удаление '
                                    'здесь заметки не меняют'
                              else
                                ?widget.note,
                            ].join(' · '),
                            style: TextStyle(
                              color: NColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                    empty: _Empty(
                      q.isNotEmpty
                          ? 'Ничего не нашлось'
                          : al != null
                          ? 'Пусто. В «Галерея → Все» выберите фото и нажмите '
                                '«В альбом»'
                          : 'Пусто',
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// «Поменять порядок»: rows to drag by the handle.
class _OrderList extends StatelessWidget {
  final MediaAlbum album;
  final List<MediaItem> items;
  const _OrderList({required this.album, required this.items});

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
    key: const Key('albumOrder'),
    itemCount: items.length,
    onReorderItem: (from, to) async {
      final vault = context.vault;
      final l = [for (final (n, a) in items) MediaRef(n.id, a.id)];
      l.insert(to, l.removeAt(from));
      // Items that no longer resolve stay at the end.
      final gone = album.items.where((x) => !l.contains(x));
      album.items = [...l, ...gone];
      await vault.saveMedia();
    },
    itemBuilder: (c, i) {
      final (n, a) = items[i];
      return ListTile(
        key: ValueKey(a.id),
        leading: SizedBox(
          width: 72,
          height: 48,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: a.kind == AttachmentKind.video
                ? VideoStill(attachment: a)
                : EncryptedImage(attachmentId: a.id),
          ),
        ),
        title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(n.displayTitle, maxLines: 1),
        trailing: ReorderableDragStartListener(
          index: i,
          child: const Icon(Icons.drag_handle),
        ),
      );
    },
  );
}

/// Deleted photos, videos and sounds: back to their notes, or gone for
/// good; they go by themselves after the trash days of the settings.
class MediaTrashScreen extends StatefulWidget {
  const MediaTrashScreen({super.key});

  @override
  State<MediaTrashScreen> createState() => _MediaTrashScreenState();
}

/// How the media trash is ordered, and so grouped.
enum _TrashSort {
  date('По дате удаления'),
  note('По заметкам'),
  size('По размеру');

  final String label;
  const _TrashSort(this.label);
}

class _MediaTrashScreenState extends State<MediaTrashScreen> {
  // Kept while the app is open, like the gallery's.
  _TrashSort get _sort =>
      _TrashSort.values.asNameMap()[context.app.settings.views['trash']] ??
      _TrashSort.date;
  TrashFilter _filter = TrashFilter();
  static const _kinds = {'image', 'video', 'audio', 'file'};

  /// «Сегодня», «Вчера», «21 декабря».
  static String _dayOf(DateTime d, DateTime now) {
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
    return switch (days) {
      0 => 'Сегодня',
      1 => 'Вчера',
      _ => DateFormat(
        d.year == now.year ? 'd MMMM' : 'd MMMM y',
        'ru',
      ).format(d),
    };
  }

  final _sel = MediaSelection();

  @override
  void dispose() {
    _sel.dispose();
    super.dispose();
  }

  Future<void> _restore(List<TrashedMedia> list) async {
    final vault = context.vault;
    var moved = 0;
    for (final t in list) {
      final n = await vault.restoreMedia(t);
      if (n.id != t.nodeId) moved++;
    }
    _sel.clear();
    Toasts.instance.show(
      moved == 0
          ? 'Восстановлено: ${list.length}'
          : 'Восстановлено: ${list.length}; $moved — в заметку '
                '«${Vault.restoredTitle}»: их заметки удалены',
    );
  }

  Future<void> _purge(List<TrashedMedia> list) async {
    if (!await proveIf(context, AskAt.purge, 'Удалить навсегда') || !mounted) {
      return;
    }
    if (!await confirmLoved(
      context,
      list.length == 1
          ? 'Удалить навсегда?'
          : 'Удалить навсегда: ${list.length}?',
      loved: lovedTrash(context.vault, list),
    )) {
      return;
    }
    if (!mounted) return;
    await context.vault.purgeMedia(list);
    _sel.clear();
  }

  @override
  Widget build(BuildContext context) {
    return QuietBuilder(
      listenable: Listenable.merge([context.vault, _sel]),
      builder: (context, _) {
        final v = context.vault;
        final now = v.clock();
        final bin = trashShown(v);
        final any = bin.isNotEmpty;
        final found = [
          for (final t in bin)
            if (Trashed.file(v, t) case final x when _filter.fits(x, now)) x,
        ];
        final trash = [for (final x in found) x.media!];
        String title(TrashedMedia t) =>
            v.get(t.nodeId) == null ? '(удалена)' : v.nameOf(t.nodeId);
        int newest(TrashedMedia a, TrashedMedia b) =>
            b.deletedAt.compareTo(a.deletedAt);
        switch (_sort) {
          case _TrashSort.date:
            trash.sort(newest);
          case _TrashSort.note:
            trash.sort((a, b) {
              final c = naturalCompare(title(a), title(b));
              if (c != 0) return c;
              // Two notes of one title are not mixed.
              final k = a.nodeId.compareTo(b.nodeId);
              return k != 0 ? k : newest(a, b);
            });
          case _TrashSort.size:
            trash.sort(
              (a, b) => b.attachment.size.compareTo(a.attachment.size),
            );
        }
        final day = {
          for (final t in trash) t.attachment.id: _dayOf(t.deletedAt, now),
        };
        final bytes = {
          for (final t in trash) t.attachment.id: t.attachment.size,
        }.values.fold(0, (a, b) => a + b);
        final items = [
          for (final t in trash)
            (
              v.get(t.nodeId) ??
                  Node(id: t.nodeId, type: NodeType.note, title: '(удалена)'),
              t.attachment,
            ),
        ];
        final picked = [
          for (final t in trash)
            if (_sel.has(t.attachment)) t,
        ];
        final days = v.settings.trashDays;
        return Scaffold(
          appBar: _sel.active
              ? AppBar(
                  leading: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _sel.clear,
                  ),
                  title: Text('Выбрано ${_sel.length}'),
                  actions: [
                    factsButton(
                      key: const Key('trashInfo'),
                      () => showMediaFacts(context, [
                        for (final it in items)
                          if (_sel.has(it.$2)) it,
                      ]),
                    ),
                    TextButton(
                      key: const Key('trashRestore'),
                      onPressed: () => _restore(picked),
                      child: const Text('ВОССТАНОВИТЬ'),
                    ),
                    IconButton(
                      key: const Key('trashPurge'),
                      tooltip: 'Удалить навсегда',
                      icon: Icon(Icons.delete_forever, color: NColors.danger),
                      onPressed: () => _purge(picked),
                    ),
                  ],
                )
              : AppBar(
                  title: const Text('Корзина'),
                  actions: [
                    if (any)
                      IconButton(
                        key: const Key('trashFilter'),
                        tooltip: 'Фильтр',
                        icon: Icon(
                          Icons.filter_alt,
                          color: _filter.isEmpty ? null : NColors.yellow,
                        ),
                        onPressed: () async {
                          final r = await editTrashFilter(
                            context,
                            _filter,
                            kinds: _kinds,
                          );
                          if (r != null && mounted) {
                            setState(() => _filter = r.$1);
                          }
                        },
                      ),
                    if (trash.length > 1)
                      PopupMenuButton<_TrashSort>(
                        key: const Key('trashSort'),
                        icon: const Icon(Icons.sort),
                        tooltip: 'Порядок',
                        onSelected: (s) => setState(
                          () => context.app.keepView('trash', s.name),
                        ),
                        itemBuilder: (c) => [
                          for (final s in _TrashSort.values)
                            CheckedPopupMenuItem(
                              key: Key('trashSort_${s.name}'),
                              value: s,
                              checked: _sort == s,
                              child: Text(s.label),
                            ),
                        ],
                      ),
                    if (trash.isNotEmpty && _filter.isEmpty)
                      TextButton(
                        key: const Key('trashEmpty'),
                        onPressed: () => _purge([...trash]),
                        child: const Text('ОЧИСТИТЬ'),
                      ),
                  ],
                ),
          body: MediaGrid(
            items: items,
            selection: _sel,
            // A tap picks: deleted things are restored or removed, not
            // watched.
            onOpen: (it) => _sel.toggle(it.$2),
            groupOf: switch (_sort) {
              _TrashSort.date => (it) => day[it.$2.id],
              _TrashSort.note => (it) => it.$1.displayTitle,
              _TrashSort.size => null,
            },
            header: [
              if (!_filter.isEmpty)
                TrashFilterLine(
                  filter: _filter,
                  found: found,
                  kinds: _kinds,
                  onChanged: (f) => setState(() => _filter = f),
                  onPurge: () => purgeFound(context, found),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                child: Text(
                  (bytes > 0 ? 'Занимает ${formatSize(bytes)}. ' : '') +
                      (days > 0
                          ? 'Удалённое хранится $days дн., потом исчезает само. '
                                'Нажмите, чтобы выбрать и восстановить.'
                          : 'Удалённое хранится, пока корзину не очистить.'),
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
            ],
            empty: _Empty(
              any ? 'Под фильтр ничего не подошло' : 'Корзина пуста',
            ),
          ),
        );
      },
    );
  }
}
