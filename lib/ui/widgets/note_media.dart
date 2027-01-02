import 'move_grid.dart';
import '../part_lock.dart';
import '../shared_delete.dart';
import '../compare/compare_screen.dart';
import '../parts/split_screen.dart' show splitAttachment;
import '../video_shrink.dart' show openShrink;

import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/pdf_pages.dart' show isPdf;
import '../pdf/sign_screen.dart';
import '../pdf/pdf_pages_screen.dart';
import '../pdf/pdf_comic.dart';
import '../pdf/pdf_reader.dart';
import '../pdf/scan.dart';
import '../speech.dart';
import '../../data/lyrics.dart';
import '../../data/day_log.dart';
import '../../data/covers.dart';
import '../../data/models.dart';
import '../../data/title_parts.dart';
import '../../data/story.dart' show isStory;
import '../../editor/sound_editor_screen.dart' show revertFile;
import '../app_scope.dart';
import '../frames/framed_grid.dart';
import '../frames/frames.dart';
import '../frames/sort_frames_screen.dart';
import '../manga/file_to_comic.dart' show fileToComic, mayBeComic;
import '../web/web_where.dart' show isComicNote;
import 'photo_tape.dart';
import '../manga/make_comic.dart' show canBeComic, makeComic;
import '../navigation.dart' show editFileTags;
import '../dialogs/dialogs.dart';
import '../media_add.dart';
import '../theme.dart';
import '../story/story_add.dart' show bookFilesToStory, isBookFile;
import 'attachments_view.dart';
import 'gallery_home.dart' show GallerySort, sortMedia;
import 'media_gallery.dart';
import 'media_grid.dart';
import 'media_notes.dart';
import 'photo_gallery.dart' show hasGallery, makeMainPhoto;
import 'video_view.dart' show VideoStill;
import 'quiet_builder.dart';
import '../loved.dart';
import '../poster_clean.dart' show notePickedPoster;
import '../../data/age_states.dart';
import '../ages/age_chip.dart';
import '../ages/age_gate.dart';
import 'media_facts.dart';

bool isPicture(Attachment a) =>
    a.kind == AttachmentKind.image || a.kind == AttachmentKind.video;

/// The tab an attachment is under: links go with files.
AttachmentKind _tabOf(Attachment a) => switch (a.kind) {
  AttachmentKind.link || AttachmentKind.noteLink => AttachmentKind.file,
  _ => a.kind,
};

/// Opens [it] by its kind: a photo or a video among [items], a sound with the
/// others of its note, a file by what can show it.
void openAnyMedia(BuildContext context, List<MediaItem> items, MediaItem it) {
  final (node, a) = it;
  if (isPicture(a)) {
    openMediaItem(context, items, it);
  } else if (a.kind == AttachmentKind.audio) {
    addRecent(context.vault, node, file: a.id);
    playSounds(context, a, [
      for (final x in items)
        if (x.$1.id == node.id && x.$2.kind == AttachmentKind.audio) x.$2,
    ], node);
  } else if (isPdf(a)) {
    openPdf(context, node, a);
  } else {
    openOther(context, a, node: node);
  }
}

IconData iconOf(Attachment a) => switch (a.kind) {
  AttachmentKind.image => Icons.image,
  AttachmentKind.video => Icons.movie,
  AttachmentKind.audio => Icons.audiotrack,
  AttachmentKind.link =>
    (a.url ?? '').startsWith('geo:') ? Icons.place : Icons.link,
  AttachmentKind.noteLink => Icons.description,
  _ => Icons.insert_drive_file,
};

