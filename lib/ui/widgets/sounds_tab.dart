import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../editor/sound_editor_screen.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import 'attachments_view.dart'
    show downloadAttachments, formatSize, shareAttachment;
import 'audio_player.dart';
import 'gallery_home.dart';
import 'media_gallery.dart';
import 'media_grid.dart';
import 'media_notes.dart';
import 'now_playing.dart';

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
  Widget build(BuildContext context) => ListenableBuilder(
    // The rows follow the player by themselves.
    listenable: Listenable.merge([context.vault, _sel]),
    builder: (context, _) {
      final v = context.vault;
      final q = widget.query.trim().toLowerCase();
      final (all, groupOf) = _sorted([
        for (final it in allSounds(context))
          if (q.isEmpty ||
              it.$2.name.toLowerCase().contains(q) ||
              it.$1.displayTitle.toLowerCase().contains(q))
            it,
      ]);
      String? head(int i) => groupOf?.call(all[i]);
      final lists = [
        for (final al in v.media.albums)
          if (al.isPlaylist && v.albumOpen(al)) al,
      ];
      final video = all.where((it) => fromVideo(it.$2)).toList();
      return PopScope(
        canPop: !_sel.active,
        onPopInvokedWithResult: (did, _) {
          if (!did) _sel.clear();
        },
        child: Column(
          children: [
            if (_sel.active) _selBar(context, all),
            Expanded(
              child: ListView(
                key: const Key('soundsList'),
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  if (all.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              key: const Key('soundsPlayAll'),
                              icon: const Icon(Icons.play_arrow),
                              label: Text('Играть все · ${all.length}'),
                              onPressed: () => _play(all, 0),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            key: const Key('soundsShuffle'),
                            icon: const Icon(Icons.shuffle),
                            label: const Text('Вразброс'),
                            onPressed: () => _play(all, 0, shuffle: true),
                          ),
                        ],
                      ),
                    ),
                  _heading('Плейлисты'),
                  SizedBox(
                    height: 96,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      children: [
                        _PlaylistCard(
                          key: const Key('playlistNew'),
                          title: 'Новый',
                          sub: 'плейлист',
                          icon: Icons.add,
                          onTap: () => _newPlaylist(context),
                        ),
                        for (final al in lists)
                          _PlaylistCard(
                            key: Key('playlistCard_${al.name}'),
                            title: al.name,
                            sub: soundsCount(albumItems(v, al).length),
                            icon: Icons.queue_music,
                            onTap: () => _open(context, al.name, album: al),
                          ),
                        if (video.isNotEmpty)
                          _PlaylistCard(
                            key: const Key('playlistVideo'),
                            title: 'Звук из видео',
                            sub: soundsCount(video.length),
                            icon: Icons.movie_outlined,
                            onTap: () =>
                                _open(context, 'Звук из видео', items: video),
                          ),
                      ],
                    ),
                  ),
                  _heading('Все звуки · ${all.length}'),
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
                  for (var i = 0; i < all.length; i++) ...[
                    if (head(i) case final h? when i == 0 || h != head(i - 1))
                      _heading(h),
                    SoundRow(
                      item: all[i],
                      selected: _sel.has(all[i].$2),
                      onTap: _sel.active
                          ? () => _sel.toggle(all[i].$2)
                          : () => _play(all, i),
                      onLongPress: () => _sel.toggle(all[i].$2),
                    ),
                  ],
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
    final (l, groupOf) = sortMedia(items, widget.sort);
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

  Widget _selBar(BuildContext context, List<MediaItem> all) {
    final picked = _sel.of(all);
    final np = NowPlaying.instance;
    Widget b(String key, IconData icon, String tip, VoidCallback f) =>
        IconButton(
          key: Key(key),
          tooltip: tip,
          icon: Icon(icon),
          onPressed: () {
            f();
            _sel.clear();
          },
        );
    return Material(
      key: const Key('soundsPickBar'),
      color: NColors.panel,
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Снять выбор',
            onPressed: _sel.clear,
          ),
          Text('${picked.length}'),
          const Spacer(),
          b('soundsPickPlay', Icons.play_arrow, 'Играть', () {
            _play(picked, 0);
          }),
          b(
            'soundsPickNext',
            Icons.playlist_play,
            'Играть следующими',
            () => np.playNext(tracksOf(picked)),
          ),
          b(
            'soundsPickQueue',
            Icons.queue,
            'В конец очереди',
            () => np.addToQueue(tracksOf(picked)),
          ),
          IconButton(
            key: const Key('soundsPickPlaylist'),
            tooltip: 'В плейлист',
            icon: const Icon(Icons.playlist_add),
            onPressed: () async {
              if (await pickAlbumFor(context, picked)) _sel.clear();
            },
          ),
          if (picked.length == 1)
            IconButton(
              key: const Key('soundsPickEdit'),
              tooltip: 'Изменить',
              icon: const Icon(Icons.content_cut),
              onPressed: () {
                _sel.clear();
                unawaited(
                  editSound(context, picked.single.$1, picked.single.$2),
                );
              },
            ),
          PopupMenuButton<String>(
            key: const Key('soundsPickMore'),
            onSelected: (k) async {
              final files = [for (final it in picked) it.$2];
              switch (k) {
                case 'all':
                  _sel.set([for (final it in all) it.$2], true);
                  return;
                case 'open':
                  await openNode(context, picked.single.$1);
                case 'note':
                  if (!await addMediaToNotes(context, files)) return;
                case 'download':
                  await downloadAttachments(context, files);
                case 'share':
                  await shareAttachment(context, files.single);
                case 'trash':
                  if (!await trashFromGallery(context, picked)) return;
              }
              if (mounted) _sel.clear();
            },
            itemBuilder: (c) => [
              if (picked.length < all.length)
                const PopupMenuItem(
                  key: Key('soundsPickAll'),
                  value: 'all',
                  child: Text('Выбрать все'),
                ),
              if (picked.length == 1)
                const PopupMenuItem(
                  value: 'open',
                  child: Text('Открыть заметку'),
                ),
              const PopupMenuItem(
                value: 'note',
                child: Text('Добавить в заметку'),
              ),
              const PopupMenuItem(value: 'download', child: Text('Скачать')),
              if (picked.length == 1)
                const PopupMenuItem(value: 'share', child: Text('Поделиться')),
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
      showSnack(context, 'Удерживайте звуки ниже и жмите «В плейлист»');
      await _open(context, al.name, album: al);
    }
  }

  Future<void> _open(
    BuildContext context,
    String title, {
    MediaAlbum? album,
    List<MediaItem>? items,
  }) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PlaylistScreen(title: title, album: album, items: items),
    ),
  );
}

class _PlaylistCard extends StatelessWidget {
  final String title, sub;
  final IconData icon;
  final VoidCallback onTap;
  const _PlaylistCard({
    super.key,
    required this.title,
    required this.sub,
    required this.icon,
    required this.onTap,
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
                Icon(icon, color: NColors.yellow),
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: NowPlaying.instance,
    builder: (context, _) => _row(context),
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
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

/// A playlist: own ([album]: its order, drag to change, × to take out) or
/// a ready one ([items]).
class PlaylistScreen extends StatelessWidget {
  final String title;
  final MediaAlbum? album;
  final List<MediaItem>? items;
  const PlaylistScreen({
    super.key,
    required this.title,
    this.album,
    this.items,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.vault,
    builder: (context, _) {
      final v = context.vault;
      final al = album;
      final list = al != null
          ? albumItems(v, al)
          : aliveMedia(v, items!, audio: true);
      return Scaffold(
        appBar: AppBar(
          title: Text(al?.name ?? title),
          actions: [
            if (al != null)
              PopupMenuButton<String>(
                key: const Key('playlistMenu'),
                onSelected: (k) => _menu(context, k),
                itemBuilder: (c) => const [
                  PopupMenuItem(
                    value: 'rename',
                    key: Key('playlistRename'),
                    child: Text('Переименовать'),
                  ),
                  PopupMenuItem(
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
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('playlistPlay'),
                      icon: const Icon(Icons.play_arrow),
                      label: Text('Играть · ${list.length}'),
                      onPressed: list.isEmpty ? null : () => _play(list, 0),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    key: const Key('playlistShuffle'),
                    icon: const Icon(Icons.shuffle),
                    label: const Text('Вразброс'),
                    onPressed: list.isEmpty
                        ? null
                        : () => _play(list, 0, shuffle: true),
                  ),
                ],
              ),
            ),
            if (al != null && list.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(
                  'Тяните за ≡ — порядок только здесь, заметки не меняются',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          'Пусто. В «Звуках» удерживайте звук и жмите '
                          '«В плейлист»',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: list.length,
                      onReorderItem: (from, to) async {
                        if (al == null) return;
                        final l = [
                          for (final (n, a) in list) MediaRef(n.id, a.id),
                        ];
                        l.insert(to, l.removeAt(from));
                        // What is not shown now (locked, in the trash)
                        // stays in the list, at its end.
                        final shown = {for (final r in l) r.att};
                        al.items = [
                          ...l,
                          for (final r in al.items)
                            if (!shown.contains(r.att)) r,
                        ];
                        await v.saveMedia();
                      },
                      itemBuilder: (c, i) => SoundRow(
                        key: ValueKey(list[i].$2.id),
                        item: list[i],
                        leading: al == null
                            ? null
                            : ReorderableDragStartListener(
                                index: i,
                                child: const Icon(Icons.drag_handle),
                              ),
                        onTap: () => _play(list, i),
                        trailing: _itemMenu(context, list[i], i),
                      ),
                    ),
            ),
          ],
        ),
      );
    },
  );

  Widget _itemMenu(BuildContext context, MediaItem it, int i) =>
      PopupMenuButton<String>(
        key: Key('playlistItemMenu_$i'),
        onSelected: (k) async {
          final np = NowPlaying.instance;
          switch (k) {
            case 'next':
              np.playNext(tracksOf([it]));
            case 'queue':
              np.addToQueue(tracksOf([it]));
            case 'out':
              final al = album!;
              al.items.removeWhere((r) => r.att == it.$2.id);
              await context.vault.saveMedia();
          }
        },
        itemBuilder: (c) => [
          const PopupMenuItem(value: 'next', child: Text('Играть следующим')),
          const PopupMenuItem(value: 'queue', child: Text('В конец очереди')),
          if (album != null)
            const PopupMenuItem(
              value: 'out',
              key: Key('playlistItemOut'),
              child: Text('Убрать из плейлиста'),
            ),
        ],
      );

  Future<void> _menu(BuildContext context, String k) async {
    final v = context.vault;
    final al = album!;
    switch (k) {
      case 'rename':
        final t = await promptText(context, 'Название', initial: al.name);
        if (t != null && t.trim().isNotEmpty) {
          al.name = t.trim();
          await v.saveMedia();
        }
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
