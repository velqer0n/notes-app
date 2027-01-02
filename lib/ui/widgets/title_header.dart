import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart'
    show chaptersOf, markChapters, nextChapter, optionalChapter, readWhole;
import '../../data/story.dart' show manyWord;
import '../../data/releases.dart';
import 'release_banner.dart' show addReleaseToCalendar;

import '../../data/episodes.dart';
import '../../data/models.dart';
import '../../data/day_log.dart';
import '../../data/templates.dart';
import '../../data/title_faces.dart';
import '../../data/title_parts.dart';
import '../../data/vault.dart' show Vault, jsonClone;
import '../app_scope.dart';
import '../poster_clean.dart';
import '../poster_offers.dart';
import '../rated.dart';
import '../screens/makers_screen.dart' show MakerLine;
import '../theme.dart';
import '../screens/bodies/template_body.dart' show pickTags, tagDialog;
import '../manga/comic_about.dart' show editAboutOf;
import '../../data/media_tags.dart' show knownTags;
import '../../data/note_filter.dart';
import '../dialogs/dialogs.dart' show promptText;
import '../screens/search_screen.dart' show openFound;
import 'attachments_view.dart' show EncryptedImage, openImageViewer;
import 'episode_grid.dart' show episodeLabel, episodeWord;
import 'star_rating.dart';
import 'mark_watched.dart';
import 'watch_day.dart';
import 'toasts.dart' show Toasts, ToastAction;
import 'media_facts.dart';

/// Status as said for the kind: "Смотрю", "Читаю", "Играю"…
String statusLabel(String status, String kind) {
  final read = readKinds.contains(kind);
  final game = kind == 'Игра';
  return switch (status) {
    'Может быть' =>
      game
          ? 'Может пройду'
          : read
          ? 'Может прочитаю'
          : 'Может посмотрю',
    'Хочу' =>
      game
          ? 'Хочу пройти'
          : read
          ? 'Хочу прочитать'
          : 'Хочу посмотреть',
    'В процессе' =>
      game
          ? 'Играю'
          : read
          ? 'Читаю'
          : 'Смотрю',
    'Завершено' =>
      game
          ? 'Пройдено'
          : read
          ? 'Прочитано'
          : 'Просмотрено',
    'Жду' => 'Жду продолжения',
    'Отложено' => 'Отложено',
    'Брошено' => 'Брошено',
    _ => status,
  };
}

IconData statusIcon(String s) => switch (s) {
  'Может быть' => Icons.lightbulb_outline,
  'Хочу' => Icons.bookmark_border,
  'В процессе' => Icons.play_arrow_rounded,
  'Жду' => Icons.hourglass_top_rounded,
  'Завершено' => Icons.check_rounded,
  'Отложено' => Icons.pause_rounded,
  'Брошено' => Icons.close_rounded,
  _ => Icons.flag_outlined,
};