/// What a hold or a choice of a menu does with one attachment of [node].
Future<void> attachmentAction(
  BuildContext context,
  Node node,
  Attachment a,
  String what,
) async {
  final vault = context.vault;
  switch (what) {
    case 'favorite':
      await vault.toggleFavorite(a.id);
    case 'album':
      await pickAlbumFor(context, [(node, a)]);
    case 'cover' when hasGallery(node):
      makeMainPhoto(node, a.id);
      if (node.data['template'] == 'title') notePickedPoster(node, a.id);
      await vault.save(node);
    case 'cover':
      node.data.remove(coverKey);
      if (node.data['photoId'] == a.id) {
        node.data.remove('photoId');
      } else {
        node.data['photoId'] = a.id;
      }
      await vault.save(node);
    case 'story':
      await bookFilesToStory(context, node, [a]);
    case 'stories':
      await bookFilesToStory(context, node, bookFilesOf(node));
    case 'comic' when isPdf(a):
      await readPdfAsComic(context, node, a);
    case 'comic':
      await fileToComic(context, node, a);
    case 'download':
      await downloadAttachments(context, [a]);
    case 'outside':
      await openOutside(context, a);
    case 'shrink':
      await openShrink(context, [(node, a)]);
    case 'compare':
      await compareWith(context, CompareSide.of(node, a));
    case 'edit':
      await editMedia(context, node, a);
    case 'pages':
      await editPdfPages(context, node, a);
    case 'sign':
      await signPaper(context, node, a);
    case 'mark':
      await markPaper(context, node, a);
    case 'words':
      await attachmentToText(context, node, a);
    case 'revert':
      await revertFile(vault, a);
    case 'split':
      await splitAttachment(context, a);
    case 'share':
      await shareAttachment(context, a);
    case 'tags':
      await editFileTags(context, [a]);
    case 'caption':
      await editCaption(context, a);
    case 'rename':
      final t = await promptText(context, 'Название', initial: a.name);
      if (t != null && t.trim().isNotEmpty) {
        // A sound's text file keeps going with it.
        final text = a.kind == AttachmentKind.audio
            ? lyricsFileOf(node, a)
            : null;
        a.name = t.trim();
        if (text != null) {
          text.name =
              '${a.name.replaceFirst(RegExp(r'\.[^.]+$'), '')}'
              '${text.name.substring(text.name.lastIndexOf('.'))}';
        }
        await vault.save(node);
      }
    case 'delete':
      await deleteAttachments(context, node, [a]);
  }
}

/// Photos, videos and sounds go to the trash (with «Отменить»); links and
/// files have nothing to keep and are asked about.
Future<bool> deleteAttachments(
  BuildContext context,
  Node node,
  List<Attachment> list,
) async {
  final vault = context.vault;
  bool kept(Attachment a) => isPicture(a) || a.kind == AttachmentKind.audio;
  final gone = [
    for (final a in list)
      if (!kept(a)) a,
  ];
  final out = await askDelete(
    context,
    [for (final a in list) (node, a)],
    title: gone.isEmpty
        ? (list.length == 1 ? 'Удалить?' : 'Удалить: ${list.length}?')
        : gone.length == 1
        ? 'Удалить вложение?'
        : 'Удалить файлы и ссылки: ${gone.length}?',
    always: gone.isNotEmpty,
    message: gone.isEmpty
        ? null
        : gone.length == 1
        ? gone.single.name
        : 'В корзине их не будет, вернуть не выйдет.',
  );
  if (out == null) return false;
  for (final (n, a) in out) {
    if (!kept(a)) await vault.removeAttachment(n, a.id);
  }
  await trashMedia(vault, [
    for (final it in out)
      if (kept(it.$2)) it,
  ]);
  return true;
}

/// Takes [list] out of [node] into a note the user picks.
Future<bool> moveToNote(
  BuildContext context,
  Node node,
  List<Attachment> list,
) async {
  final vault = context.vault;
  final to = await showDialog<Node>(
    context: context,
    builder: (_) => NotePickerDialog(
      vault: vault,
      exclude: node.id,
      filter: (n) => !n.isFolder,
      hint: 'В какую заметку перенести',
    ),
  );
  if (to == null) return false;
  final ids = {for (final a in list) a.id};
  final had = {for (final a in to.attachments) a.id};
  final before = [...node.attachments];
  final gallery = node.gallery;
  final cover = node.data['photoId'];
  await vault.moveAttachments(node, to, ids);
  Toasts.instance.show(
    'Перенесено в «${to.displayTitle}»: ${ids.length}',
    action: ToastAction('ОТМЕНИТЬ', () async {
      // What stood there before stays there.
      for (final a in list) {
        if (had.contains(a.id)) await vault.shareAttachmentTo(node, a);
      }
      await vault.moveAttachments(to, node, ids.difference(had));
      // Each on its old place.
      final now = {for (final a in node.attachments) a.id: a};
      node.attachments = [
        for (final a in before) ?now.remove(a.id),
        ...now.values,
      ];
      node.gallery = [
        for (final id in gallery)
          if (node.attachments.any((a) => a.id == id)) id,
      ];
      if (cover == null) {
        node.data.remove('photoId');
      } else {
        node.data['photoId'] = cover;
      }
      await vault.save(node);
    }),
  );
  return true;
}

