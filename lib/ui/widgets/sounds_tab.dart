import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../../editor/sound_editor_screen.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'attachments_view.dart'
    show downloadAttachments, formatSize, shareAttachment;
import 'audio_player.dart';
import 'gallery_home.dart';
import 'media_gallery.dart';
import 'media_grid.dart';
import 'media_notes.dart';
import 'now_playing.dart';
import 'quiet_builder.dart';
import '../loved.dart';
import 'media_facts.dart';

/// Every sound of the notes, outside locked and hidden places.
List<MediaItem> allSounds(BuildContext context) => eachOnce([
  for (final it in allMedia(context.vault, audio: true))
    if (it.$2.kind == AttachmentKind.audio) it,
]);

/// «1 звук», «3 звука», «12 звуков».
String soundsCount(int n) {
  final d = n % 10, h = n % 100;
  final w = d == 1 && h != 11
      ? 'звук'
      : d >= 2 && d <= 4 && (h < 12 || h > 14)
      ? 'звука'
      : 'звуков';
  return '$n $w';
}

/// Sounds taken out of a video («… (звук).m4a»).
bool fromVideo(Attachment a) => a.name.contains('(звук)');

void _play(List<MediaItem> items, int index, {bool shuffle = false}) {
  if (items.isEmpty) return;
  final np = NowPlaying.instance;
  np.setShuffle(shuffle);
  np.playTracks(tracksOf(items), shuffle ? -1 : index);
}

/// «Звуки» of the gallery: playlists on top, then every sound; a tap plays
/// from it on, a long press selects.
class SoundsTab extends StatefulWidget {
  final String query;
  final GallerySort sort;
  const SoundsTab({super.key, this.query = '', this.sort = GallerySort.added});

  @override
  State<SoundsTab> createState() => _SoundsTabState();
}

class _SoundsTabState extends State<SoundsTab> {
  final _sel = MediaSelection();