/// Top of a title (AniList style): poster, what it is, status, the score
/// in big digits with its word; tapping the score opens the stars.
class TitleHeader extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const TitleHeader({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  String? get _poster => node.gallery.firstOrNull;

  Future<void> _addPoster(BuildContext context) async {
    final vault = context.vault;
    final files = await context.services.pickImages();
    if (files.isEmpty) return;
    final old = _poster;
    final a = await vault.addFileAttachment(
      node,
      files.first,
      kind: AttachmentKind.image,
    );
    notePickedPoster(node, a.id);
    node.data['photoId'] = a.id;
    final g = node.data['gallery'];
    if (g is List) g.insert(0, a.id);
    if (old != null) await _drop(vault, old);
    onChanged();
  }

  /// The cover [id] was taken off: a poster shown nowhere else goes.
  Future<void> _drop(Vault vault, String id) async {
    final gone = await dropPosters(vault, node, {id: 'Постер'});
    toastPosterGone(vault, node, gone, () {
      _setPoster(id);
      node.data['gallery'] = [id, ...node.gallery.where((g) => g != id)];
      onChanged();
    });
  }

  void _setPoster(String id) {
    node.gallery = [id, ...node.gallery.where((g) => g != id)];
    node.data['photoId'] = id;
  }

  Future<void> _posterMenu(BuildContext context) async {
    final vault = context.vault;
    final poster = _poster;
    final images = [
      for (final a in node.attachments)
        if (a.kind == AttachmentKind.image) a.id,
    ];
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (poster != null)
                ListTile(
                  key: const Key('posterOpen'),
                  leading: const Icon(Icons.fullscreen),
                  title: const Text('Открыть'),
                  onTap: () => Navigator.pop(c, 'open'),
                ),
              ListTile(
                key: const Key('posterPick'),
                leading: const Icon(Icons.add_photo_alternate_outlined),
                title: Text(
                  poster == null ? 'Добавить постер' : 'Сменить из галереи',
                ),
                onTap: () => Navigator.pop(c, 'pick'),
              ),
              if (images.length > 1)
                ListTile(
                  key: const Key('posterChoose'),
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('Выбрать из картинок тайтла'),
                  subtitle: const Text('постеры сезонов, кадры'),
                  onTap: () => Navigator.pop(c, 'choose'),
                ),
              if (poster != null)
                ListTile(
                  key: const Key('posterInfo'),
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Сведения'),
                  onTap: () => Navigator.pop(c, 'info'),
                ),
              if (poster != null)
                ListTile(
                  key: const Key('posterRemove'),
                  leading: const Icon(Icons.hide_image_outlined),
                  title: const Text('Убрать с обложки'),
                  onTap: () => Navigator.pop(c, 'remove'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || r == null) return;
    switch (r) {
      case 'open':
        openImageViewer(context, node, node.gallery, 0);
      case 'info':
        await showMediaFacts(context, [
          for (final a in node.attachments)
            if (a.id == poster) (node, a),
        ]);
      case 'pick':
        await _addPoster(context);
      case 'choose':
        final id = await _choose(context, images);
        if (id == null) return;
        _setPoster(id);
        onChanged();
      case 'remove':
        node.gallery = node.gallery.where((g) => g != poster).toList();
        if (node.data['photoId'] == poster) node.data.remove('photoId');
        final first = node.gallery.firstOrNull;
        if (first != null) node.data['photoId'] = first;
        if (poster != null) await _drop(vault, poster);
        onChanged();
    }
  }

  Future<String?> _choose(BuildContext context, List<String> ids) =>
      choosePicture(context, ids, _poster);

  Widget _pill(
    BuildContext context,
    String text,
    Key? key, {
    VoidCallback? onTap,
  }) => Material(
    color: NColors.panelLight,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      key: key,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap ?? (viewMode ? null : () => _genres(context)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: NColors.textDim),
        ),
      ),
    ),
  );

  Future<void> _genres(BuildContext context) async {
    final f = node.template?.fields.where((x) => x.key == 'genres').firstOrNull;
    if (f == null) return;
    final picked = await pickTags(context, node, f, node.fieldValues(f));
    if (picked == null) return;
    if (picked.isEmpty) {
      node.data.remove('genres');
    } else {
      node.data['genres'] = picked;
    }
    onChanged();
  }

  /// Who made it, the language and the rest, in one window.
  Future<void> _about(BuildContext context) async {
    if (readKinds.contains(node.str('kind')) || chaptersOf(node).isNotEmpty) {
      await editAboutOf(context, node);
    } else {
      final a = await promptText(
        context,
        'Студия или автор',
        initial: node.str('author'),
      );
      if (a == null) return;
      a.trim().isEmpty
          ? node.data.remove('author')
          : node.data['author'] = a.trim();
    }
    onChanged();
  }

  /// All by the same author, artist or studio.
  Future<void> _byPeople(BuildContext context) async {
    final l = FilterPool(context.vault, [node]).has(node, Facet.people);
    if (l.isEmpty) return;
    var who = l.first;
    if (l.length > 1) {
      final x = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('Показать всё, что сделал'),
                dense: true,
              ),
              for (final x in l)
                ListTile(title: Text(x), onTap: () => Navigator.pop(c, x)),
            ],
          ),
        ),
      );
      if (x == null || !context.mounted) return;
      who = x;
    }
    openFound(context, NoteFilter.of(Facet.people, [who]));
  }

  Future<void> _tags(BuildContext context) async {
    final picked = await tagDialog(
      context,
      title: 'Теги',
      options: knownTags(context.vault),
      current: node.tags,
    );
    if (picked == null) return;
    node.tags = picked;
    onChanged();
  }

  /// Other names (English, Japanese, a second Russian one) right from the
  /// header: they are searched by, here and on Shikimori.
  Future<void> _aliases(BuildContext context) async {
    final f = node.template?.fields
        .where((x) => x.key == 'aliases')
        .firstOrNull;
    if (f == null) return;
    final picked = await pickTags(context, node, f, node.fieldValues(f));
    if (picked == null) return;
    if (picked.isEmpty) {
      node.data.remove('aliases');
    } else {
      node.data['aliases'] = picked;
    }
    onChanged();
  }

  Future<void> _status(BuildContext context) async {
    final kind = node.str('kind');
    final cur = node.str('status');
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final s in titleStatuses)
                ListTile(
                  key: Key('status_$s'),
                  leading: Icon(statusIcon(s)),
                  title: Text(statusLabel(s, kind)),
                  trailing: cur == s ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(c, s),
                ),
              if (cur.isNotEmpty)
                ListTile(
                  key: const Key('status_none'),
                  leading: const Icon(Icons.clear),
                  title: const Text('Без статуса'),
                  onTap: () => Navigator.pop(c, ''),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r.isEmpty) {
      node.data.remove('status');
    } else {
      final total = progressOf(node).total;
      final left = total - watchedTotal(node);
      final book = isRead(node);
      // Chapters that are here are read then too.
      final here = {
        if (r == 'Завершено' && book)
          for (final c in chaptersOf(node))
            if (!c.read && !optionalChapter(c)) c.id,
      };
      if (r == 'Завершено' && (total > 0 && left > 0 || here.isNotEmpty)) {
        String? day;
        if (left >= 3 || book) {
          day = await askWatchDay(
            context,
            read: book,
            subtitle: left <= 0
                ? 'Не прочитано глав: ${here.length}'
                : 'Осталось $left — отмечу всё '
                      '${book ? 'прочитанным' : 'просмотренным'}',
          );
          if (day == null) return;
        }
        if (total > 0 && left > 0) markRest(node, 1, total, day: day);
        if (here.isNotEmpty) markChapters(node, here, true, day: day);
      }
      node.data['status'] = r;
      if (r == 'Брошено') {
        node.data['dropAt'] = watchedTotal(node);
      }
    }
    onChanged();
    // Extras hold nothing up and have no day; they are asked about apart.
    final extra = {
      if (r == 'Завершено' && isRead(node))
        for (final c in chaptersOf(node))
          if (!c.read && optionalChapter(c)) c.id,
    };
    if (extra.isNotEmpty) {
      Toasts.instance.show(
        'Экстра и другие без номера не прочитаны: ${extra.length}',
        action: ToastAction('ОТМЕТИТЬ', () async {
          markChapters(node, extra, true);
          onChanged();
        }),
      );
    }
    if (r.isNotEmpty && context.mounted) _offerStatusFolder(context, r);
  }

  /// Titles sorted in folders by status («Смотрел», «Забросил»): the new
  /// status offers its folder. Only when the title sits in such a folder
  /// now — a universe or «Аниме» folder is left alone.
  void _offerStatusFolder(BuildContext context, String status) {
    final vault = context.vault;
    final parent = vault.get(node.parentId);
    if (parent == null || statusOfFolderName(parent.title) == null) return;
    if (statusOfFolderName(parent.title) == status) return;
    final candidates = [
      for (final f in vault.all)
        if (f.isFolder &&
            !vault.isHidden(f) &&
            !vault.isClosed(f) &&
            statusOfFolderName(f.title) == status)
          f,
    ];
    if (candidates.isEmpty) return;
    // A sibling of the folder it is in first.
    candidates.sort(
      (a, b) => (a.parentId == parent.parentId ? 0 : 1).compareTo(
        b.parentId == parent.parentId ? 0 : 1,
      ),
    );
    final to = candidates.first;
    Toasts.instance.show(
      'Перенести в «${to.displayTitle}»?',
      action: ToastAction('ПЕРЕНЕСТИ', () async {
        final saved = vault.remember([node.id]);
        await vault.move([node.id], to.id);
        logChange(vault, movedWords(vault, [node.id], to.id), saved);
        Toasts.instance.show('Теперь в «${to.displayTitle}»');
      }),
    );
  }

  Future<void> _rate(BuildContext context) async {
    final avg = partsAverage(node);
    final eps = episodeStats(node);
    final v = await pickRating(
      context,
      title: node.displayTitle,
      subtitle: [
        if (avg > 0) 'по сезонам ${_one(avg)}',
        if (eps.rated > 0)
          'по ${isRead(node) ? 'главам' : 'сериям'} ${_one(eps.avg)}',
      ].join(' · ').ifEmpty(null),
      value: node.shownRating,
      top: true,
    );
    if (v == null) return;
    if (v == 0) {
      node.data.remove('rating');
    } else {
      node.data['rating'] = v;
    }
    onChanged();
    if (context.mounted) afterRating(context.vault, node);
  }

  @override
  Widget build(BuildContext context) {
    final kind = node.str('kind');
    final status = node.str('status');
    final poster = _poster;
    final info = [
      if (kind.isNotEmpty) kind,
      if (node.str('year').isNotEmpty)
        node.str('year')
      else if (_partsYear(node).isNotEmpty)
        _partsYear(node),
      if (node.str('release').isNotEmpty) node.str('release').toLowerCase(),
      if (node.str('author').isNotEmpty) node.str('author'),
      for (final (k, before) in const [
        ('artists', 'рис. '),
        ('translators', 'перевод '),
        ('langs', ''),
      ])
        if (node.data[k] case final List l when l.isNotEmpty)
          '$before${l.join(', ')}',
    ].join(' · ');
    final genres = [
      for (final g in (node.data['genres'] as List?) ?? const []) '$g',
    ];
    final aliases = [
      for (final a in (node.data['aliases'] as List?) ?? const []) '$a',
    ];
    final avg = partsAverage(node);
    final eps = episodeStats(node);
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    return Padding(
      key: const Key('titleHeader'),
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            key: const Key('titlePoster'),
            onTap: poster != null
                ? () => openImageViewer(context, node, node.gallery, 0)
                : viewMode
                ? null
                : () => _addPoster(context),
            onLongPress: viewMode ? null : () => _posterMenu(context),
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  // Without a poster: a small "+ постер", not a big hole.
                  child: Container(
                    width: poster == null ? 64 : 100,
                    height: poster == null ? 92 : 144,
                    color: NColors.panel,
                    child: poster == null
                        ? Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_photo_alternate_outlined,
                                color: NColors.textDim,
                                size: 26,
                              ),
                              if (!viewMode)
                                Text(
                                  'постер',
                                  style: TextStyle(
                                    color: NColors.textDim,
                                    fontSize: 11,
                                  ),
                                ),
                            ],
                          )
                        : EncryptedImage(
                            attachmentId: poster,
                            fit: BoxFit.cover,
                            cacheWidth: 320,
                          ),
                  ),
                ),
                // A new poster (the title's or a part's) waits beside the
                // old one: a tap compares them.
                if (posterOffers(node).isNotEmpty)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: GestureDetector(
                      key: const Key('posterOffers'),
                      onTap: () => openPosterOffers(context, notes: [node]),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: context.accent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'новый ${posterOffers(node).length}',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!viewMode && poster != null)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: Material(
                      color: Colors.black54,
                      shape: const CircleBorder(),
                      child: InkWell(
                        key: const Key('posterEdit'),
                        customBorder: const CircleBorder(),
                        onTap: () => _posterMenu(context),
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(
                            Icons.edit,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (info.isNotEmpty)
                  InkWell(
                    key: const Key('titleInfo'),
                    onTap: () =>
                        viewMode ? _byPeople(context) : _about(context),
                    child: Text(info, style: dim),
                  ),
                MakerLine(node),
                if (aliases.isNotEmpty)
                  InkWell(
                    onTap: viewMode ? null : () => _aliases(context),
                    child: Text(
                      aliases.join(' · '),
                      key: const Key('titleAliases'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: dim.copyWith(fontStyle: FontStyle.italic),
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      key: const Key('statusChip'),
                      avatar: Icon(
                        statusIcon(status),
                        size: 18,
                        color: status.isEmpty ? null : Colors.black87,
                      ),
                      label: Text(
                        status.isEmpty
                            ? 'Статус'
                            : statusLabel(status, kind) +
                                  (node.timesWatched > 1
                                      ? ' ×${node.timesWatched}'
                                      : ''),
                        style: TextStyle(
                          color: status.isEmpty ? null : Colors.black87,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      backgroundColor: status.isEmpty ? null : context.accent,
                      side: BorderSide.none,
                      visualDensity: VisualDensity.compact,
                      onPressed: viewMode ? null : () => _status(context),
                    ),
                  ],
                ),
                // Genres: small pills on their own line under the status.
                if (genres.isNotEmpty || !viewMode) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final g in genres.take(genres.length > 4 ? 3 : 4))
                        _pill(
                          context,
                          g,
                          Key('genre_$g'),
                          // Read, not written: all with this genre.
                          onTap: viewMode
                              ? () => openFound(
                                  context,
                                  NoteFilter.of(Facet.marks, [g]),
                                )
                              : null,
                        ),
                      if (genres.length > 4)
                        _pill(
                          context,
                          '+${genres.length - 3}',
                          const Key('genresMore'),
                        ),
                      if (genres.isEmpty && !viewMode)
                        _pill(context, '+ Жанры', const Key('genresAdd')),
                      if (aliases.isEmpty && !viewMode)
                        _pill(
                          context,
                          '+ Другое название',
                          const Key('aliasesAdd'),
                          onTap: () => _aliases(context),
                        ),
                      if (!viewMode && node.str('author').isEmpty)
                        _pill(
                          context,
                          readKinds.contains(kind) ? '+ Автор' : '+ Студия',
                          const Key('authorAdd'),
                          onTap: () => _about(context),
                        ),
                      if (!viewMode && node.tags.isEmpty)
                        _pill(
                          context,
                          '+ Теги',
                          const Key('tagsAdd'),
                          onTap: () => _tags(context),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                InkWell(
                  key: const Key('titleScore'),
                  borderRadius: BorderRadius.circular(6),
                  onTap: viewMode ? null : () => _rate(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: node.rating > 0
                        ? RatingLabel(value: node.shownRating, size: 30)
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.star_border_rounded,
                                color: NColors.yellow,
                                size: 26,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                viewMode ? 'Без оценки' : 'Оценить',
                                style: const TextStyle(fontSize: 16),
                              ),
                            ],
                          ),
                  ),
                ),
                if ((avg > 0 && _one(avg) != _one(node.rating.toDouble())) ||
                    (eps.rated > 0 &&
                        _one(eps.avg) != _one(node.rating.toDouble())))
                  Text(
                    [
                      // Not the same number twice under the score.
                      if (avg > 0 && _one(avg) != _one(node.rating.toDouble()))
                        'по сезонам ${_one(avg)}',
                      if (eps.rated > 0 &&
                          _one(eps.avg) != _one(node.rating.toDouble()))
                        'по ${isRead(node) ? 'главам' : 'сериям'} ${_one(eps.avg)}',
                    ].join(' · '),
                    style: dim,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Смотрю дальше: 2 сезон · серия 5" with a big +1 (Trakt "Up next").
/// « · 14 дек. 2026» — the last day in the diary, if it is a day.
String _lastDay(Node n) {
  final days = [
    for (final e in n.diary)
      if (e.day.length == 10) e.day,
  ]..sort();
  if (days.isEmpty) return '';
  return ' · ${DateFormat('d MMM yyyy', 'ru').format(DateTime.parse(days.last))}';
}

class ContinueCard extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const ContinueCard({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    // Skipped episodes are not part of what is to be watched.
    final skipped = skippedLeft(node);
    // Extras (OVA, specials) not watched yet are not to be watched either.
    final extras = extraParts(node);
    final extrasLeft = extras.left;
    final total = progressOf(node).total > 0
        ? progressOf(node).total - skipped - extrasLeft
        : 0;
    final seen = watchedTotal(node);
    final next = nextEpisode(node);
    final kind = node.str('kind');
    final read = readKinds.contains(kind);
    final history = ViewingsView(
      node: node,
      viewMode: viewMode,
      onChanged: onChanged,
    );
    final now = episodeClock();
    // A film: no episodes to count, just «Посмотрел» and when.
    final movie = isMovie(node);
    if (movie && seen == 0) {
      if (viewMode) return const SizedBox.shrink();
      final done = node.str('status') == 'Завершено';
      return Container(
        key: const Key('continueCard'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: context.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.local_movies),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                done ? 'Просмотрено · когда — не отмечено' : 'Ещё не смотрел',
                style: const TextStyle(fontSize: 15),
              ),
            ),
            FilledButton.tonal(
              key: const Key('movieWatched'),
              onPressed: () async {
                final day = await askWatchDay(context);
                if (day == null || !context.mounted) return;
                if (progressOf(node).total == 0) setProgressTotal(node, 1);
                markWatched(node, 1, 1, day: day);
                node.data['status'] = 'Завершено';
                onChanged();
              },
              child: Text(done ? 'Когда?' : 'Посмотрел'),
            ),
          ],
        ),
      );
    }
    final airs = nextAiring(node, now);
    if (total > 0 && seen >= total && airs != null) {
      return Container(
        key: const Key('continueCard'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: context.accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.schedule),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    key: const Key('airingLine'),
                    onTap: viewMode ? null : () => _editAiring(context),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Догнал · $seen из $total',
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12.5,
                          ),
                        ),
                        Text(
                          'Новая серия — ${airingLabel(airs, now)}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('airingCalendar'),
                  tooltip: 'В календарь — каждую неделю',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.event_available_outlined),
                  onPressed: () => addReleaseToCalendar(
                    context,
                    Release(
                      node,
                      '${total + 1} ${isRead(node) ? 'глава' : 'серия'}',
                      airs,
                      weekly: true,
                    ),
                  ),
                ),
                if (!viewMode)
                  FilledButton.tonal(
                    key: const Key('airedPlus'),
                    onPressed: () {
                      addAiredEpisode(node);
                      onChanged();
                    },
                    child: const Text('Вышла'),
                  ),
              ],
            ),
            history,
          ],
        ),
      );
    }
    if (total > 0 && seen >= total) {
      // Parts announced but not out: the title is not over yet.
      final ahead = [
        for (final p in node.titleParts)
          if (p.ahead(now) && !p.extra)
            '${partLabel(node, p)} — анонс'
                '${p.year.isNotEmpty ? ', ${p.year}' : ''}',
      ];
      return Container(
        key: const Key('continueCard'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: NColors.ok.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  ahead.isEmpty ? Icons.check_circle : Icons.schedule,
                  color: NColors.ok,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        movie
                            ? 'Просмотрено${_lastDay(node)}'
                                  '${node.timesWatched > 1 ? ' · ${node.timesWatched} ${manyWord(node.timesWatched, 'раз', 'раза', 'раз')}' : ''}'
                            : '${read ? 'Прочитано' : 'Просмотрено'}'
                                  '${node.data['stoppedAt'] is String
                                      ? ''
                                      : extrasLeft > 0
                                      ? ' основное'
                                      : ahead.isEmpty
                                      ? ' всё'
                                      : ' вышедшее'} · $total'
                                  '${node.timesWatched > 1 ? ' · ${node.timesWatched} ${manyWord(node.timesWatched, 'раз', 'раза', 'раз')}' : ''}',
                        key: const Key('doneLine'),
                        style: const TextStyle(fontSize: 15),
                      ),
                      if (node.data['stoppedAt'] is String)
                        Text(
                          node.str('stoppedAt').isEmpty
                              ? 'Дальше не стал'
                              : 'Остановился на: ${node.str('stoppedAt')}'
                                    ' · дальше не стал',
                          key: const Key('stoppedLine'),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12.5,
                          ),
                        ),
                      if (extrasLeft > 0)
                        Text(
                          'Допы: ${extras.done} из ${extras.total}'
                          ' (осталось ${extras.left} ${read ? 'гл.' : 'эп.'})'
                          ' — можно потом',
                          key: const Key('extrasLine'),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12.5,
                          ),
                        ),
                      if (ahead.isNotEmpty)
                        Text(
                          'Дальше: ${ahead.join(', ')}',
                          key: const Key('aheadLine'),
                          style: TextStyle(
                            color: NColors.textDim,
                            fontSize: 12.5,
                          ),
                        ),
                    ],
                  ),
                ),
                if (!viewMode)
                  TextButton.icon(
                    key: const Key('rewatch'),
                    icon: const Icon(Icons.replay, size: 18),
                    label: Text(read ? 'Перечитать' : 'Пересмотреть'),
                    onPressed: () => _rewatch(context, read),
                  ),
              ],
            ),
            if (!viewMode && node.data['stoppedAt'] is String)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('stoppedUndo'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () {
                    unfinish(node);
                    onChanged();
                  },
                  child: Text(read ? 'Читать дальше' : 'Смотреть дальше'),
                ),
              ),
            Row(
              children: [
                Expanded(child: _tradition(context)),
                if (!viewMode && !read && _mayStillAir(node, now, ahead))
                  TextButton(
                    key: const Key('airingSet'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _editAiring(context),
                    child: const Text('Ещё выходит'),
                  ),
              ],
            ),
            history,
          ],
        ),
      );
    }
    // Marked as seen, but the episodes were not: no "start watching".
    // A comic read whole has no next chapter, whatever its status says.
    if (node.str('status') == 'Завершено' && node.viewNo <= 1 ||
        readWhole(node)) {
      return Container(
        key: const Key('continueCard'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: NColors.ok.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle, color: NColors.ok),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${read ? 'Прочитано' : 'Просмотрено'}'
                    '${total == 0
                        ? ''
                        : seen == 0
                        ? ' · ${read ? 'главы' : 'серии'} не отмечены'
                        : ' · отмечено $seen из $total'}',
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
                // Read before the app began to say so by itself.
                if (!viewMode && node.str('status') == 'В процессе')
                  TextButton(
                    key: const Key('sayRead'),
                    onPressed: () {
                      node.data['status'] = 'Завершено';
                      // A new chapter will take it up again.
                      node.data['selfDone'] = true;
                      onChanged();
                    },
                    child: const Text('Убрать из «Читаю»'),
                  )
                else if (!viewMode && total > seen)
                  TextButton(
                    key: const Key('markAllSeen'),
                    onPressed: () async {
                      final left = total - seen;
                      String? day;
                      if (left >= 3 || read) {
                        day = await askWatchDay(
                          context,
                          read: read,
                          subtitle:
                              'Отмечу $left '
                              '${read ? 'прочитанными' : 'просмотренными'}',
                        );
                        if (day == null || !context.mounted) return;
                      }
                      // Skipped ones stay unwatched (markWatched leaves them).
                      markRest(node, 1, progressOf(node).total, day: day);
                      node.data['status'] = 'Завершено';
                      onChanged();
                    },
                    child: const Text('Отметить все'),
                  ),
              ],
            ),
            history,
          ],
        ),
      );
    }
    if (viewMode && seen == 0) return const SizedBox.shrink();
    // The chapters are here: their own card says what is next.
    if (node.viewNo <= 1 && nextChapter(node) != null) {
      return const SizedBox.shrink();
    }
    final at = partOf(node, next);
    final partLen = at == null ? 0 : at.$1.to - at.$1.from + 1;
    // One part covering everything: «из 12 · всего 5 из 12» says it twice.
    // «Глава 51» is not one of 36 either.
    final ofPart =
        at == null || partLen == total || firstNumber(node, at.$1) != 1
        ? ''
        : 'из $partLen · ';
    final accent = context.accent;
    return Container(
      key: const Key('continueCard'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            node.viewNo > 1
                ? '${read ? 'ПЕРЕЧИТЫВАЮ' : 'ПЕРЕСМАТРИВАЮ'} · '
                      '${timesLabel(node.viewNo).toUpperCase()}'
                : seen == 0
                ? (read ? 'НАЧАТЬ ЧИТАТЬ' : 'НАЧАТЬ СМОТРЕТЬ')
                : (read ? 'ЧИТАЮ ДАЛЬШЕ' : 'СМОТРЮ ДАЛЬШЕ'),
            style: TextStyle(
              color: NColors.textDim,
              fontSize: 11.5,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episodeLabel(node, next),
                      key: const Key('continueLabel'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      total > 0
                          ? '$ofPart${read ? 'прочитано' : 'всего'} $seen из $total'
                                '${skipped > 0 ? ' · не смотрю $skipped' : ''}'
                                '${extrasLeft > 0 ? ' · допы ${extras.done} из ${extras.total}' : ''}'
                          : '${read ? 'прочитано' : 'просмотрено'} $seen',
                      style: TextStyle(color: NColors.textDim, fontSize: 12.5),
                    ),
                    if (airs != null)
                      InkWell(
                        key: const Key('airingLine'),
                        onTap: viewMode ? null : () => _editAiring(context),
                        child: Text(
                          'новая серия — ${airingLabel(airs, now)}',
                          style: TextStyle(color: accent, fontSize: 12.5),
                        ),
                      ),
                  ],
                ),
              ),
              if (!viewMode)
                FilledButton.icon(
                  key: const Key('continuePlus'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: Text('1 ${episodeWord(node).toLowerCase()}'),
                  onPressed: () {
                    final saved = jsonClone(node.data);
                    toggleWatched(node, next);
                    onChanged();
                    // A tap by mistake is one «ОТМЕНИТЬ» away.
                    Toasts.instance.show(
                      '${episodeLabel(node, next)} ✓',
                      action: ToastAction('ОТМЕНИТЬ', () {
                        node.data = jsonClone(saved);
                        onChanged();
                      }),
                    );
                  },
                ),
            ],
          ),
          if (total > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(
                value: (seen / total).clamp(0.0, 1.0),
                minHeight: 5,
                borderRadius: BorderRadius.circular(3),
                backgroundColor: NColors.background,
              ),
            ),
          if (!viewMode)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('markSpans'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.playlist_add_check, size: 18),
                label: Text(
                  read ? 'Отметить прочитанное' : 'Отметить просмотренное',
                ),
                onPressed: () async {
                  if (await markWatchedSpans(context, node)) onChanged();
                },
              ),
            ),
          if (!viewMode && seen > 0 && partsToStop(node).isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('finishHere'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.flag_outlined, size: 18),
                label: const Text('Хватит — закончить здесь'),
                onPressed: () => _finishHere(context, read),
              ),
            ),
          history,
        ],
      ),
    );
  }

  /// «Хватит»: what is left of the main story becomes «не смотрю».
  Future<void> _finishHere(BuildContext context, bool read) async {
    final stop = partsToStop(node);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('Закончить здесь?'),
        content: Text(
          'Для вас тайтл будет завершён. «Не ${read ? 'читаю' : 'смотрю'}»: '
          '${stop.map((p) => partLabel(node, p)).join(', ')}.\n\n'
          'Что уже ${read ? 'прочитано' : 'просмотрено'} и оценки — '
          'остаются; передумаете — «${read ? 'Читать' : 'Смотреть'} дальше».',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('ОТМЕНА'),
          ),
          FilledButton(
            key: const Key('finishHereOk'),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Закончить'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    finishHere(node);
    onChanged();
  }

  /// When new episodes come out: a weekday (the next date) or "finished".
  Future<void> _editAiring(BuildContext context) async {
    final now = episodeClock();
    final cur = nextAiring(node, now);
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('airingPick'),
                leading: const Icon(Icons.event),
                title: const Text('Когда следующая серия?'),
                subtitle: const Text('Дальше — каждую неделю в этот день'),
                onTap: () => Navigator.pop(c, 'pick'),
              ),
              if (cur != null)
                ListTile(
                  key: const Key('airingEnded'),
                  leading: const Icon(Icons.done_all),
                  title: const Text('Сериал закончился'),
                  onTap: () => Navigator.pop(c, 'end'),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'end') {
      setAiring(node, null);
      setProgress(node, watchedTotal(node));
      onChanged();
      return;
    }
    final d = await showDatePicker(
      context: context,
      initialDate: cur ?? now,
      firstDate: now.subtract(const Duration(days: 7)),
      lastDate: now.add(const Duration(days: 366)),
    );
    if (d == null) return;
    setAiring(node, d);
    if (node.str('status') == 'Завершено') node.data['status'] = 'В процессе';
    onChanged();
  }

  Widget _tradition(BuildContext context) {
    final m = traditionMonth(node);
    if (viewMode && m == 0) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const Key('tradition'),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          visualDensity: VisualDensity.compact,
        ),
        icon: Icon(
          m == 0 ? Icons.event_repeat_outlined : Icons.event_repeat,
          size: 18,
        ),
        label: Text(
          m == 0
              ? 'Сделать традицией'
              : 'Традиция: каждый год в ${monthNames[m - 1]}',
        ),
        onPressed: viewMode ? null : () => _pickTradition(context),
      ),
    );
  }

  Future<void> _pickTradition(BuildContext context) async {
    final cur = traditionMonth(node);
    final r = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Пересматривать каждый год — в каком месяце напомнить?',
                  style: TextStyle(fontSize: 15),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 1; i <= 12; i++)
                      ChoiceChip(
                        key: Key('tradMonth_$i'),
                        label: Text(
                          DateFormat.LLLL('ru').format(DateTime(2000, i)),
                        ),
                        selected: cur == i,
                        onSelected: (_) => Navigator.pop(c, i),
                      ),
                  ],
                ),
                if (cur != 0)
                  TextButton(
                    key: const Key('tradOff'),
                    onPressed: () => Navigator.pop(c, 0),
                    child: const Text('Больше не традиция'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (r == null) return;
    if (r == 0) {
      node.data.remove('tradition');
    } else {
      node.data['tradition'] = r;
    }
    onChanged();
  }

  Future<void> _rewatch(BuildContext context, bool read) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('rewatchNow'),
                leading: const Icon(Icons.replay),
                title: Text(read ? 'Начать перечитывать' : 'Начать пересмотр'),
                subtitle: const Text(
                  'отметки начнутся заново, этот раз сохранится в истории '
                  '(даты и оценка); оценки серий останутся',
                ),
                onTap: () => Navigator.pop(c, 'now'),
              ),
              ListTile(
                key: const Key('rewatchPast'),
                leading: const Icon(Icons.history),
                title: Text(
                  read ? 'Уже перечитывал раньше' : 'Уже пересматривал раньше',
                ),
                subtitle: const Text('просто добавлю в историю'),
                onTap: () => Navigator.pop(c, 'past'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'now') {
      startRewatch(node);
      onChanged();
      return;
    }
    final day = await askWatchDay(
      context,
      title: read ? 'Когда перечитывал?' : 'Когда пересматривал?',
    );
    if (day == null || !context.mounted) return;
    final rating = await pickRating(
      context,
      title: 'Оценка в тот раз',
      subtitle: 'можно пропустить',
      value: 0,
      top: true,
    );
    addPastViewing(
      node,
      Viewing(
        from: day,
        to: day,
        rating: rating ?? 0,
        count: progressOf(node).total,
      ),
    );
    onChanged();
  }
}