/// Photos of [n] that may be pages: without its cover and the posters of its
/// parts.
List<Attachment> pagesInNote(Node n) {
  final not = {
    ?n.gallery.firstOrNull,
    '${n.data['photoId'] ?? ''}',
    for (final p in n.titleParts) p.poster,
    ...picturesInParts(n),
  };
  return [
    for (final a in n.attachments)
      if (a.kind == AttachmentKind.image && a.hasBlob && !not.contains(a.id)) a,
  ];
}

/// All of them as one chapter: the order and the number are asked.
Future<bool> photosOfNoteToChapter(BuildContext context, Node n) => makeComic(
  context,
  [for (final a in agesIn(context.vault, pagesInNote(n))) (n, a)],
);

/// Everything attached to a note: «Всё / Фото / Видео / Звук / Файлы», as a
/// grid or a list, with picking, order and adding.
class NoteMediaScreen extends StatefulWidget {
  final Node node;

  /// What of the note is shown here, looked at anew after each change.
  final List<Attachment> Function(Node) items;

  /// Added photos go into the note's gallery.
  final bool gallery;

  /// Held in the note: picked already.
  final Attachment? pick;
  const NoteMediaScreen({
    super.key,
    required this.node,
    required this.items,
    this.gallery = false,
    this.pick,
  });

  @override
  State<NoteMediaScreen> createState() => _NoteMediaScreenState();
}

class _NoteMediaScreenState extends State<NoteMediaScreen> {
  /// null = all.
  AttachmentKind? _kind;
  AgeState? _age;

  /// Kept while the app runs.
  static bool _list = false;
  bool _order = false;
  final _sel = MediaSelection();

  Node get node => widget.node;

  @override
  void initState() {
    super.initState();
    if (widget.pick case final a?) _sel.set([a], true);
  }

  @override
  void dispose() {
    _sel.dispose();
    super.dispose();
  }

  /// All of one kind in an order at once, with a way back.
  Future<void> _arrange(List<Attachment> shown, GallerySort by) async {
    final vault = context.vault;
    final was = [for (final a in shown) a.id];
    final (l, _) = sortMedia([for (final a in shown) (node, a)], by);
    await vault.orderAttachments(node, [for (final (_, a) in l) a.id]);
    Toasts.instance.show(
      'Порядок изменён',
      action: ToastAction('ВЕРНУТЬ', () {
        // Those deleted or added meanwhile are left as they are.
        final now = {for (final a in node.attachments) a.id};
        unawaited(
          vault.orderAttachments(node, [
            for (final id in was)
              if (now.contains(id)) id,
          ]),
        );
      }),
    );
  }

