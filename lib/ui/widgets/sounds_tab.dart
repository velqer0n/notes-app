import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../editor/sound_editor_screen.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'attachments_view.dart' show formatSize;
import 'audio_player.dart';
import 'gallery_home.dart';
import 'media_gallery.dart';
import 'media_grid.dart';
import 'now_playing.dart';

/// Every sound of the notes, outside locked and hidden places.
List<MediaItem> allSounds(BuildContext context) => eachOnce([
  for (final it in allMedia(context.vault, audio: true))
    if (it.$2.kind == AttachmentKind.audio) it,
]);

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
  const SoundsTab({super.key, this.query = ''});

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
    listenable: Listenable.merge([context.vault, _sel, NowPlaying.instance]),
    builder: (context, _) {
      final v = context.vault;
      final q = widget.query.trim().toLowerCase();
      final all = [
        for (final it in allSounds(context))
          if (q.isEmpty ||
              it.$2.name.toLowerCase().contains(q) ||
              it.$1.displayTitle.toLowerCase().contains(q))
            it,
      ];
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
                            sub: '${albumItems(v, al).length} звук.',
                            icon: Icons.queue_music,
                            onTap: () => _open(context, al.name, album: al),
                          ),
                        if (video.isNotEmpty)
                          _PlaylistCard(
                            key: const Key('playlistVideo'),
                            title: 'Звук из видео',
                            sub: '${video.length} звук.',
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
                  for (var i = 0; i < all.length; i++)
                    SoundRow(
                      item: all[i],
                      selected: _sel.has(all[i].$2),
                      onTap: _sel.active
                          ? () => _sel.toggle(all[i].$2)
                          : () => _play(all, i),
                      onLongPress: () => _sel.toggle(all[i].$2),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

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
          b(
            'soundsPickTrash',
            Icons.delete_outline,
            'В корзину',
            () => trashMedia(context.vault, picked),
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
  Widget build(BuildContext context) {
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
    listenable: Listenable.merge([context.vault, NowPlaying.instance]),
    builder: (context, _) {
      final v = context.vault;
      final al = album;
      final list = al != null ? albumItems(v, al) : items!;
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
                        final r = al.items.removeAt(from);
                        al.items.insert(to.clamp(0, al.items.length), r);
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
              al.items.remove(MediaRef(it.$1.id, it.$2.id));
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