/// "1-й раз · янв – мар 2020 · ★ 9" for every earlier time through.
class ViewingsView extends StatelessWidget {
  final Node node;
  final bool viewMode;
  final VoidCallback onChanged;
  const ViewingsView({
    super.key,
    required this.node,
    required this.viewMode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final views = node.pastViews;
    if (views.isEmpty) return const SizedBox.shrink();
    final dim = TextStyle(color: NColors.textDim, fontSize: 12.5);
    final cur = currentSpan(node);
    return Padding(
      key: const Key('viewsBlock'),
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, v) in views.indexed)
            InkWell(
              key: Key('view_$i'),
              onTap: viewMode ? null : () => _edit(context, i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(timesLabel(i + 1), style: dim),
                    ),
                    Expanded(child: Text(spanLabel(v.from, v.to))),
                    if (v.rating > 0) ...[
                      const Icon(
                        Icons.star_rounded,
                        size: 16,
                        color: NColors.yellow,
                      ),
                      Text(' ${v.rating}'),
                    ],
                  ],
                ),
              ),
            ),
          Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(timesLabel(views.length + 1), style: dim),
              ),
              Expanded(
                child: Text(cur == null ? 'сейчас' : spanLabel(cur.$1, cur.$2)),
              ),
              if (node.rating > 0) ...[
                const Icon(Icons.star_rounded, size: 16, color: NColors.yellow),
                Text(' ${node.shownRating}'),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, int i) async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('viewDate'),
                leading: const Icon(Icons.edit_calendar),
                title: const Text('Когда это было'),
                onTap: () => Navigator.pop(c, 'date'),
              ),
              ListTile(
                key: const Key('viewRate'),
                leading: const Icon(Icons.star_border_rounded),
                title: const Text('Оценка в тот раз'),
                onTap: () => Navigator.pop(c, 'rate'),
              ),
              ListTile(
                key: const Key('viewDelete'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('Убрать из истории'),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    final views = node.pastViews;
    switch (r) {
      case 'delete':
        views.removeAt(i);
      case 'date':
        final d = await askWatchDay(context, title: 'Когда это было?');
        if (d == null) return;
        views[i]
          ..from = d
          ..to = d;
      case 'rate':
        final v = await pickRating(
          context,
          title: timesLabel(i + 1),
          value: views[i].rating,
          top: true,
        );
        if (v == null) return;
        views[i].rating = v;
    }
    node.pastViews = views;
    onChanged();
  }
}