  void _open(List<MediaItem> items, MediaItem it) =>
      openAnyMedia(context, items, it);

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: Listenable.merge([context.vault, _sel]),
    builder: (context, _) => _page(context),
  );

  Widget _page(BuildContext context) {
    final v = context.vault;
    final every = widget.items(node);
    final all = agesIn(v, every);
    // Put in order only with all of it in sight.
    final whole = all.length == every.length && _age == null;
    final counts = <AttachmentKind, int>{};
    for (final a in all) {
      counts.update(_tabOf(a), (n) => n + 1, ifAbsent: () => 1);
    }
    final kind = counts.containsKey(_kind) ? _kind : null;
    final shown = [
      for (final a in all)
        if ((kind == null || _tabOf(a) == kind) &&
            (_age == null || ageStateOf(v, node, a) == _age))
          a,
    ];
    final items = [for (final a in shown) (node, a)];
    final photos = [
      for (final it in items)
        if (it.$2.kind == AttachmentKind.image) it,
    ];
    final episodes = shown.any((a) => episodeOf(a) != null);
    final framed = hasFrames(context.vault.media, items);
    final tiles = framed && context.app.settings.views['albumFrames'] == true
        ? frameTiles(context.vault.media, items)
        : null;
    // Only names and sizes tell sounds and files apart.
    final list = _list || !shown.any(isPicture);
    Widget chip(String key, String label, AttachmentKind? k) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: Key('mediaKind_$key'),
        label: Text(label),
        selected: kind == k,
        onSelected: (_) => setState(() => _kind = k),
      ),
    );
    final chips = counts.length < 2 && !all.any(isPicture)
        ? null
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
            child: Row(
              children: [
                if (counts.length > 1) chip('all', 'Всё ${all.length}', null),
                for (final (k, t) in const [
                  (AttachmentKind.image, 'Фото'),
                  (AttachmentKind.video, 'Видео'),
                  (AttachmentKind.audio, 'Звук'),
                  (AttachmentKind.file, 'Файлы'),
                ])
                  if (counts[k] case final n? when counts.length > 1)
                    chip(k.name, '$t $n', k),
                if (all.any(isPicture))
                  AgeChip(
                    value: _age,
                    onChanged: (x) => setState(() {
                      _sel.clear();
                      _age = x;
                    }),
                  ),
              ],
            ),
          );
    return PopScope(
      canPop: !_sel.active && !_order,
      onPopInvokedWithResult: (done, _) {
        if (done) return;
        _sel.clear();
        setState(() => _order = false);
      },
      child: Scaffold(
        appBar: _sel.active
            ? _pickBar(context, items)
            : AppBar(
                title: Text(_order ? 'Порядок' : node.displayTitle),
                actions: _order
                    ? [
                        PopupMenuButton<GallerySort>(
                          key: const Key('mediaArrange'),
                          tooltip: 'Расставить сразу',
                          icon: const Icon(Icons.sort),
                          onSelected: (s) => _arrange(shown, s),
                          itemBuilder: (_) => [
                            for (final (s, t) in [
                              (GallerySort.name, 'По названию'),
                              if (episodes) (GallerySort.episode, 'По сериям'),
                              (GallerySort.added, 'Сначала новые'),
                              (GallerySort.size, 'Сначала большие'),
                            ])
                              PopupMenuItem(
                                key: Key('mediaArrange_${s.name}'),
                                value: s,
                                child: Text(t),
                              ),
                          ],
                        ),
                        TextButton(
                          key: const Key('mediaOrderDone'),
                          onPressed: () => setState(() => _order = false),
                          child: const Text('ГОТОВО'),
                        ),
                      ]
                    : [
                        if (items.isNotEmpty)
                          IconButton(
                            key: const Key('mediaPick'),
                            tooltip: 'Выбрать',
                            icon: const Icon(Icons.checklist),
                            onPressed: _sel.begin,
                          ),
                        if (whole && counts.values.any((n) => n > 1))
                          IconButton(
                            key: const Key('mediaOrder'),
                            tooltip: 'Порядок',
                            icon: const Icon(Icons.swap_vert),
                            onPressed: () => setState(() {
                              // One kind at a time: in the note they stand
                              // apart anyway.
                              if (kind == null || counts[kind]! < 2) {
                                _kind = _tabOf(
                                  all.firstWhere((a) => counts[_tabOf(a)]! > 1),
                                );
                              }
                              _order = true;
                            }),
                          ),
                        IconButton(
                          key: const Key('mediaAdd'),
                          tooltip: 'Добавить',
                          icon: const Icon(Icons.add),
                          onPressed: () => showAddSheet(
                            context,
                            node,
                            gallery: widget.gallery,
                          ),
                        ),
                        if (shown.any(isPicture))
                          PopupMenuButton<String>(
                            key: const Key('mediaMore'),
                            onSelected: (x) async {
                              final app = context.app;
                              if (x == 'view') {
                                _list = !_list;
                              } else if (x == 'all') {
                                pickAllBut(v, _sel, items);
                              } else if (x == 'tape') {
                                await Navigator.push<void>(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => PhotoTape(
                                      title: node.displayTitle,
                                      items: photos,
                                    ),
                                  ),
                                );
                              } else if (x == 'chapter') {
                                await photosOfNoteToChapter(context, node);
                              } else if (x == 'frames') {
                                app.keepView('albumFrames', tiles == null);
                              } else if (await sortFrames(context, items)) {
                                app.keepView('albumFrames', true);
                              }
                              if (mounted) setState(() {});
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                key: const Key('mediaAll'),
                                value: 'all',
                                child: Text('Выбрать все: ${items.length}'),
                              ),
                              if (photos.length > 1)
                                const PopupMenuItem(
                                  key: Key('mediaTape'),
                                  value: 'tape',
                                  child: Text('Смотреть лентой'),
                                ),
                              if (pagesInNote(node).length > 1)
                                PopupMenuItem(
                                  key: const Key('mediaChapter'),
                                  value: 'chapter',
                                  child: Text(
                                    isComicNote(node)
                                        ? 'Сделать из фото главу'
                                        : 'Сделать из фото комикс',
                                  ),
                                ),
                              PopupMenuItem(
                                key: const Key('mediaView'),
                                value: 'view',
                                child: Text(_list ? 'Сеткой' : 'Списком'),
                              ),
                              if (framed)
                                CheckedPopupMenuItem(
                                  key: const Key('albumFrames'),
                                  value: 'frames',
                                  checked: tiles != null,
                                  child: const Text(
                                    'Вариации — одной картинкой',
                                  ),
                                ),
                              if (photos.length > 1)
                                const PopupMenuItem(
                                  key: Key('albumSortFrames'),
                                  value: 'sort',
                                  child: Text('Разложить по вариациям'),
                                ),
                            ],
                          ),
                      ],
              ),
        bottomNavigationBar: _sel.active ? _pickRow(context, items) : null,
        body: _order
            ? _ordering(context, shown)
            : framedGrid(
                context,
                tiles,
                items: items,
                selection: _sel,
                list: list,
                onOpen: (it) => _open(items, it),
                groupOf: episodes
                    ? (it) => switch (episodeOf(it.$2)) {
                        final ep? => 'Серия $ep',
                        _ => 'Другое',
                      }
                    : null,
                header: [
                  ?chips,
                  PendingMedia(
                    node: node,
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                  ),
                ],
                empty: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    _age == null ? 'Вложений нет' : 'Ничего не нашлось',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: NColors.textDim),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _ordering(BuildContext context, List<Attachment> shown) =>
      shown.every(isPicture)
      ? OrderGrid<String>(
          key: const Key('mediaOrderGrid'),
          items: [for (final a in shown) a.id],
          onOrder: (ids) =>
              unawaited(context.vault.orderAttachments(node, ids)),
          ratio: 1,
          face: (id, _) => EncryptedImage(attachmentId: id, cacheWidth: 300),
        )
      : ReorderableListView.builder(
          key: const Key('mediaOrderList'),
          buildDefaultDragHandles: false,
          itemCount: shown.length,
          header: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text(
              'Тяните за полоски справа',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
          onReorderItem: (from, to) {
            final ids = [for (final a in shown) a.id];
            ids.insert(to, ids.removeAt(from));
            context.vault.orderAttachments(node, ids);
          },
          itemBuilder: (c, i) => Padding(
            key: ValueKey(shown[i].id),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: Row(
              children: [
                Expanded(child: AttachmentRow(attachment: shown[i])),
                ReorderableDragStartListener(
                  key: Key('mediaDrag_$i'),
                  index: i,
                  child: const Padding(
                    padding: EdgeInsets.all(14),
                    child: Icon(Icons.drag_handle),
                  ),
                ),
              ],
            ),
          ),
        );

  Future<void> _act(String v, List<MediaItem> items) async {
    final picked = [for (final it in _sel.of(items)) it.$2];
    final one = picked.length == 1 ? picked.single : null;
    final blobs = picked.where((a) => a.hasBlob).toList();
    switch (v) {
      case 'info':
        // They stay picked: looked at and gone on with.
        return showMediaFacts(context, [for (final a in picked) (node, a)]);
      case 'download':
        await downloadAttachments(context, blobs);
      case 'compare' when blobs.length == 2:
        await compareMedia(context, (node, blobs[0]), (node, blobs[1]));
      case 'frames':
        if (!await framesMenu(context, [for (final a in picked) (node, a)])) {
          return;
        }
      case 'comic':
        final pages = [
          for (final it in _sel.inOrder(items))
            if (canBeComic([it])) it,
        ];
        if (!await makeComic(context, pages)) return;
        _left(picked.length - pages.length);
      case 'chapters' when picked.every(isPdf):
        await readPdfAsComic(
          context,
          node,
          picked.first,
          picked: [for (final it in _sel.inOrder(items)) it.$2],
        );
      case 'chapters':
        await fileToComic(
          context,
          node,
          picked.first,
          picked: [for (final it in _sel.inOrder(items)) it.$2],
        );
      case 'books':
        await bookFilesToStory(context, node, picked);
      case 'move':
        if (!await moveToNote(context, node, picked)) return;
      case 'also':
        if (!await addMediaToNotes(context, picked)) return;
      case 'pdf':
        if (!await photosOfNoteToPdf(context, node, picked)) return;
      case 'tags':
        if (!await editFileTags(context, picked)) return;
      case 'album':
        final own = picked.any(isPicture)
            ? picked.where(isPicture).toList()
            : picked;
        if (!await pickAlbumFor(context, [for (final a in own) (node, a)])) {
          return;
        }
        _left(picked.length - own.length);
      default:
        await attachmentAction(context, node, one!, v);
    }
    _sel.clear();
  }

  /// Files picked together with photos stay where they are: said so.
  void _left(int n) {
    if (n > 0) Toasts.instance.show('Взяты только фото, файлов пропущено: $n');
  }

  /// What is done most, in words and under the thumb.
  Widget _pickRow(BuildContext context, List<MediaItem> items) {
    final picked = [for (final it in _sel.of(items)) it.$2];
    final blobs = picked.where((a) => a.hasBlob).toList();
    Widget button(String v, IconData icon, String words, bool on) => Expanded(
      child: InkWell(
        key: Key('noteRow_$v'),
        onTap: on ? () => unawaited(_act(v, items)) : null,
        child: Opacity(
          opacity: on ? 1 : 0.35,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22),
                const SizedBox(height: 3),
                Text(
                  words,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final any = picked.isNotEmpty;
    final files =
        any && picked.every((a) => isPdf(a) && a.hasBlob || mayBeComic(a));
    return Material(
      color: NColors.panel,
      child: SafeArea(
        top: false,
        child: Row(
          key: const Key('notePickRow'),
          children: [
            button(
              files ? 'chapters' : 'comic',
              Icons.auto_stories_outlined,
              isComicNote(node) ? 'В главу' : 'В комикс',
              files || picked.any((a) => canBeComic([(node, a)])),
            ),
            button('move', Icons.drive_file_move_outline, 'Перенести', any),
            button(
              'album',
              Icons.photo_album_outlined,
              'В альбом',
              picked.any(isPicture),
            ),
            button('download', Icons.download, 'На телефон', blobs.isNotEmpty),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _pickBar(BuildContext context, List<MediaItem> items) {
    final picked = [for (final it in _sel.of(items)) it.$2];
    final one = picked.length == 1 ? picked.single : null;
    final blobs = picked.where((a) => a.hasBlob).toList();
    final album =
        picked.isNotEmpty &&
        (picked.any(isPicture) ||
            picked.every((a) => a.kind == AttachmentKind.audio));
    PopupMenuItem<String> item(String v, String t) =>
        PopupMenuItem(key: Key('notePick_$v'), value: v, child: Text(t));
    return AppBar(
      key: const Key('notePickBar'),
      leading: IconButton(
        tooltip: 'Отменить выбор',
        icon: const Icon(Icons.close),
        onPressed: _sel.clear,
      ),
      title: Text(picked.isEmpty ? 'Выберите' : 'Выбрано ${picked.length}'),
      actions: [
        IconButton(
          key: const Key('notePickAll'),
          tooltip: 'Выбрать все',
          icon: const Icon(Icons.select_all),
          onPressed: () => pickAllBut(context.vault, _sel, items),
        ),
        if (blobs.isNotEmpty)
          IconButton(
            key: const Key('notePick_share'),
            tooltip: 'Поделиться',
            icon: const Icon(Icons.share),
            onPressed: () async {
              await shareAttachments(context, blobs);
              _sel.clear();
            },
          ),
        if (picked.isNotEmpty)
          IconButton(
            key: const Key('notePick_delete'),
            tooltip: 'Удалить',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (await deleteAttachments(context, node, picked)) _sel.clear();
            },
          ),
        if (picked.isNotEmpty)
          PopupMenuButton<String>(
            key: const Key('notePickMore'),
            onSelected: (v) => unawaited(_act(v, items)),
            itemBuilder: (_) => [
              if (blobs.length == picked.length) item('info', 'Сведения'),
              if (one != null) ...[
                if (isPicture(one))
                  item(
                    'caption',
                    one.caption.isEmpty
                        ? 'Добавить описание'
                        : 'Изменить описание',
                  ),
                item('rename', 'Переименовать'),
                if (one.kind == AttachmentKind.image &&
                    !(hasGallery(node) && node.gallery.firstOrNull == one.id))
                  item(
                    'cover',
                    node.data['photoId'] == one.id
                        ? 'Убрать с обложки'
                        : 'Сделать обложкой',
                  ),
                if (isPicture(one) || one.kind == AttachmentKind.audio)
                  item('edit', 'Изменить'),
                if (one.kind == AttachmentKind.audio ||
                    one.kind == AttachmentKind.video)
                  const PopupMenuItem(
                    value: 'words',
                    child: Locked({Needs.hear}, child: Text('Голос в текст')),
                  ),
                if (isPdf(one)) item('pages', 'Страницы'),
                if (one.orig != null) item('revert', 'Вернуть оригинал'),
              ],
              if (picked.isNotEmpty &&
                  picked.every(isBookFile) &&
                  !isStory(node))
                item(
                  'books',
                  one == null ? 'Сделать рассказами' : 'Сделать рассказом',
                ),
              if (picked.isNotEmpty &&
                  (picked.every((a) => isPdf(a) && a.hasBlob) ||
                      picked.every(mayBeComic)))
                item(
                  'chapters',
                  one == null
                      ? 'Сделать комиксом: каждый — глава'
                      : 'Сделать комиксом',
                ),
              if (blobs.length == 2 && picked.length == 2)
                item('compare', 'Сравнить')
              else if (one != null && one.hasBlob)
                item('compare', 'Сравнить с другим файлом'),
              if (blobs.isNotEmpty) item('download', 'Скачать на телефон'),
              if (picked.every((a) => a.kind == AttachmentKind.image))
                item('pdf', 'Собрать в PDF'),
              if (picked.any((a) => canBeComic([(node, a)])))
                item('comic', 'Собрать в комикс'),
              if (canFrames([for (final a in blobs) (node, a)]) &&
                  blobs.length == picked.length)
                item('frames', 'Вариации и группы'),
              if (blobs.length == picked.length) item('tags', 'Теги'),
              item('move', 'Перенести в заметку'),
              if (blobs.length == picked.length)
                item('also', 'Добавить и в другую заметку'),
              if (album)
                item(
                  'album',
                  picked.any(isPicture) ? 'В альбом' : 'В плейлист',
                ),
            ],
          ),
      ],
    );
  }
}

/// One attachment as a line: a small picture, the name, the words under it.
class AttachmentRow extends StatelessWidget {
  final Attachment attachment;
  const AttachmentRow({super.key, required this.attachment});

  @override
  Widget build(BuildContext context) {
    final a = attachment;
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 76,
            height: 56,
            color: NColors.panel,
            child: switch (a.kind) {
              AttachmentKind.image => EncryptedImage(
                attachmentId: a.id,
                cacheWidth: 220,
              ),
              AttachmentKind.video => VideoStill(attachment: a),
              _ => Icon(iconOf(a), color: context.accent),
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                a.caption.isEmpty ? a.name : a.caption,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                [
                  if (a.kind == AttachmentKind.video) 'Видео',
                  if (a.hasBlob) formatSize(a.size),
                  if (a.url case final u? when u != a.name) u,
                  DateFormat('d MMM y', 'ru').format(a.createdAt),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: NColors.textDim, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