  @override
  void dispose() {
    _sel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => QuietBuilder(
    // The rows follow the player by themselves.
    listenable: Listenable.merge([context.vault, _sel]),
    builder: (context, _) {
      final v = context.vault;
      final q = widget.query.trim().toLowerCase();
      final sounds = allSounds(context);
      final (all, groupOf) = _sorted([
        for (final it in sounds)
          if (soundFits(it, q)) it,
      ]);
      final lists = [
        for (final al in v.media.albums)
          if (al.isPlaylist && al.name.toLowerCase().contains(q)) al,
      ];
      final video = sounds.where((it) => fromVideo(it.$2)).length;
      // Headings and rows in one line: only what is seen is built.
      final lines = <Object>[];
      String? was;
      for (final (i, it) in all.indexed) {
        final h = groupOf?.call(it);
        if (h != null && h != was) lines.add(h);
        was = h;
        lines.add(i);
      }
      return PopScope(
        canPop: !_sel.active,
        onPopInvokedWithResult: (did, _) {
          if (!did) _sel.clear();
        },
        child: Column(
          children: [
            if (_sel.active) SoundsPickBar(selection: _sel, all: all),
            Expanded(
              child: CustomScrollView(
                key: const Key('soundsList'),
                slivers: [
                  SliverList.list(
                    children: [
                      if (all.isNotEmpty)
                        _PlayButtons(all, 'sounds', all: true),
                      if (q.isEmpty || lists.isNotEmpty) ...[
                        _heading('Плейлисты'),
                        SizedBox(
                          height: MediaQuery.textScalerOf(context)
                              .scale(96)
                              .clamp(96, 150),
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            children: [
                              if (q.isEmpty) ...[
                                _PlaylistCard(
                                  key: const Key('playlistFavorites'),
                                  title: 'Избранное',
                                  sub: soundsCount(
                                    favoriteSounds(context).length,
                                  ),
                                  icon: Icons.favorite,
                                  color: NColors.danger,
                                  onTap: () => openLovedSounds(context),
                                ),
                                _PlaylistCard(
                                  key: const Key('playlistNew'),
                                  title: 'Новый',
                                  sub: 'плейлист',
                                  icon: Icons.add,
                                  onTap: () => _newPlaylist(context),
                                ),
                              ],
                              for (final al in lists)
                                _PlaylistCard(
                                  key: Key('playlistCard_${al.name}'),
                                  title: al.name,
                                  sub: v.albumOpen(al)
                                      ? soundsCount(albumItems(v, al).length)
                                      : 'под паролем',
                                  icon: v.albumOpen(al)
                                      ? Icons.queue_music
                                      : Icons.lock_outline,
                                  onTap: () async {
                                    if (await openedAlbum(context, al) &&
                                        context.mounted) {
                                      await _open(context, al.name, album: al);
                                    }
                                  },
                                ),
                              if (q.isEmpty && video > 0)
                                _PlaylistCard(
                                  key: const Key('playlistVideo'),
                                  title: 'Звук из видео',
                                  sub: soundsCount(video),
                                  icon: Icons.movie_outlined,
                                  onTap: () => _open(
                                    context,
                                    'Звук из видео',
                                    ready: (c) => [
                                      for (final it in allSounds(c))
                                        if (fromVideo(it.$2)) it,
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                      _heading(
                        q.isEmpty
                            ? 'Все звуки · ${all.length}'
                            : 'Нашлось · ${all.length}',
                      ),
                      if (all.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(
                            q.isEmpty
                                ? 'Аудио из заметок появится здесь'
                                : 'Ничего не нашлось',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                    ],
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.only(bottom: 24),
                    sliver: SliverList.builder(
                      itemCount: lines.length,
                      itemBuilder: (context, at) {
                        final line = lines[at];
                        if (line is String) return _heading(line);
                        final i = line as int;
                        return SoundRow(
                          item: all[i],
                          selected: _sel.has(all[i].$2),
                          trailing: _sel.active ? null : SoundMenu(all[i]),
                          onTap: _sel.active
                              ? () => _sel.toggle(all[i].$2)
                              : () => _play(all, i),
                          onLongPress: () => _sel.toggle(all[i].$2),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  /// As the gallery sorts, but what came on one day keeps the order of its
  /// note: an album of songs is not played from its end.
  (List<MediaItem>, String? Function(MediaItem)?) _sorted(
    List<MediaItem> items,
  ) {
    final (l, groupOf) = sortMedia(items, widget.sort, DateSplit.of(context));
    if (widget.sort != GallerySort.added) return (l, groupOf);
    final at = {for (final (i, it) in items.indexed) it: i};
    int day(MediaItem it) {
      final d = it.$2.createdAt;
      return d.year * 10000 + d.month * 100 + d.day;
    }

    l.sort((a, b) {
      final d = day(b).compareTo(day(a));
      return d != 0 ? d : at[a]!.compareTo(at[b]!);
    });
    return (l, groupOf);
  }

  Widget _heading(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
    child: Text(
      t,
      style: TextStyle(color: NColors.textDim, fontWeight: FontWeight.w600),
    ),
  );

  Future<void> _newPlaylist(BuildContext context) async {
    final v = context.vault;
    final name = await promptText(
      context,
      'Новый плейлист',
      hint: 'Название',
      ok: 'СОЗДАТЬ',
      required: true,
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;
    final al = await v.createAlbum(name.trim(), kind: 'playlist');
    if (context.mounted) {
      // An empty list asks to be filled at once.
      unawaited(_open(context, al.name, album: al, fill: true));
    }
  }

  Future<void> _open(
    BuildContext context,
    String title, {
    MediaAlbum? album,
    List<MediaItem> Function(BuildContext)? ready,
    bool fill = false,
  }) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) =>
          PlaylistScreen(title: title, album: album, ready: ready, fill: fill),
    ),
  );
}

class _PlaylistCard extends StatelessWidget {
  final String title, sub;
  final IconData icon;
  final Color? color;
  final VoidCallback onTap;
  const _PlaylistCard({
    super.key,
    required this.title,
    required this.sub,
    required this.icon,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Material(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          width: 120,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: color ?? NColors.yellow),
                const Spacer(),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  sub,
                  maxLines: 1,
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// One sound in a list: what plays now is yellow with a bar icon.
class SoundRow extends StatelessWidget {
  final MediaItem item;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final Widget? leading;
  const SoundRow({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.trailing,
    this.leading,
  });

  @override
  Widget build(BuildContext context) => PartBuilder(
    listenable: NowPlaying.instance,
    pick: () {
      final np = NowPlaying.instance;
      final now = np.current?.id == item.$2.id;
      return (now, now && np.playing);
    },
    builder: _row,
  );

  Widget _row(BuildContext context) {
    final (n, a) = item;
    final np = NowPlaying.instance;
    final now = np.current?.id == a.id;
    final resume = context.vault.media.resume[a.id];
    return ListTile(
      key: Key('soundTile_${a.id}'),
      selected: selected,
      selectedTileColor: NColors.yellow.withValues(alpha: 0.15),
      leading:
          leading ??
          Icon(
            selected
                ? Icons.check_circle
                : now && np.playing
                ? Icons.equalizer
                : Icons.music_note,
            color: selected || now ? NColors.yellow : NColors.textDim,
          ),
      title: Text(
        soundTitle(a.name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: now ? NColors.yellow : null),
      ),
      subtitle: Text(
        [
          n.displayTitle,
          formatSize(a.size),
          if (resume != null && !now)
            'остановились на ${fmtTime(Duration(milliseconds: resume))}',
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (context.vault.media.favorites.contains(a.id))
            Icon(
              Icons.favorite,
              key: Key('soundFav_${a.id}'),
              size: 16,
              color: NColors.danger,
            ),
          if (trailing case final t?) t else const SizedBox(width: 12),
        ],
      ),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

/// «Избранное» of the sounds.
Future<void> openLovedSounds(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(
    builder: (_) => const PlaylistScreen(
      title: 'Избранное',
      ready: favoriteSounds,
      favorites: true,
    ),
  ),
);

/// The sounds marked with a heart, the newest mark first.
List<MediaItem> favoriteSounds(BuildContext context) {
  final by = {for (final it in allSounds(context)) it.$2.id: it};
  return [
    for (final id in context.vault.media.favorites.toList().reversed) ?by[id],
  ];
}

/// Found by its name or by the note it is in; [q] in small letters.
bool soundFits(MediaItem it, String q) =>
    q.isEmpty ||
    it.$2.name.toLowerCase().contains(q) ||
    it.$1.displayTitle.toLowerCase().contains(q);

/// Hearts for all of [items] at once, or off all of them.
Future<void> _heart(Vault v, List<MediaItem> items, bool on) async {
  for (final it in items) {
    on ? v.media.favorites.add(it.$2.id) : v.media.favorites.remove(it.$2.id);
  }
  await v.saveMedia();
}

/// Takes [items] out of a playlist, or out of the favourites (no [album]).
Future<void> _takeOut(
  Vault v,
  List<MediaItem> items, {
  MediaAlbum? album,
}) async {
  final ids = {for (final it in items) it.$2.id};
  final List<MediaRef> was = [...?album?.items];
  final hearts = [...v.media.favorites];
  if (album != null) {
    album.items.removeWhere((r) => ids.contains(r.att));
  } else {
    v.media.favorites.removeAll(ids);
  }
  await v.saveMedia();
  final name = items.length == 1
      ? '«${soundTitle(items.single.$2.name)}»'
      : soundsCount(items.length);
  Toasts.instance.show(
    album == null ? '$name — не в избранном' : '$name — не в плейлисте',
    action: ToastAction('ОТМЕНИТЬ', () async {
      if (album != null) {
        // What was added meanwhile stays.
        final back = {for (final r in was) r.att};
        album.items = [
          ...was,
          for (final r in album.items)
            if (!back.contains(r.att)) r,
        ];
      } else {
        final now = [...v.media.favorites];
        v.media.favorites
          ..clear()
          ..addAll(hearts)
          ..addAll(now);
      }
      await v.saveMedia();
    }),
  );
}

/// What can be done with one sound or several: the same in every list.
Future<bool> _soundAction(
  BuildContext context,
  String what,
  List<MediaItem> items, {
  MediaAlbum? album,
}) async {
  final v = context.vault;
  final np = NowPlaying.instance;
  final (n, a) = items.first;
  switch (what) {
    case 'info':
      await showMediaFacts(context, items);
      // They stay picked.
      return false;
    case 'next':
      np.playNext(tracksOf(items));
    case 'queue':
      np.addToQueue(tracksOf(items));
    case 'heart':
      final all = items.every((it) => v.media.favorites.contains(it.$2.id));
      await _heart(v, items, !all);
    case 'playlist':
      return pickAlbumFor(context, items);
    case 'out':
      await _takeOut(v, items, album: album);
    case 'open':
      await showMediaNotes(context, a);
    case 'edit':
      await editSound(context, n, a);
    case 'note':
      return addMediaToNotes(context, [for (final it in items) it.$2]);
    case 'download':
      await downloadAttachments(context, [for (final it in items) it.$2]);
    case 'share':
      await shareAttachment(context, a);
    case 'trash':
      return trashFromGallery(context, items);
  }
  return true;
}

/// «⋮» of a sound in a list.
class SoundMenu extends StatelessWidget {
  final MediaItem item;

  /// The playlist it stands in.
  final MediaAlbum? album;

  /// Stands in the favourites: its heart takes it out of the list.
  final bool favorites;
  const SoundMenu(this.item, {super.key, this.album, this.favorites = false});

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    key: Key('soundMenu_${item.$2.id}'),
    onSelected: (k) => _soundAction(context, k, [item], album: album),
    itemBuilder: (c) => [
      const PopupMenuItem(value: 'next', child: Text('Играть следующим')),
      const PopupMenuItem(value: 'queue', child: Text('В конец очереди')),
      if (!favorites)
        PopupMenuItem(
          key: const Key('soundHeart'),
          value: 'heart',
          child: Text(
            context.vault.media.favorites.contains(item.$2.id)
                ? 'Убрать из избранного'
                : 'В избранное',
          ),
        ),
      PopupMenuItem(
        key: const Key('soundPlaylist'),
        value: 'playlist',
        child: Text(album == null ? 'В плейлист' : 'В другой плейлист'),
      ),
      if (album != null || favorites)
        PopupMenuItem(
          key: const Key('playlistItemOut'),
          value: 'out',
          child: Text(
            favorites ? 'Убрать из избранного' : 'Убрать из плейлиста',
          ),
        ),
      const PopupMenuItem(value: 'open', child: Text('Заметки, где он есть')),
      const PopupMenuItem(value: 'edit', child: Text('Изменить')),
      const PopupMenuItem(value: 'download', child: Text('Скачать')),
      const PopupMenuItem(value: 'share', child: Text('Поделиться')),
      const PopupMenuItem(value: 'info', child: Text('Сведения')),
    ],
  );
}

/// The bar over a list while sounds of it are picked.
class SoundsPickBar extends StatelessWidget {
  final MediaSelection selection;
  final List<MediaItem> all;
  final MediaAlbum? album;
  final bool favorites;
  const SoundsPickBar({
    super.key,
    required this.selection,
    required this.all,
    this.album,
    this.favorites = false,
  });

  @override
  Widget build(BuildContext context) {
    final sel = selection;
    final picked = sel.of(all);
    final one = picked.length == 1;
    final hearts = context.vault.media.favorites;
    final fav =
        picked.isNotEmpty && picked.every((it) => hearts.contains(it.$2.id));
    Future<void> act(String what) async {
      if (picked.isEmpty) return;
      if (await _soundAction(context, what, picked, album: album)) sel.clear();
    }

    Widget b(String key, IconData icon, String tip, VoidCallback f) =>
        IconButton(
          key: Key(key),
          tooltip: tip,
          icon: Icon(icon),
          onPressed: picked.isEmpty ? null : f,
        );
    return Material(
      key: const Key('soundsPickBar'),
      color: NColors.panel,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Снять выбор',
            onPressed: sel.clear,
          ),
          Expanded(child: Text('${picked.length}', maxLines: 1)),
          b('soundsPickPlay', Icons.play_arrow, 'Играть', () {
            _play(picked, 0);
            sel.clear();
          }),
          if (album != null || favorites)
            b(
              'soundsPickOut',
              Icons.playlist_remove,
              favorites ? 'Убрать из избранного' : 'Убрать из плейлиста',
              () => act('out'),
            )
          else
            b(
              'soundsPickNext',
              Icons.playlist_play,
              'Играть следующими',
              () => act('next'),
            ),
          if (!favorites)
            b(
              'soundsPickFavorite',
              fav ? Icons.favorite : Icons.favorite_border,
              fav ? 'Убрать из избранного' : 'В избранное',
              () => act('heart'),
            ),
          b(
            'soundsPickPlaylist',
            Icons.playlist_add,
            'В плейлист',
            () => act('playlist'),
          ),
          PopupMenuButton<String>(
            key: const Key('soundsPickMore'),
            onSelected: (k) {
              if (k == 'all') {
                pickAllBut(context.vault, sel, all);
              } else {
                act(k);
              }
            },
            itemBuilder: (c) => [
              if (picked.length < all.length)
                const PopupMenuItem(
                  key: Key('soundsPickAll'),
                  value: 'all',
                  child: Text('Выбрать все'),
                ),
              if (album != null || favorites)
                const PopupMenuItem(
                  value: 'next',
                  child: Text('Играть следующими'),
                ),
              const PopupMenuItem(
                key: Key('soundsPickQueue'),
                value: 'queue',
                child: Text('В конец очереди'),
              ),
              if (one) ...const [
                PopupMenuItem(
                  value: 'open',
                  child: Text('Заметки, где он есть'),
                ),
                PopupMenuItem(
                  key: Key('soundsPickEdit'),
                  value: 'edit',
                  child: Text('Изменить'),
                ),
              ],
              const PopupMenuItem(
                value: 'note',
                child: Text('Добавить в заметку'),
              ),
              const PopupMenuItem(value: 'download', child: Text('Скачать')),
              if (one)
                const PopupMenuItem(value: 'share', child: Text('Поделиться')),
              const PopupMenuItem(value: 'info', child: Text('Сведения')),
              PopupMenuItem(
                key: const Key('soundsPickTrash'),
                value: 'trash',
                child: Text(
                  'В корзину',
                  style: TextStyle(color: NColors.danger),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// «Играть» and «Вразброс» over a list.
class _PlayButtons extends StatelessWidget {
  final List<MediaItem> list;
  final String keys;
  final bool all;
  const _PlayButtons(this.list, this.keys, {this.all = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
    child: Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            key: Key(all ? '${keys}PlayAll' : '${keys}Play'),
            icon: const Icon(Icons.play_arrow),
            label: Text('Играть${all ? ' все' : ''} · ${list.length}'),
            onPressed: list.isEmpty ? null : () => _play(list, 0),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          key: Key('${keys}Shuffle'),
          icon: const Icon(Icons.shuffle),
          label: const Text('Вразброс'),
          onPressed: list.isEmpty ? null : () => _play(list, 0, shuffle: true),
        ),
      ],
    ),
  );
}

/// A playlist: own ([album]: its order, drag to change) or a ready one
/// ([ready]), which follows the notes by itself.
class PlaylistScreen extends StatefulWidget {
  final String title;
  final MediaAlbum? album;
  final List<MediaItem> Function(BuildContext)? ready;

  /// The hearts: sounds are added to them and taken out as in an own one.
  final bool favorites;

  /// Just made: the choice of sounds opens at once.
  final bool fill;
  const PlaylistScreen({
    super.key,
    required this.title,
    this.album,
    this.ready,
    this.favorites = false,
    this.fill = false,
  });

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  final _sel = MediaSelection();
  MediaAlbum? get _album => widget.album;
  bool get _own => _album != null || widget.favorites;
  final _query = TextEditingController();
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    if (widget.fill) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _add();
      });
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _sel.dispose();
    super.dispose();
  }

  void _search(bool on) => setState(() {
    _searching = on;
    _query.clear();
  });

  List<MediaItem> _items() => _album == null
      ? widget.ready!(context)
      : albumItems(context.vault, _album!);

  Future<void> _add() async {
    final v = context.vault;
    final got = await pickSounds(
      context,
      title: 'В «${_album?.name ?? widget.title}»',
      have: {for (final (_, a) in _items()) a.id},
    );
    if (got == null || got.isEmpty) return;
    if (_album case final al?) {
      await v.addToAlbum(al, [for (final (n, a) in got) MediaRef(n.id, a.id)]);
    } else {
      await _heart(v, got, true);
    }
    Toasts.instance.show('Добавлено: ${soundsCount(got.length)}');
  }

  Future<void> _move(List<MediaItem> list, int from, int to) async {
    final al = _album!;
    final l = [for (final (n, a) in list) MediaRef(n.id, a.id)];
    l.insert(to, l.removeAt(from));
    // What is not shown now (locked, in the trash) stays in the list, at its
    // end.
    final shown = {for (final r in l) r.att};
    al.items = [
      ...l,
      for (final r in al.items)
        if (!shown.contains(r.att)) r,
    ];
    await context.vault.saveMedia();
  }

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: Listenable.merge([context.vault, _sel]),
    builder: (context, _) {
      final al = _album;
      final whole = _items();
      final q = _searching ? _query.text.trim().toLowerCase() : '';
      final list = q.isEmpty
          ? whole
          : [
              for (final it in whole)
                if (mediaMatches(it, q)) it,
            ];
      final picking = _sel.active;
      return PopScope(
        canPop: !picking && !_searching,
        onPopInvokedWithResult: (did, _) {
          if (did) return;
          picking ? _sel.clear() : _search(false);
        },
        child: Scaffold(
          appBar: AppBar(
            title: _searching
                ? TextField(
                    key: const Key('playlistQuery'),
                    controller: _query,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Найти звук',
                      border: InputBorder.none,
                    ),
                    onChanged: (_) => setState(() {}),
                  )
                : Text(al?.name ?? widget.title),
            actions: [
              if (_searching || whole.length > 1)
                IconButton(
                  key: const Key('playlistSearch'),
                  tooltip: _searching ? 'Закрыть поиск' : 'Найти',
                  icon: Icon(_searching ? Icons.close : Icons.search),
                  onPressed: () => _search(!_searching),
                ),
              if (_own)
                IconButton(
                  key: const Key('playlistAdd'),
                  tooltip: 'Добавить звуки',
                  icon: const Icon(Icons.add),
                  onPressed: _add,
                ),
              if (al != null)
                PopupMenuButton<String>(
                  key: const Key('playlistMenu'),
                  onSelected: (k) => _menu(context, k),
                  itemBuilder: (c) => [
                    const PopupMenuItem(
                      value: 'name',
                      key: Key('playlistSort_name'),
                      child: Text('Расставить по названию'),
                    ),
                    PopupMenuItem(
                      value: 'note',
                      key: Key('playlistSort_note'),
                      child: Text('Расставить по заметкам'),
                    ),
                    PopupMenuItem(
                      value: 'added',
                      key: Key('playlistSort_added'),
                      child: Text('Сначала новые'),
                    ),
                    PopupMenuItem(
                      value: 'rename',
                      key: Key('playlistRename'),
                      child: Text('Переименовать'),
                    ),
                    PopupMenuItem(
                      value: 'lock',
                      key: const Key('playlistLock'),
                      child: Text(
                        al.isLocked ? 'Не скрывать' : 'Скрыть паролем',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      key: Key('playlistDelete'),
                      child: Text('Удалить плейлист'),
                    ),
                  ],
                ),
            ],
          ),
          body: Column(
            children: [
              if (picking)
                SoundsPickBar(
                  selection: _sel,
                  all: list,
                  album: al,
                  favorites: widget.favorites,
                )
              else if (list.isNotEmpty)
                _PlayButtons(list, 'playlist'),
              if (al != null && list.length > 1 && !picking && q.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text(
                    'Порядок — за полоски слева, заметки не меняются',
                    style: TextStyle(color: NColors.textDim, fontSize: 12),
                  ),
                ),
              Expanded(
                child: list.isEmpty
                    ? q.isNotEmpty
                          ? const Center(child: Text('Ничего не нашлось'))
                          : _empty()
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        buildDefaultDragHandles: false,
                        itemCount: list.length + (_own && q.isEmpty ? 1 : 0),
                        onReorderItem: (from, to) =>
                            _move(list, from, to.clamp(0, list.length - 1)),
                        itemBuilder: (c, i) {
                          if (i == list.length) {
                            return ListTile(
                              key: const Key('playlistAddMore'),
                              leading: Icon(Icons.add, color: NColors.yellow),
                              title: Text(
                                'Добавить звуки',
                                style: TextStyle(color: NColors.yellow),
                              ),
                              onTap: _add,
                            );
                          }
                          final it = list[i];
                          return SoundRow(
                            key: ValueKey(it.$2.id),
                            item: it,
                            selected: _sel.has(it.$2),
                            leading: al == null || picking || q.isNotEmpty
                                ? null
                                : ReorderableDragStartListener(
                                    index: i,
                                    child: const Icon(Icons.drag_handle),
                                  ),
                            onTap: picking
                                ? () => _sel.toggle(it.$2)
                                : () => _play(list, i),
                            onLongPress: () => _sel.toggle(it.$2),
                            trailing: picking
                                ? null
                                : SoundMenu(
                                    it,
                                    album: al,
                                    favorites: widget.favorites,
                                  ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _empty() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.favorites
                ? 'Здесь будут звуки с сердечком'
                : 'Здесь пока нет звуков',
            textAlign: TextAlign.center,
            style: TextStyle(color: NColors.textDim),
          ),
          if (_own) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('playlistAddFirst'),
              icon: const Icon(Icons.add),
              label: const Text('Добавить звуки'),
              onPressed: _add,
            ),
          ],
        ],
      ),
    ),
  );

  Future<void> _menu(BuildContext context, String k) async {
    final v = context.vault;
    final al = _album!;
    switch (k) {
      case 'name' || 'note' || 'added':
        final (l, _) = sortMedia(
          albumItems(v, al),
          GallerySort.values.byName(k),
        );
        await orderAlbum(v, al, l, 'Порядок изменён');
      case 'rename':
        final t = await promptText(context, 'Название', initial: al.name);
        if (t != null && t.trim().isNotEmpty) {
          al.name = t.trim();
          await v.saveMedia();
        }
      case 'lock':
        await lockAlbum(context, al);
      case 'delete':
        if (await confirm(
          context,
          'Удалить плейлист «${al.name}»?',
          message: 'Звуки останутся в своих заметках.',
          ok: 'УДАЛИТЬ',
          danger: true,
        )) {
          await v.deleteAlbum(al);
          if (context.mounted) Navigator.pop(context);
        }
    }
  }
}

/// A choice of sounds out of all the notes; null when closed without one.
Future<List<MediaItem>?> pickSounds(
  BuildContext context, {
  required String title,
  Set<String> have = const {},
}) => Navigator.push<List<MediaItem>>(
  context,
  MaterialPageRoute(
    builder: (_) => _SoundPickScreen(title: title, have: have),
  ),
);

/// Search and ticks; ▶ lets one listen before choosing.
class _SoundPickScreen extends StatefulWidget {
  final String title;

  /// Already where they are being added: shown, but not offered twice.
  final Set<String> have;
  const _SoundPickScreen({required this.title, required this.have});

  @override
  State<_SoundPickScreen> createState() => _SoundPickScreenState();
}

class _SoundPickScreenState extends State<_SoundPickScreen> {
  final _search = TextEditingController();
  final _sel = MediaSelection();

  @override
  void dispose() {
    _search.dispose();
    _sel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: Listenable.merge([context.vault, _sel, _search]),
    builder: (context, _) {
      final q = _search.text.trim().toLowerCase();
      final every = allSounds(context);
      // By notes, as they stand there: an album stays together.
      final found = [
        for (final it in every)
          if (soundFits(it, q)) it,
      ];
      final free = [
        for (final it in found)
          if (!widget.have.contains(it.$2.id)) it,
      ];
      final allOn = free.isNotEmpty && free.every((it) => _sel.has(it.$2));
      // Picked under another search counts as well.
      final picked = _sel.inOrder(every);
      return Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            if (free.isNotEmpty)
              IconButton(
                key: const Key('soundPickAll'),
                tooltip: allOn ? 'Снять все' : 'Выбрать все',
                icon: Icon(allOn ? Icons.deselect : Icons.select_all),
                onPressed: () =>
                    _sel.set([for (final it in free) it.$2], !allOn),
              ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                key: const Key('soundPickSearch'),
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Название звука или заметки',
                  suffixIcon: q.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить',
                          icon: const Icon(Icons.close),
                          onPressed: _search.clear,
                        ),
                ),
              ),
            ),
            Expanded(
              child: found.isEmpty
                  ? Center(
                      child: Text(
                        every.isEmpty
                            ? 'В заметках пока нет звуков'
                            : 'Ничего не нашлось',
                        style: TextStyle(color: NColors.textDim),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: found.length,
                      itemBuilder: (c, i) => _row(found[i]),
                    ),
            ),
            if (picked.isNotEmpty)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const Key('soundPickDone'),
                      onPressed: () => Navigator.pop(context, picked),
                      child: Text('Добавить · ${picked.length}'),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _row(MediaItem it) {
    final (n, a) = it;
    final np = NowPlaying.instance;
    final have = widget.have.contains(a.id);
    return PartBuilder(
      listenable: np,
      pick: () => np.current?.id == a.id && np.playing,
      builder: (context) {
        final now = np.current?.id == a.id && np.playing;
        return ListTile(
          key: Key('soundPick_${a.id}'),
          contentPadding: const EdgeInsets.only(left: 4, right: 12),
          leading: IconButton(
            tooltip: now ? 'Пауза' : 'Послушать',
            icon: Icon(
              now ? Icons.pause_circle_outline : Icons.play_circle_outline,
              color: now ? NColors.yellow : NColors.textDim,
            ),
            onPressed: () =>
                np.current?.id == a.id ? np.toggle() : _play([it], 0),
          ),
          title: Text(
            soundTitle(a.name),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            have ? '${n.displayTitle} · уже здесь' : n.displayTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Checkbox(
            value: have || _sel.has(a),
            onChanged: have ? null : (_) => _sel.toggle(a),
          ),
          onTap: have ? null : () => _sel.toggle(a),
        );
      },
    );
  }
}