String _one(double v) => v == v.roundToDouble()
    ? '${v.round()}'
    : v.toStringAsFixed(1).replaceAll('.', ',');

extension on String {
  String? ifEmpty(String? other) => isEmpty ? other : this;
}

/// A grid of a title's pictures to pick one from ([current] outlined).
Future<String?> choosePicture(
  BuildContext context,
  List<String> ids,
  String? current, {
  String title = 'Постер',
}) => showDialog<String>(
  context: context,
  builder: (c) => AlertDialog(
    title: Text(title),
    content: SizedBox(
      width: double.maxFinite,
      child: GridView.count(
        padding: EdgeInsets.zero,
        shrinkWrap: true,
        crossAxisCount: 3,
        childAspectRatio: 0.7,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        children: [
          for (final id in ids)
            InkWell(
              key: Key('posterOpt_$id'),
              onTap: () => Navigator.pop(c, id),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  decoration: BoxDecoration(
                    border: id == current
                        ? Border.all(color: NColors.yellow, width: 3)
                        : null,
                  ),
                  child: EncryptedImage(
                    attachmentId: id,
                    fit: BoxFit.cover,
                    cacheWidth: 240,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  ),
);

/// Years of a title (its own, then its parts'), as numbers.
Iterable<int> _years(Node node) sync* {
  final re = RegExp(r'\d{4}');
  for (final m in re.allMatches(node.str('year'))) {
    yield int.parse(m.group(0)!);
  }
  for (final p in node.titleParts) {
    for (final m in re.allMatches(p.year)) {
      yield int.parse(m.group(0)!);
    }
  }
}

/// The span of the parts' years, for a header with no year of its own.
String _partsYear(Node node) {
  final ys = [
    for (final p in node.titleParts)
      for (final m in RegExp(r'\d{4}').allMatches(p.year))
        int.parse(m.group(0)!),
  ];
  if (ys.isEmpty) return '';
  ys.sort();
  return ys.first == ys.last ? '${ys.first}' : '${ys.first}–${ys.last}';
}

/// «Ещё выходит» only makes sense for a title that may still be airing:
/// nothing announced ahead, not finished on purpose, and recent enough.
bool _mayStillAir(Node node, DateTime now, List<String> ahead) {
  if (isMovie(node)) return false;
  if (ahead.isNotEmpty || node.data['stoppedAt'] is String) return false;
  final ys = _years(node).toList();
  if (ys.isEmpty) return true;
  return ys.reduce((a, b) => a > b ? a : b) >= now.year - 1;
}
