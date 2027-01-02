import 'dart:math' as math;
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../part_lock.dart';
import '../../core/avif.dart';
import '../../data/file_date.dart';
import '../../data/page_zip.dart' show SealedSource, isPageName;
import '../../data/file_place.dart';
import '../../data/pdf_pages.dart' show PdfPlace, isPdf;
import '../pdf/pdf_reader.dart';
import '../pdf/sign_screen.dart';
import '../../data/episodes.dart';
import '../../data/lyrics.dart';
import '../../core/image_size.dart';
import '../../data/manga.dart' show chapterFiles;
import '../../data/page_fix.dart' show pictureFormat;
import '../manga/page_info.dart' show megapixels;
import '../../data/models.dart';
import '../../data/day_log.dart';
import '../../data/story.dart' show isStory, manyWord, removedParts;
import '../story/story_add.dart' show bookFilesToStory, isBookFile;
import '../../data/templates.dart';
import '../../data/title_parts.dart';
import '../../data/small_pictures.dart';
import '../../data/vault.dart';
import '../../editor/photo_editor_screen.dart';
import '../../editor/sound_editor_screen.dart';
import '../../editor/video_editor_screen.dart';
import '../../services/platform_services.dart'
    show PlatformServices, SaveError, SavedFile;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../files/apk_sheet.dart';
import '../files/archive_screen.dart';
import '../files/guest_screen.dart';
import '../files/table_screen.dart';
import '../../data/boxes.dart' show looksLikeBox;
import '../../data/odd_pictures.dart' show PictureError, isOddPicture;
import '../../data/table_file.dart' show looksLikeTable;
import '../navigation.dart';
import '../theme.dart';
import '../../data/ink_sheet.dart';
import '../ink/ink_screen.dart';
import '../manga/comic_words_ui.dart' show keepMadePicture, photoWords;
import '../who/photo_search.dart' show searchLike;
import '../who/who_pick.dart' show markWhoFor;
import '../ocr.dart';
import '../speech.dart';
import '../poster_offers.dart' show posterOffers;
import '../manga/file_to_comic.dart';
import 'photo_gallery.dart' show allPhotoIds, hasGallery;
import 'item_icon.dart';
import '../media_add.dart';
import 'media_grid.dart' show CaptionMark;
import 'note_media.dart';
import 'media_gallery.dart';
import 'media_notes.dart';
import 'video_view.dart';
import 'audio_player.dart';
import 'now_playing.dart';
import 'quiet_builder.dart';
import 'marked_field.dart';
import '../ages/age_gate.dart';
import '../ages/age_mark.dart';
import 'picture_file.dart';
import 'media_facts.dart';

/// One line of «Сведения».
Widget infoRow(IconData icon, String label, String value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: NColors.textDim),
      const SizedBox(width: 10),
      SizedBox(
        width: 96,
        child: Text(label, style: TextStyle(color: NColors.textDim)),
      ),
      Expanded(child: Text(value)),
    ],
  ),
);

/// «Сведения» of a photo, a video or a sound. [measure]: what only the file
/// itself can tell. True: its note is wanted.
Future<bool> showFileFacts(
  BuildContext context,
  Node n,
  Attachment a,
  Future<List<(IconData, String, String)>> Function() measure,
) async {
  final facts = measure();
  final vault = context.vault;
  final albums = [
    for (final al in vault.media.albums)
      if (vault.media.filesOf(al).contains(a.id)) al.name,
  ];
  final marked = [
    for (final id in vault.media.who[a.id] ?? const <String>{})
      ?vault.whoName(id),
  ];
  final open = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.name, style: const TextStyle(fontSize: 16)),
              if (a.caption.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(a.caption),
              ],
              if (a.tags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  a.tags.map((t) => '#$t').join('  '),
                  style: TextStyle(color: c.accent),
                ),
              ],
              const SizedBox(height: 8),
              infoRow(
                Icons.description,
                'Заметки',
                openNotesWith(vault, a).length < 2
                    ? n.displayTitle
                    : openNotesWith(
                        vault,
                        a,
                      ).map((n) => n.displayTitle).join(', '),
              ),
              infoRow(
                Icons.event,
                'Добавлено',
                DateFormat('d MMM y, HH:mm', 'ru').format(a.createdAt),
              ),
              if (a.madeAt case final at?)
                infoRow(
                  Icons.history,
                  'Дата файла',
                  DateFormat('d MMM y, HH:mm', 'ru').format(at),
                ),
              infoRow(Icons.sd_storage, 'Весит', formatSize(a.size)),
              FutureBuilder(
                future: facts,
                builder: (_, s) => Column(
                  children: [
                    for (final (i, l, t)
                        in s.data ?? const <(IconData, String, String)>[])
                      infoRow(i, l, t),
                  ],
                ),
              ),
              if (marked.isNotEmpty)
                infoRow(
                  Icons.face,
                  a.kind == AttachmentKind.video ? 'На видео' : 'На фото',
                  marked.join(', '),
                ),
              if (albums.isNotEmpty)
                infoRow(Icons.photo_album, 'В альбомах', albums.join(', ')),
              const SizedBox(height: 8),
              if (vault.get(n.id) != null)
                FilledButton.icon(
                  key: const Key('viewerOpenNote'),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Открыть заметку'),
                  onPressed: () => Navigator.pop(c, true),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  return open == true;
}

/// Said in place of a file that is not on the phone.
const notHere =
    'Этого файла нет на телефоне: ещё не загружена часть, в которой он лежит, '
    'или копия была без него';

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes Б';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} КБ';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} МБ';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2).replaceAll('.', ',')} ГБ';
}

/// Returns true for camera, false for gallery, null if cancelled.
/// Where photos come from, and whether they are compressed on the way in.
class ImagePick {
  final bool camera;
  final bool compress;
  const ImagePick(this.camera, this.compress);
}

/// Asks for the source of new photos. The «Сжать» switch is remembered.
Future<ImagePick?> chooseImageSource(BuildContext context) {
  var compress = context.vault.settings.compressImages;
  return showModalBottomSheet<ImagePick>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: StatefulBuilder(
        builder: (c, set) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: const Text('Из галереи (можно несколько)'),
                onTap: () => Navigator.pop(c, ImagePick(false, compress)),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera),
                title: const Text('Сделать фото'),
                onTap: () => Navigator.pop(c, ImagePick(true, compress)),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const Key('pickCompress'),
                secondary: const Icon(Icons.compress),
                title: Text(compress ? 'Сжать (WebP)' : 'Оригинал'),
                subtitle: Text(
                  compress
                      ? 'Меньше места, качество почти то же'
                      : 'Без изменений, как в галерее',
                ),
                value: compress,
                onChanged: (v) {
                  final app = context.app;
                  app.updateSettings(
                    app.vault.settings.copyWith(compressImages: v),
                  );
                  set(() => compress = v);
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The photos [pick] asks for: one from the camera or several from the
/// gallery.
Future<List<File>> pickImagesFor(
  PlatformServices services,
  ImagePick pick,
) async => pick.camera
    ? [?await services.pickImage(camera: true, compress: pick.compress)]
    : await services.pickImages(compress: pick.compress);

/// Decrypts an image attachment once and keeps showing it across rebuilds.
class EncryptedImage extends StatefulWidget {
  final String attachmentId;
  final BoxFit fit;

  /// Decode width for thumbnails; null = full size (viewer).
  final int? cacheWidth;
  final Alignment alignment;

  /// Shown this tall, as wide as its own proportions (nothing cropped).
  final double? height;
  const EncryptedImage({
    super.key,
    this.alignment = Alignment.center,
    this.height,
    required this.attachmentId,
    this.fit = BoxFit.cover,
    this.cacheWidth = 400,
  });

  @override
  State<EncryptedImage> createState() => _EncryptedImageState();
}

class _EncryptedImageState extends State<EncryptedImage> {
  Future<Uint8List>? _f;

  /// What [_f] gave is a small copy, of this size.
  (int, int)? _small;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = context.vault;
    if (v == _vault) return;
    _vault?.fileChanged.removeListener(_changed);
    _vault = v..fileChanged.addListener(_changed);
    _f ??= _read();
  }

  Vault? _vault;

  /// Lists and grids take the small copy: a photo of three megabytes is not
  /// unpacked for a tile of two centimetres.
  Future<Uint8List> _read({bool whole = false}) {
    final v = _vault!, id = widget.attachmentId;
    _small = null;
    final wide = widget.height == null ? widget.cacheWidth : 0;
    if (whole || wide == null || wide > SmallPictures.side * 4 / 3) {
      return v.readAttachment(id).then(drawable);
    }
    return SmallPictures.of(v).read(id, wanted: () => mounted).then((r) {
      if (mounted && id == widget.attachmentId) _small = r.small;
      return r.bytes;
    });
  }

  /// The small copy is too small for the place it is shown in ([w] by [h]
  /// points of the screen): the whole one takes its place when it is read.
  void _grow(double w, double h) {
    final s = _small;
    if (s == null) return;
    final by = widget.fit == BoxFit.contain
        ? math.min(w / s.$1, h / s.$2)
        : math.max(w.isFinite ? w / s.$1 : 0.0, h.isFinite ? h / s.$2 : 0.0);
    if (!by.isFinite || by <= 1.2) return;
    _small = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _show(_read(whole: true));
    });
  }

  void _show(Future<Uint8List> f) => setState(() {
    _f = f;
  });

  /// The photo was edited: it is read again.
  void _changed() {
    if (_vault?.changedFile != widget.attachmentId || !mounted) return;
    _show(_read());
  }

  @override
  void dispose() {
    _vault?.fileChanged.removeListener(_changed);
    super.dispose();
  }

  @override
  void didUpdateWidget(EncryptedImage old) {
    super.didUpdateWidget(old);
    if (old.attachmentId != widget.attachmentId) _f = _read();
  }

  @override
  Widget build(BuildContext context) {
    if (ageOut(context, widget.attachmentId)) {
      final h = widget.height;
      return h == null
          ? const AgeCover()
          : SizedBox(width: h * 0.75, height: h, child: const AgeCover());
    }
    return FutureBuilder<Uint8List>(
      future: _f,
      builder: (c, s) {
        final h = widget.height;
        if (s.hasError) {
          // Seen whole, it says why; a little one has no room for words.
          final why = s.error;
          // Not here at all: a folder is loaded part after part.
          final gone = !_vault!.store
              .attachmentFile(widget.attachmentId)
              .existsSync();
          final words = why is PictureError
              ? why.message
              : gone
              ? notHere
              : null;
          final icon = Center(
            child: words != null && widget.cacheWidth == null && h == null
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(words, textAlign: TextAlign.center),
                  )
                : Icon(gone ? Icons.hourglass_empty : Icons.broken_image),
          );
          return h == null ? icon : SizedBox(width: h * 0.75, child: icon);
        }
        if (!s.hasData) {
          const wait = Center(child: CircularProgressIndicator(strokeWidth: 2));
          return h == null ? wait : SizedBox(width: h * 0.75, child: wait);
        }
        if (h != null) {
          _grow(double.infinity, h * MediaQuery.devicePixelRatioOf(c));
          return pictureOf(
            s.data!,
            height: h,
            fit: BoxFit.fitHeight,
            gaplessPlayback: true,
            cacheHeight: (h * 3).round(),
          );
        }
        if (widget.cacheWidth == null) {
          return pictureOf(
            s.data!,
            fit: widget.fit,
            alignment: widget.alignment,
            gaplessPlayback: true,
          );
        }
        // Decoded as big as it is shown (a wide picture cropped into a
        // square needs more width), never below [cacheWidth].
        return LayoutBuilder(
          builder: (c, box) {
            final dpr = MediaQuery.maybeDevicePixelRatioOf(c) ?? 2;
            _grow(box.maxWidth * dpr, box.maxHeight * dpr);
            double fin(double v) => v.isFinite ? v : 0;
            final need = math.max(
              fin(box.maxWidth),
              fin(box.maxHeight) * 16 / 9,
            );
            final w = math
                .max(widget.cacheWidth!.toDouble(), need * dpr)
                .clamp(0, 2048)
                .round();
            return pictureOf(
              s.data!,
              fit: widget.fit,
              alignment: widget.alignment,
              gaplessPlayback: true,
              cacheWidth: w,
            );
          },
        );
      },
    );
  }
}

/// Pictures that belong to a part of the note (a section, the map, an
/// episode), not to the note's own photos.
Set<String> picturesInParts(Node node) => {
  for (final s in node.sections) ...s.images,
  for (final (s, _) in removedParts(node)) ...s.images,
  ?node.data['mapImage'] as String?,
  ...episodePhotoIds(node),
};

/// Posters of a title that would only puzzle among its pictures: new ones
/// waiting for a yes or no (they are compared on their own screen), ones the
/// app brought that nothing shows any more, and the only season's own: the
/// title's is at the top, the season's in its card.
Set<String> _postersApart(Node t) {
  final parts = t.titleParts;
  final used = {...t.gallery, for (final p in parts) p.poster};
  final brought = t.data['shikiImg'];
  return {
    for (final o in posterOffers(t))
      if (!used.contains(o.got)) o.got,
    if (brought is Map)
      for (final id in brought.keys)
        if (!used.contains(id)) '$id',
    if (parts.length == 1 && t.gallery.isNotEmpty) parts.single.poster,
  };
}

class AttachmentsView extends StatelessWidget {
  /// Up to this many photos and videos are shown whole; more go into a
  /// strip and the gallery.
  static const _gridMax = 4;

  /// Up to this many other files have their cards in the note: they are all
  /// built at once, and a thousand of them held the screen for seconds. The
  /// rest are a tap away.
  static const filesMax = 20;
  final Node node;
  final bool readOnly;

  /// Pictures are shown elsewhere (the «Фото» tab): only other files here.
  final bool noImages;

  /// Other buttons for adding are at hand: with nothing here, none more.
  final bool barShown;
  const AttachmentsView({
    super.key,
    required this.node,
    required this.readOnly,
    this.noImages = false,
    this.barShown = false,
  });

  /// What is shown here of [node], in order: photos, videos, the rest.
  static List<Attachment> shown(Node node, {bool noImages = false}) {
    // Gallery photos are shown at the top of the note already.
    final inGallery = hasGallery(node) ? node.gallery.toSet() : <String>{};
    // Every season's and film's poster is here, each once and in the
    // parts' order — the one that is also the title's poster too: else
    // that season looked as if it had lost its own.
    final posters = [
      ...{
        for (final p in node.titleParts)
          if (p.poster.isNotEmpty) p.poster,
      },
    ];
    // What stands among the text is not repeated under it.
    final inSections = {
      ...picturesInParts(node),
      for (final s in node.sections) ...s.mediaIds,
    };
    final apart = _postersApart(node);
    // A sound's text goes with the sound, not as a file of its own.
    final texts = {...lyricsFiles(node), ...chapterFiles(node)};
    final all = [
      for (final a in node.attachments)
        if ((!inGallery.contains(a.id) || posters.contains(a.id)) &&
            !inSections.contains(a.id) &&
            !apart.contains(a.id) &&
            !texts.contains(a.id) &&
            !(noImages && a.kind == AttachmentKind.image))
          a,
    ];
    final images = [
      for (final a in all)
        if (a.kind == AttachmentKind.image) a,
    ];
    return [
      // The posters first, the rest in the order they stand.
      for (final id in posters) ...images.where((a) => a.id == id),
      ...images.where((a) => !posters.contains(a.id)),
      ...all.where((a) => a.kind == AttachmentKind.video),
      ...all.where((a) => !isPicture(a)),
    ];
  }

  void _openAll(BuildContext context, [Attachment? pick]) => openGalleryScreen(
    context,
    node,
    items: (n) => agesIn(context.vault, shown(n, noImages: noImages)),
    gallery: noImages,
    pick: pick,
  );

  @override
  Widget build(BuildContext context) {
    final all = agesIn(context.vault, shown(node, noImages: noImages));
    final images = all.where((a) => a.kind == AttachmentKind.image).toList();
    final videos = all.where((a) => a.kind == AttachmentKind.video).toList();
    final others = all.where((a) => !isPicture(a)).toList();
    // One left over is shown rather than counted.
    final cards = others.length > filesMax + 1
        ? others.sublist(0, filesMax)
        : others;
    final sounds = [
      for (final a in others)
        if (a.kind == AttachmentKind.audio) a,
    ];
    final strip = images.length + videos.length > _gridMax;
    Widget tile(Attachment a, List<Attachment> same, int i) => GestureDetector(
      key: Key(
        a.kind == AttachmentKind.video ? 'videoThumb_$i' : 'imageThumb_$i',
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => a.kind == AttachmentKind.video
              ? VideoViewer(node: node, videos: same, initial: i)
              : ImageViewer(node: node, images: same, initial: i),
        ),
      ),
      onLongPress: () => _openAll(context, a),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Stack(
          fit: StackFit.expand,
          children: [
            a.kind == AttachmentKind.video
                ? VideoThumb(attachment: a)
                : EncryptedImage(attachmentId: a.id),
            if (a.caption.isNotEmpty)
              const Positioned(right: 4, bottom: 4, child: CaptionMark()),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (all.isNotEmpty || !barShown)
            Row(
              children: [
                if (all.isNotEmpty)
                  Expanded(
                    child: InkWell(
                      key: const Key('attachmentsAll'),
                      onTap: () => _openAll(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          strip
                              ? [
                                  if (images.isNotEmpty)
                                    '${images.length} фото',
                                  if (videos.isNotEmpty)
                                    '${videos.length} видео',
                                  if (others.isNotEmpty)
                                    '${others.length} '
                                        '${manyWord(others.length, 'файл', 'файла', 'файлов')}',
                                ].join(' · ')
                              : 'Вложения · ${all.length}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (strip)
                  TextButton(
                    key: const Key('mediaAll'),
                    onPressed: () => _openAll(context),
                    child: Text('Все ${all.length}'),
                  ),
                // Straight into the phone's gallery where no bar below has
                // a button for it.
                if (!barShown)
                  IconButton(
                    key: const Key('attachPhone'),
                    tooltip: 'Из галереи телефона',
                    visualDensity: VisualDensity.compact,
                    color: all.isEmpty ? NColors.textDim : context.accent,
                    icon: const Icon(Icons.photo_library_outlined, size: 20),
                    onPressed: () => unawaited(
                      addFromPhone(context, node, gallery: noImages),
                    ),
                  ),
                TextButton.icon(
                  key: const Key('attachAdd'),
                  style: all.isEmpty
                      ? TextButton.styleFrom(foregroundColor: NColors.textDim)
                      : null,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(all.isEmpty ? 'Фото, видео, файл' : 'Добавить'),
                  onPressed: () =>
                      showAddSheet(context, node, gallery: noImages),
                ),
              ],
            ),
          // With photos of their own above, they come in there.
          if (!noImages || allPhotoIds(node).isEmpty)
            PendingMedia(node: node, padding: const EdgeInsets.only(bottom: 6)),
          // Many pictures and clips (frames of a battle) make one strip
          // with a gallery behind it, not a long grid.
          if (strip)
            MediaStrip(
              node: node,
              items: [...videos, ...images],
              onAll: ([a]) => _openAll(context, a),
            ),
          if (!strip && images.isNotEmpty)
            GridView.count(
              padding: EdgeInsets.zero,
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              children: [
                for (final (i, a) in images.indexed) tile(a, images, i),
              ],
            ),
          if (!strip && videos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: GridView.count(
                padding: EdgeInsets.zero,
                key: const Key('videoGrid'),
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: 16 / 9,
                children: [
                  for (final (i, a) in videos.indexed) tile(a, videos, i),
                ],
              ),
            ),
          if (sounds.length > 1)
            PlayAllButton(sounds: sounds, from: node.title, noteId: node.id),
          for (final a in cards)
            switch (a.kind) {
              AttachmentKind.audio => AudioTile(
                key: ValueKey(a.id),
                attachment: a,
                from: node.title,
                noteId: node.id,
                siblings: sounds,
                onMenu: readOnly ? null : () => _attachmentMenu(context, a),
                onPick: readOnly ? null : () => _openAll(context, a),
              ),
              _ => OtherTile(
                node: node,
                attachment: a,
                onMenu: readOnly ? null : () => _attachmentMenu(context, a),
                onPick: readOnly ? null : () => _openAll(context, a),
              ),
            },
          if (cards.length < others.length)
            TextButton(
              key: const Key('filesAll'),
              onPressed: () => _openAll(context),
              child: Text(
                'Ещё ${others.length - cards.length} '
                '${manyWord(others.length - cards.length, 'файл', 'файла', 'файлов')}',
              ),
            ),
        ],
      ),
    );
  }

  /// What can be done with [a], wherever in the note it stands.
  static Future<void> menuOf(BuildContext context, Node node, Attachment a) =>
      AttachmentsView(node: node, readOnly: false)._attachmentMenu(context, a);

  Future<void> _attachmentMenu(BuildContext context, Attachment a) async {
    final fav = context.vault.media.favorites.contains(a.id);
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
                title: Text(
                  a.name,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (const {
                AttachmentKind.image,
                AttachmentKind.video,
                AttachmentKind.audio,
              }.contains(a.kind))
                ListTile(
                  key: const Key('attFavorite'),
                  leading: Icon(
                    fav ? Icons.favorite : Icons.favorite_border,
                    color: fav ? NColors.danger : null,
                  ),
                  title: Text(fav ? 'Убрать из избранного' : 'В избранное'),
                  onTap: () => Navigator.pop(c, 'favorite'),
                ),
              if (a.kind == AttachmentKind.audio || isPicture(a))
                ListTile(
                  key: const Key('attAlbum'),
                  leading: Icon(
                    a.kind == AttachmentKind.audio
                        ? Icons.playlist_add
                        : Icons.photo_album_outlined,
                  ),
                  title: Text(
                    a.kind == AttachmentKind.audio ? 'В плейлист' : 'В альбом',
                  ),
                  onTap: () => Navigator.pop(c, 'album'),
                ),
              if (a.kind == AttachmentKind.image &&
                  !(hasGallery(node) && node.gallery.firstOrNull == a.id))
                ListTile(
                  key: const Key('attCover'),
                  leading: const Icon(Icons.wallpaper),
                  title: Text(
                    node.data['photoId'] == a.id
                        ? 'Убрать с обложки'
                        : 'Сделать обложкой',
                  ),
                  onTap: () => Navigator.pop(c, 'cover'),
                ),
              if (isBookFile(a) && !isStory(node))
                ListTile(
                  key: const Key('attStory'),
                  leading: const Icon(Icons.auto_stories),
                  title: const Text('Сделать рассказом'),
                  subtitle: const Text('для чтения здесь; файл останется'),
                  onTap: () => Navigator.pop(c, 'story'),
                ),
              if ((mayBeComic(a) || isPdf(a) && a.hasBlob) &&
                  !context.vault.isGuest(node))
                ListTile(
                  key: const Key('attComic'),
                  leading: const Icon(Icons.auto_stories),
                  title: const Text('Сделать комиксом'),
                  subtitle: const Text('если внутри страницы-картинки'),
                  onTap: () => Navigator.pop(c, 'comic'),
                ),
              if (isBookFile(a) && !isStory(node)) ?_allBooksTile(c, node),
              if (agesIn(
                    context.vault,
                    shown(node, noImages: noImages),
                  ).length >
                  1)
                ListTile(
                  key: const Key('attPick'),
                  leading: const Icon(Icons.checklist),
                  title: const Text('Выбрать несколько'),
                  onTap: () => Navigator.pop(c, 'pick'),
                ),
              if (a.hasBlob)
                ListTile(
                  key: const Key('attDownload'),
                  leading: const Icon(Icons.download),
                  title: const Text('Скачать на телефон'),
                  onTap: () => Navigator.pop(c, 'download'),
                ),
              if (a.hasBlob)
                ListTile(
                  key: const Key('attCompare'),
                  leading: const Icon(Icons.compare),
                  title: const Text('Сравнить с другим файлом'),
                  onTap: () => Navigator.pop(c, 'compare'),
                ),
              if (a.hasBlob)
                ListTile(
                  leading: const Icon(Icons.share),
                  title: const Text('Поделиться'),
                  onTap: () => Navigator.pop(c, 'share'),
                ),
              if (a.hasBlob &&
                  a.kind != AttachmentKind.image &&
                  a.size > 10 << 20)
                ListTile(
                  key: const Key('attSplit'),
                  leading: const Icon(Icons.call_split),
                  title: const Text('Разделить на части'),
                  onTap: () => Navigator.pop(c, 'split'),
                ),
              if (a.kind == AttachmentKind.file && !looksLikeApk(a.name))
                ListTile(
                  key: const Key('attOutside'),
                  leading: const Icon(Icons.open_in_new),
                  title: const Text('Открыть в другом приложении'),
                  onTap: () => Navigator.pop(c, 'outside'),
                ),
              if (a.kind == AttachmentKind.video)
                ListTile(
                  key: const Key('attShrink'),
                  leading: const Icon(Icons.compress),
                  title: const Text('Сжать'),
                  onTap: () => Navigator.pop(c, 'shrink'),
                ),
              if (a.kind == AttachmentKind.audio ||
                  a.kind == AttachmentKind.video)
                ListTile(
                  key: const Key('attEdit'),
                  leading: const Icon(Icons.content_cut),
                  title: Text(
                    a.kind == AttachmentKind.audio
                        ? 'Изменить: обрезка, склейка, звук'
                        : 'Изменить: обрезка, склейка, текст, музыка',
                  ),
                  onTap: () => Navigator.pop(c, 'edit'),
                ),
              if (a.kind == AttachmentKind.audio ||
                  a.kind == AttachmentKind.video)
                ListTile(
                  key: const Key('attWords'),
                  leading: const Icon(Icons.hearing),
                  title: const Locked({
                    Needs.hear,
                  }, child: Text('Голос в текст')),
                  onTap: () => Navigator.pop(c, 'words'),
                ),
              if (isPaper(a) && a.hasBlob) ...[
                ListTile(
                  key: const Key('attSign'),
                  leading: const Icon(Icons.draw_outlined),
                  title: const Text('Поставить подпись'),
                  onTap: () => Navigator.pop(c, 'sign'),
                ),
                ListTile(
                  key: const Key('attMark'),
                  leading: const Icon(Icons.branding_watermark_outlined),
                  title: const Text('Водяной знак на копию'),
                  onTap: () => Navigator.pop(c, 'mark'),
                ),
              ],
              if (isPdf(a))
                ListTile(
                  key: const Key('attPages'),
                  leading: const Icon(Icons.auto_stories),
                  title: const Text('Страницы: порядок, удалить, добавить'),
                  onTap: () => Navigator.pop(c, 'pages'),
                ),
              if (a.kind != AttachmentKind.image && a.orig != null)
                ListTile(
                  key: const Key('attRevert'),
                  leading: const Icon(Icons.restore),
                  title: const Text('Вернуть оригинал'),
                  onTap: () => Navigator.pop(c, 'revert'),
                ),
              if (a.hasBlob)
                ListTile(
                  key: const Key('attInfo'),
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Сведения'),
                  onTap: () => Navigator.pop(c, 'info'),
                ),
              ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('Переименовать'),
                onTap: () => Navigator.pop(c, 'rename'),
              ),
              ListTile(
                leading: const Icon(Icons.delete, color: NColors.danger),
                title: const Text(
                  'Удалить',
                  style: TextStyle(color: NColors.danger),
                ),
                onTap: () => Navigator.pop(c, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'pick') return _openAll(context, a);
    if (r == 'info') return showMediaFacts(context, [(node, a)]);
    await attachmentAction(context, node, a, r);
  }
}

/// «1600 × 2400 · 3,8 Мп · JPEG».
Future<String?> _measureOf(Vault v, Attachment a) async {
  if (a.kind != AttachmentKind.image) return null;
  try {
    final b = await v.readAttachment(a.id);
    final s = imageSize(b);
    return [
      if (s != null) ...['${s.$1} × ${s.$2}', megapixels(s.$1, s.$2)],
      if (pictureFormat(b) case final f when f.isNotEmpty) f,
    ].join(' · ');
  } catch (_) {
    return null;
  }
}

/// What a photo is, its size on the screen included.
Future<void> photoFacts(BuildContext context, Node n, Attachment a) async {
  final v = context.vault;
  final open = await showFileFacts(context, n, a, () async {
    final size = await _measureOf(v, a);
    return [if (size != null) (Icons.photo_size_select_large, 'Размер', size)];
  });
  if (open && context.mounted) await openNode(context, n);
}

/// Translates what is written on a photo; the picture made stands in the
/// same note.
Future<void> translatePhoto(BuildContext context, Node n, Attachment a) {
  final v = context.vault, s = context.services;
  return photoWords(
    context,
    () => v.readAttachment(a.id),
    onPicture: (png) async {
      final dot = a.name.lastIndexOf('.');
      final name = dot > 0 ? a.name.substring(0, dot) : a.name;
      await keepMadePicture(v, s, n, png, '$name, перевод.png');
      Toasts.instance.show('Картинка с переводом — в этой же заметке');
    },
  );
}

Future<File> decryptToTemp(BuildContext context, Attachment a) async {
  final vault = context.vault;
  final dir = await context.services.tempDir();
  final safe = a.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final f = File('${dir.path}/${a.id.substring(0, 8)}_$safe');
  if (await f.exists() && await f.length() == a.size) return f;
  return vault.exportAttachment(a.id, f);
}

/// An AVIF of more than eight bits a colour, or one spoiled by its site, as a
/// .jpg: the phone's own gallery would show it green or squeezed. Everything else as it is.
Future<(File, String)> forPhone(PlatformServices s, File f, String name) async {
  try {
    if (!isPageName(name) || await f.length() > 80 << 20) return (f, name);
    final b = await f.readAsBytes();
    final about = avifInfo(b);
    if (about == null ||
        about.depth <= 8 && !(await avifSpoiled?.call(b) ?? false)) {
      return (f, name);
    }
    final out = File('${p.withoutExtension(f.path)}.jpg');
    final ok = await s.joinRows(
      [(picture: b, top: 0, rows: about.height, height: about.height)],
      width: about.width,
      out: out,
      quality: 96,
    );
    if (ok) return (out, '${p.withoutExtension(name)}.jpg');
  } on FileSystemException {
    // As it is.
  }
  return (f, name);
}

/// The date [a] gets in the phone; null: today's, as chosen in settings.
/// Of one attached before dates were kept it is looked for in the file and
/// its name, and else is the day it was attached.
Future<DateTime?> dateFor(Vault v, Attachment a) async {
  if (!v.settings.keepFileDate) return null;
  final at =
      a.madeAt ??
      await madeInside(SealedSource(v.cipher, v.store.attachmentFile(a.id))) ??
      madeInName(a.name) ??
      a.createdAt;
  return at.year < 1990 ? null : at;
}

/// Saves attachments into the phone's Pictures/Notty or Download/Notty.
Future<void> downloadAttachments(
  BuildContext context,
  List<Attachment> list,
) async {
  final services = context.services;
  final files = list.where((a) => a.hasBlob).toList();
  final done = <SavedFile>[];
  String? error;
  for (final a in files) {
    if (!context.mounted) return;
    try {
      final free = await services.freeSpace();
      if (free != null && free < a.size + (50 << 20)) {
        throw SaveError(
          'мало места: нужно ${formatSize(a.size)}, '
          'свободно ${formatSize(free)}',
        );
      }
      if (!context.mounted) return;
      if (a.kind != AttachmentKind.image) {
        final v = context.vault;
        final s = await services.saveSealed(
          v.store.attachmentFile(a.id),
          v.rawKey,
          a.name,
          at: await dateFor(v, a),
        );
        if (s != null) {
          done.add(s);
          continue;
        }
        if (!context.mounted) return;
      }
      final f = await decryptToTemp(context, a);
      if (!context.mounted) return;
      final (ready, name) = await forPhone(services, f, a.name);
      if (!context.mounted) return;
      done.add(
        await services.saveToDevice(
          ready,
          name,
          image: a.kind == AttachmentKind.image,
          at: await dateFor(context.vault, a),
        ),
      );
    } catch (e) {
      error ??= '$e';
    }
  }
  final first = done.isEmpty ? null : done.first;
  final failed = files.length - done.length;
  if (failed > 0) {
    Toasts.instance.show(
      done.isEmpty
          ? 'Не удалось сохранить: ${error ?? 'нет файла'}'
          : 'Не сохранилось: $failed ($error)',
    );
  }
  if (first == null) {
    if (failed == 0) Toasts.instance.show('Не удалось сохранить: нет файла');
    return;
  }
  // Short: several are often saved one after another, over the photo.
  final album = first.place.startsWith('Галерея');
  Toasts.instance.count(
    'saved ${first.place}',
    done.length,
    (all) => album
        ? (all == 1
              ? 'Сохранено в альбом «Notty»'
              : 'Сохранено в «Notty»: $all')
        : (all == 1
              ? 'Сохранено в Загрузки/Notty'
              : 'В Загрузки/Notty, файлов: $all'),
    action: first.uri.isEmpty
        ? null
        : ToastAction('ОТКРЫТЬ', () => services.openSaved(first)),
  );
}

Future<void> shareAttachment(BuildContext context, Attachment a) async {
  final services = context.services;
  final f = await decryptToTemp(context, a);
  await services.shareFile((await forPhone(services, f, a.name)).$1);
}

/// Several at once; one is shared as before.
Future<void> shareAttachments(
  BuildContext context,
  List<Attachment> list,
) async {
  final services = context.services;
  if (list.length == 1) return shareAttachment(context, list.single);
  final files = <File>[];
  for (final a in list) {
    if (!context.mounted) return;
    final f = await decryptToTemp(context, a);
    files.add((await forPhone(services, f, a.name)).$1);
  }
  await services.shareFiles(files);
}

/// The editor of its kind.
Future<void> editMedia(BuildContext context, Node node, Attachment a) async {
  switch (a.kind) {
    case AttachmentKind.audio:
      await editSound(context, node, a);
    case AttachmentKind.video:
      await editVideo(context, node, a);
    case AttachmentKind.image:
      await editPhoto(context, node, a);
    default:
  }
}

/// Plays [a] of [node], and the others of [list] after it.
Future<void> playSounds(
  BuildContext context,
  Attachment a,
  List<Attachment> list,
  Node node,
) async {
  try {
    final f = await decryptToTemp(context, a);
    await NowPlaying.instance.playTracks([
      for (final x in list)
        NpTrack(
          x,
          from: node.title,
          noteId: node.id,
          path: x.id == a.id ? f.path : null,
        ),
    ], list.indexWhere((x) => x.id == a.id));
  } catch (_) {
    if (context.mounted) showSnack(context, 'Не удалось воспроизвести');
  }
}

/// The books lying in [n] as files.
List<Attachment> bookFilesOf(Node n) => [
  for (final a in n.attachments)
    if (isBookFile(a)) a,
];

/// «Сделать рассказом все», when there is more than one book in [node].
Widget? _allBooksTile(BuildContext context, Node node) {
  final count = bookFilesOf(node).length;
  if (count < 2) return null;
  return ListTile(
    key: const Key('bookStories'),
    leading: const Icon(Icons.library_books),
    title: Text('Сделать рассказами все файлы: $count'),
    subtitle: const Text('отдельными или одним, где файл — том'),
    onTap: () => Navigator.pop(context, 'stories'),
  );
}

/// A link, another note or a file in the app that knows it.
Future<void> openOther(BuildContext context, Attachment a, {Node? node}) async {
  final services = context.services;
  if (node != null && a.hasBlob) addRecent(context.vault, node, file: a.id);
  if (a.kind == AttachmentKind.file && a.hasBlob) {
    if (looksLikeTable(a.name)) return openTable(context, a);
    // Put in as a file before the app could show them.
    if (isOddPicture(a.name)) return _showPicture(context, a);
    if (looksLikeBox(a.name) && !isBookFile(a)) {
      return openArchive(context, a, node: node);
    }
    if (looksLikeApk(a.name)) {
      final f = await decryptToTemp(context, a);
      if (!context.mounted) return;
      return openApk(context, f, attachment: a, node: node);
    }
    // One opened from outside that did not read as words goes on below.
    if (isWordsFile(a.name) && (node == null || !context.vault.isGuest(node))) {
      return readOnce(context, a, node);
    }
  }
  if (node != null && isBookFile(a) && !isStory(node)) {
    final at = FilePlace.read(node, a.id);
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
                key: const Key('bookRead'),
                leading: const Icon(Icons.chrome_reader_mode_outlined),
                title: Text(
                  at == null || at.over ? 'Читать здесь' : 'Читать дальше',
                ),
                subtitle: Text(
                  at == null || at.over
                      ? 'новая заметка не появится, место запомнится'
                      : '${at.said}, с того же места',
                ),
                onTap: () => Navigator.pop(c, 'read'),
              ),
              ListTile(
                key: const Key('bookStory'),
                leading: const Icon(Icons.auto_stories),
                title: const Text('Сделать рассказом'),
                subtitle: const Text('для чтения здесь; файл останется'),
                onTap: () => Navigator.pop(c, 'story'),
              ),
              ?_allBooksTile(c, node),
              ListTile(
                key: const Key('bookFile'),
                leading: const Icon(Icons.open_in_new),
                title: const Text('Открыть в другом приложении'),
                onTap: () => Navigator.pop(c, 'file'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return;
    if (r == 'read') return readOnce(context, a, node);
    if (r == 'story') return bookFilesToStory(context, node, [a]);
    if (r == 'stories') {
      return bookFilesToStory(context, node, bookFilesOf(node));
    }
  }
  switch (a.kind) {
    case AttachmentKind.link:
      if (!await services.openUrl(a.url!) && context.mounted) {
        showSnack(context, 'Не удалось открыть ссылку');
      }
    case AttachmentKind.noteLink:
      final target = context.vault.get(a.targetId);
      if (target == null || context.vault.isHidden(target)) {
        showSnack(context, 'Заметка удалена');
        return;
      }
      await openNode(context, target);
    default:
      await openOutside(context, a);
  }
}

Future<void> _showPicture(BuildContext context, Attachment a) => Navigator.push(
  context,
  MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: Text(a.name)),
      body: InteractiveViewer(
        maxScale: 12,
        child: SizedBox.expand(
          child: EncryptedImage(
            attachmentId: a.id,
            fit: BoxFit.contain,
            cacheWidth: null,
          ),
        ),
      ),
    ),
  ),
);

/// In another app of the phone.
Future<void> openOutside(BuildContext context, Attachment a) async {
  final services = context.services;
  final f = await decryptToTemp(context, a);
  final (ready, _) = await forPhone(services, f, a.name);
  final err = await services.openFile(ready);
  if (err != null && context.mounted) {
    showSnack(context, 'Нет приложения для открытия: $err');
  }
}

/// A link, another note or a file in the app that knows it.
class OtherTile extends StatelessWidget {
  final Node node;
  final Attachment attachment;
  final VoidCallback? onMenu;

  /// Held: picked, with others to pick beside it. The dots are the menu.
  final VoidCallback? onPick;
  const OtherTile({
    super.key,
    required this.node,
    required this.attachment,
    this.onMenu,
    this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final a = attachment;
    final (icon, color, subtitle) = switch (a.kind) {
      AttachmentKind.link => (
        a.url!.startsWith('geo:') ? Icons.place : Icons.link,
        const Color(0xFF64B5F6),
        a.url == a.name ? null : a.url,
      ),
      AttachmentKind.noteLink => (
        Icons.description,
        NColors.yellow,
        'Ссылка на заметку',
      ),
      _ when isPdf(a) => (
        Icons.picture_as_pdf,
        const Color(0xFFE57373),
        switch (PdfPlace.read(node, a.id)) {
          PdfPlace(:final page, :final of) when of > 0 =>
            '${formatSize(a.size)} · страница $page из $of',
          _ => formatSize(a.size),
        },
      ),
      _ when looksLikeApk(a.name) => (
        Icons.android,
        const Color(0xFF81C784),
        '${formatSize(a.size)} · приложение',
      ),
      _ => (
        Icons.insert_drive_file,
        const Color(0xFF90A4AE),
        [formatSize(a.size), ?FilePlace.read(node, a.id)?.said].join(' · '),
      ),
    };
    final tile = ListTile(
      leading: Icon(icon, color: color),
      title: Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: onMenu == null
          ? null
          : IconButton(icon: const Icon(Icons.more_vert), onPressed: onMenu),
      onTap: () => isPdf(a)
          ? openPdf(context, node, a)
          : openOther(context, a, node: node),
      onLongPress: onPick ?? onMenu,
    );
    return Card(
      color: NColors.panel,
      margin: const EdgeInsets.only(top: 6),
      child: onMenu != null && mayBeComic(a) && !context.vault.isGuest(node)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tile,
                ComicFileButtons(
                  key: ValueKey('comic_${a.id}'),
                  node: node,
                  file: a,
                  onRead: () => readArchiveComic(context, a),
                ),
              ],
            )
          : tile,
    );
  }
}

class AudioTile extends StatefulWidget {
  final Attachment attachment;
  final VoidCallback? onMenu;

  /// Held: picked, with others to pick beside it.
  final VoidCallback? onPick;

  /// The note's title, for the bar shown when the note is left.
  final String from;
  final String? noteId;

  /// All the note's sounds, this one among them: after it the next ones
  /// play, like an album.
  final List<Attachment> siblings;
  const AudioTile({
    super.key,
    required this.attachment,
    this.onMenu,
    this.onPick,
    this.from = '',
    this.noteId,
    this.siblings = const [],
  });

  @override
  State<AudioTile> createState() => _AudioTileState();
}

/// A sound of the note. It plays through [NowPlaying]: one sound at a time
/// in the whole app, going on when the note is left.
class _AudioTileState extends State<AudioTile> {
  final _np = NowPlaying.instance;
  bool _loading = false;

  /// Under another screen it is not in sight: the bar at the bottom shows
  /// what plays then.
  bool _seen = false;
  void _see(bool on) {
    if (on == _seen) return;
    _seen = on;
    on ? _np.show(widget.attachment.id) : _np.hide(widget.attachment.id);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _see(TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    _see(false);
    super.dispose();
  }

  bool get _mine => _np.current?.id == widget.attachment.id;

  Future<void> _toggle() async {
    if (_mine) return _np.toggle();
    setState(() => _loading = true);
    try {
      final f = await decryptToTemp(context, widget.attachment);
      final me = widget.attachment;
      final list = widget.siblings.any((a) => a.id == me.id)
          ? widget.siblings
          : [me];
      await _np.playTracks([
        for (final a in list)
          NpTrack(
            a,
            from: widget.from,
            noteId: widget.noteId,
            path: a.id == me.id ? f.path : null,
          ),
      ], list.indexWhere((a) => a.id == me.id));
    } catch (e) {
      if (mounted) showSnack(context, 'Не удалось воспроизвести');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Where the finger is on the bar: the sound jumps when it lets go.
  double? _drag;

  @override
  Widget build(BuildContext context) => PartBuilder(
    listenable: _np,
    // Others of the note do not follow the time of the one that plays.
    pick: () => (
      _mine ? (_np.playing, _np.position, _np.duration) : null,
      _np.rate,
      _np.loop,
      _np.started,
    ),
    builder: _tile,
  );

  Widget _tile(BuildContext context) {
    final mine = _mine;
    final playing = mine && _np.playing;
    final max = mine ? _np.duration.inMilliseconds.toDouble() : 0.0;
    final dim = TextStyle(fontSize: 12, color: NColors.textDim);
    return Card(
      color: NColors.panel,
      margin: const EdgeInsets.only(top: 6),
      child: InkWell(
        onLongPress: widget.onPick,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Row(
            children: [
              IconButton(
                key: Key('audioPlay_${widget.attachment.id}'),
                icon: _loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        playing ? Icons.pause_circle : Icons.play_circle,
                        size: 34,
                        color: NColors.yellow,
                      ),
                onPressed: _loading ? null : _toggle,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.attachment.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (mine && max > 0)
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          overlayShape: SliderComponentShape.noOverlay,
                        ),
                        child: Slider(
                          value:
                              (_drag ?? _np.position.inMilliseconds.toDouble())
                                  .clamp(0, max),
                          max: max,
                          onChanged: (v) => setState(() => _drag = v),
                          onChangeEnd: (v) {
                            setState(() => _drag = null);
                            _np.seek(Duration(milliseconds: v.round()));
                          },
                        ),
                      ),
                    Row(
                      children: [
                        Text(
                          mine && max > 0
                              ? '${fmtTime(_drag == null ? _np.position : Duration(milliseconds: _drag!.round()))} / '
                                    '${fmtTime(_np.duration)}'
                              : formatSize(widget.attachment.size),
                          style: dim,
                        ),
                        if (context.vault.media.favorites.contains(
                          widget.attachment.id,
                        ))
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(
                              Icons.favorite,
                              size: 14,
                              color: NColors.danger,
                            ),
                          ),
                        const Spacer(),
                        SpeedButton(
                          key: Key('audioSpeed_${widget.attachment.id}'),
                          rate: _np.rate,
                          onChanged: _np.setRate,
                        ),
                        if (mine)
                          IconButton(
                            key: Key('audioOpen_${widget.attachment.id}'),
                            tooltip: 'Весь плеер',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.open_in_full, size: 20),
                            onPressed: () => openAudioPlayer(context),
                          ),
                        IconButton(
                          key: Key('audioLoop_${widget.attachment.id}'),
                          tooltip: 'По кругу',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.repeat,
                            size: 20,
                            color: _np.loop && (mine || !_np.started)
                                ? NColors.yellow
                                : NColors.textDim,
                          ),
                          onPressed: () => _np.setLoop(!_np.loop),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (widget.onMenu != null)
                IconButton(
                  icon: const Icon(Icons.more_vert),
                  onPressed: widget.onMenu,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Играть все": a note's sounds one after another.
class PlayAllButton extends StatelessWidget {
  final List<Attachment> sounds;
  final String from;
  final String? noteId;
  const PlayAllButton({
    super.key,
    required this.sounds,
    this.from = '',
    this.noteId,
  });

  @override
  Widget build(BuildContext context) {
    final np = NowPlaying.instance;
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const Key('audioPlayAll'),
        icon: const Icon(Icons.playlist_play),
        label: Text('Играть все (${sounds.length})'),
        onPressed: () async {
          try {
            // The first at once; the rest as each comes up.
            final first = await decryptToTemp(context, sounds.first);
            await np.playTracks([
              for (final a in sounds)
                NpTrack(
                  a,
                  from: from,
                  noteId: noteId,
                  path: a == sounds.first ? first.path : null,
                ),
            ], np.shuffle ? -1 : 0);
          } catch (_) {
            if (context.mounted) showSnack(context, 'Не удалось воспроизвести');
          }
        },
      ),
    );
  }
}

/// Playback speeds offered for audio and video.
const playbackRates = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

String rateLabel(double r) =>
    '${r == r.roundToDouble() ? r.toInt() : r.toString().replaceAll('.', ',')}×';

/// «1×» — opens the list of speeds.
class SpeedButton extends StatelessWidget {
  final double rate;
  final ValueChanged<double> onChanged;
  final Color? color;
  const SpeedButton({
    super.key,
    required this.rate,
    required this.onChanged,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<double>(
      tooltip: 'Скорость',
      initialValue: rate,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final r in playbackRates)
          PopupMenuItem(
            key: Key('rate_$r'),
            value: r,
            child: Text(rateLabel(r)),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          rateLabel(rate),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: rate == 1 ? (color ?? NColors.textDim) : NColors.yellow,
          ),
        ),
      ),
    );
  }
}

/// Opens the photos [ids] of [node] full screen, starting at [index].
void openImageViewer(
  BuildContext context,
  Node node,
  List<String> ids,
  int index,
) {
  final byId = {for (final a in node.attachments) a.id: a};
  final images = [for (final id in ids) ?byId[id]];
  if (images.isEmpty) return;
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ImageViewer(
        node: node,
        images: images,
        initial: index.clamp(0, images.length - 1),
      ),
    ),
  );
}

class ImageViewer extends StatefulWidget {
  final Node node;
  final List<Attachment> images;
  final int initial;

  /// The note of each photo, when they come from several (the gallery).
  final List<Node>? owners;
  const ImageViewer({
    super.key,
    required this.node,
    required this.images,
    required this.initial,
    this.owners,
  });

  @override
  State<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<ImageViewer> {
  late final _page = PageController(initialPage: _index);
  late int _index = widget.initial;
  final _thumbs = ScrollController();

  /// The shown photo is zoomed in: a sideways drag moves it, not the page.
  bool _zoomed = false;

  /// Bars and thumbnails shown; a tap on the photo hides them.
  bool _ui = true;

  /// How far the photo is pulled down; let go far enough and it closes.
  double _drag = 0;

  static const _thumb = 64.0;

  bool _noted = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_noted) return;
    _noted = true;
    _dropOut();
    if (_images.isEmpty) return;
    addRecent(context.vault, _owner(_index), file: _images[_index].id);
  }

  /// Those left out for their age are not among the pages.
  void _dropOut() {
    final here = _images[_index].id;
    for (var i = _images.length - 1; i >= 0; i--) {
      if (!ageOut(context, _images[i].id)) continue;
      _images.removeAt(i);
      _owners?.removeAt(i);
    }
    final at = _images.indexWhere((a) => a.id == here);
    _index = at < 0 ? 0 : at;
  }

  @override
  void dispose() {
    _show?.cancel();
    _page.dispose();
    _thumbs.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _center(_index));
  }

  void _turned(int i) {
    setState(() {
      _index = i;
      _zoomed = false;
    });
    _center(i);
  }

  /// Keeps the current thumbnail in the middle of the strip.
  void _center(int i) {
    if (mounted && _thumbs.hasClients) {
      final w = MediaQuery.sizeOf(context).width;
      final to = (i * (_thumb + 6) - (w - _thumb) / 2).clamp(
        0.0,
        _thumbs.position.maxScrollExtent,
      );
      _thumbs.animateTo(
        to,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  }

  late final _images = [...widget.images];
  late final _owners = widget.owners == null ? null : [...widget.owners!];
  Node _owner(int i) => _owners?[i] ?? widget.node;

  /// Whether the shown photo belongs to a note, not to a list of offers.
  bool get _mine =>
      _owner(_index).attachments.any((a) => a.id == _images[_index].id);

  /// Files that some note has.
  Set<String> _inNotes() {
    final v = context.vault;
    return {
      for (final n in v.all)
        if (!v.isHidden(n))
          for (final a in n.attachments) a.id,
    };
  }

  /// Back from a note: photos deleted there are not shown any more.
  void _dropGone() {
    if (!mounted) return;
    final live = _inNotes();
    final here = _images[_index].id;
    final before = _images.length;
    for (var i = _images.length - 1; i >= 0; i--) {
      if (live.contains(_images[i].id)) continue;
      _images.removeAt(i);
      _owners?.removeAt(i);
    }
    if (_images.length == before) return;
    if (_images.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final at = _images.indexWhere((a) => a.id == here);
    setState(() {
      _index = at < 0 ? _index.clamp(0, _images.length - 1) : at;
      _zoomed = false;
    });
    keepPage(_page, _index);
  }

  Future<InkSheet?> _sheetOf(Attachment a) async {
    try {
      return InkSheet.from(await context.vault.readAttachment(a.id));
    } catch (_) {
      return null;
    }
  }

  Future<void> _edit() async {
    _stopShow();
    final n = _owner(_index);
    final sheet = await _sheetOf(_images[_index]);
    if (!mounted) return;
    if (sheet != null) {
      final how = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('editInk'),
                leading: const Icon(Icons.draw_outlined),
                title: const Text('Дописать от руки'),
                onTap: () => Navigator.pop(c, 'ink'),
              ),
              ListTile(
                key: const Key('editInkPhoto'),
                leading: const Icon(Icons.crop),
                title: const Text('Изменить как фото'),
                subtitle: const Text(
                  'Дописать от руки потом можно будет, только вернув оригинал',
                ),
                onTap: () => Navigator.pop(c, 'photo'),
              ),
            ],
          ),
        ),
      );
      if (how == null || !mounted) return;
      if (how == 'ink') {
        final now = await openInk(
          context,
          node: n,
          file: _images[_index],
          sheet: sheet,
        );
        if (now != null && mounted) {
          setState(() {
            _zoomed = false;
            _images[_index] = now;
          });
        }
        return;
      }
    }
    final r = await editPhoto(context, n, _images[_index]);
    if (r == null || !mounted) return;
    setState(() {
      _zoomed = false;
      if (r.fresh) {
        _images.insert(_index + 1, r.file);
        _owners?.insert(_index + 1, n);
      } else {
        _images[_index] = r.file;
      }
    });
    if (r.fresh) {
      // Once the page is there.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _page.jumpToPage(_index + 1);
      });
    }
  }

  Future<void> _revert() async {
    final was = await revertPhoto(context.vault, _images[_index]);
    if (was != null && mounted) setState(() => _images[_index] = was);
  }

  /// To the trash of files, and on to the next one.
  Future<void> _delete() async {
    _stopShow();
    final i = _index;
    await trashMedia(context.vault, [(_owner(i), _images[i])]);
    if (!mounted) return;
    if (_images.length == 1) return Navigator.pop(context);
    setState(() {
      _images.removeAt(i);
      _owners?.removeAt(i);
      _index = i.clamp(0, _images.length - 1);
      _zoomed = false;
    });
    keepPage(_page, _index);
  }

  /// Pulled down: closes; pushed up: what the photo is and where from.
  void _dragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (_drag > 120 || v > 900) {
      Navigator.maybePop(context);
      return;
    }
    final up = _drag < -80 || v < -900;
    setState(() => _drag = 0);
    if (up) _info();
  }

  Timer? _show;

  /// Turns the pages by itself every 3 s; a touch stops it.
  void _slideshow() {
    _show?.cancel();
    setState(() => _ui = false);
    _show = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      final next = (_index + 1) % _images.length;
      _page.animateToPage(
        next,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    });
  }

  void _stopShow() {
    if (_show == null) return;
    _show!.cancel();
    _show = null;
    setState(() => _ui = true);
  }

  Future<void> _words(Attachment a) =>
      translatePhoto(context, _owner(_index), a);

  Future<void> _caption() async {
    await editCaption(context, _images[_index]);
    if (mounted) setState(() {});
  }

  Future<String?> _measure(Attachment a) => _measureOf(context.vault, a);

  Future<void> _info() async {
    final a = _images[_index], n = _owner(_index);
    final open = await showFileFacts(context, n, a, () async {
      final size = await _measure(a);
      return [
        if (size != null) (Icons.photo_size_select_large, 'Размер', size),
      ];
    });
    if (!open || !mounted) return;
    await openNode(context, n);
    _dropGone();
  }

  Future<void> _wallpaper() async {
    final a = _images[_index];
    final services = context.services;
    final which = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(title: Text('Поставить на обои')),
              for (final (v, t) in const [
                (1, 'Главный экран'),
                (2, 'Экран блокировки'),
                (3, 'Оба экрана'),
              ])
                ListTile(title: Text(t), onTap: () => Navigator.pop(c, v)),
            ],
          ),
        ),
      ),
    );
    if (which == null || !mounted) return;
    final f = await decryptToTemp(context, a);
    final ok = await services.setWallpaper(f, which);
    Toasts.instance.show(ok ? 'Обои поставлены' : 'Не удалось поставить обои');
  }

  @override
  Widget build(BuildContext context) {
    if (_images.isEmpty) {
      return Scaffold(appBar: AppBar(), body: const AgeCover());
    }
    final a = _images[_index];
    final many = _images.length > 1;
    final fade = (1 - _drag.abs() / 400).clamp(0.3, 1.0);
    final bar = !_ui
        ? null
        : AppBar(
            backgroundColor: Colors.black54,
            titleSpacing: 0,
            // Whole however many buttons there are, not «1 / …».
            title: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('${_index + 1} / ${_images.length}'),
            ),
            actions: [
              FavoriteButton(attachment: a),
              MediaNotesButton(attachment: a, onDone: _dropGone),
              if (_mine)
                IconButton(
                  key: const Key('viewerEdit'),
                  tooltip: 'Изменить',
                  icon: const Icon(Icons.edit),
                  onPressed: _edit,
                ),
              IconButton(
                key: const Key('viewerDownload'),
                tooltip: 'Скачать на телефон',
                icon: const Icon(Icons.download),
                onPressed: () => downloadAttachments(context, [a]),
              ),
              PopupMenuButton<String>(
                key: const Key('viewerMore'),
                onSelected: (v) => switch (v) {
                  'info' => _info(),
                  'caption' => _caption(),
                  'revert' => _revert(),
                  'delete' => _delete(),
                  'share' => shareAttachment(context, a),
                  'show' => _slideshow(),
                  'album' => pickAlbumFor(context, [(_owner(_index), a)]),
                  'who' => markWhoFor(context, [(_owner(_index), a)]),
                  'tags' => editFileTags(context, [a]),
                  'age' => markAgeFor(context, [a]),
                  'like' => searchLike(context, a),
                  'words' => _words(a),
                  'wall' => _wallpaper(),
                  'ocr' => ocrAttachment(context, _owner(_index), a),
                  'sign' => signPaper(context, _owner(_index), a),
                  'mark' => markPaper(context, _owner(_index), a),
                  _ => null,
                },
                itemBuilder: (c) => [
                  const PopupMenuItem(
                    value: 'share',
                    child: Text('Поделиться'),
                  ),
                  PopupMenuItem(
                    key: const Key('viewerTags'),
                    value: 'tags',
                    child: Text(
                      a.tags.isEmpty ? 'Теги' : 'Теги · ${a.tags.length}',
                    ),
                  ),
                  PopupMenuItem(
                    key: const Key('viewerCaptionEdit'),
                    value: 'caption',
                    child: Text(
                      a.caption.isEmpty
                          ? 'Добавить описание'
                          : 'Изменить описание',
                    ),
                  ),
                  if (a.orig != null)
                    const PopupMenuItem(
                      key: Key('viewerRevert'),
                      value: 'revert',
                      child: Text('Вернуть оригинал'),
                    ),
                  const PopupMenuItem(value: 'info', child: Text('Сведения')),
                  if (many)
                    const PopupMenuItem(
                      value: 'show',
                      child: Text('Слайд-шоу'),
                    ),
                  const PopupMenuItem(
                    value: 'album',
                    child: Text('Добавить в альбом'),
                  ),
                  const PopupMenuItem(
                    key: Key('viewerWho'),
                    value: 'who',
                    child: Text('Кто на фото'),
                  ),
                  const PopupMenuItem(
                    key: Key('viewerAge'),
                    value: 'age',
                    child: Text('Возраст'),
                  ),
                  const PopupMenuItem(
                    key: Key('viewerLike'),
                    value: 'like',
                    child: Text('Найти похожие'),
                  ),
                  const PopupMenuItem(
                    value: 'wall',
                    child: Text('Поставить на обои'),
                  ),
                  if (isPaper(a)) ...[
                    const PopupMenuItem(
                      key: Key('viewerSign'),
                      value: 'sign',
                      child: Text('Поставить подпись'),
                    ),
                    const PopupMenuItem(
                      value: 'mark',
                      child: Text('Водяной знак на копию'),
                    ),
                  ],
                  const PopupMenuItem(
                    key: Key('viewerWords'),
                    value: 'words',
                    child: Locked({
                      Needs.pages,
                      Needs.translate,
                    }, child: Text('Перевести надписи')),
                  ),
                  const PopupMenuItem(
                    key: Key('viewerOcr'),
                    value: 'ocr',
                    child: Locked({Needs.text}, child: Text('Текст с фото')),
                  ),
                  if (_mine)
                    const PopupMenuItem(
                      key: Key('viewerDelete'),
                      value: 'delete',
                      child: Text(
                        'Удалить',
                        style: TextStyle(color: NColors.danger),
                      ),
                    ),
                ],
              ),
            ],
          );
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: fade),
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const Key('viewerPull'),
              onVerticalDragUpdate: _zoomed
                  ? null
                  : (d) => setState(() => _drag += d.delta.dy),
              onVerticalDragEnd: _zoomed ? null : _dragEnd,
              child: Transform.translate(
                offset: Offset(0, _drag),
                child: PinchArea(
                  child: PageView.builder(
                    key: const Key('viewerPages'),
                    controller: _page,
                    physics: _zoomed
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    itemCount: _images.length,
                    onPageChanged: _turned,
                    itemBuilder: (c, i) => ZoomablePhoto(
                      key: ValueKey('${_images[i].id} ${_images[i].size}'),
                      attachmentId: _images[i].id,
                      onZoom: (z) {
                        if (i != _index || z == _zoomed) return;
                        setState(() {
                          _zoomed = z;
                          _drag = 0;
                        });
                        if (z) keepPage(_page, _index);
                      },
                      onTap: () => _show != null
                          ? _stopShow()
                          : setState(() => _ui = !_ui),
                      onClose: () => Navigator.maybePop(context),
                      onPast: (step) {
                        final to = _index + step;
                        if (i != _index || to < 0 || to >= _images.length) {
                          return;
                        }
                        unawaited(
                          _page.animateToPage(
                            to,
                            duration: const Duration(milliseconds: 260),
                            curve: Curves.easeOut,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (bar != null) Positioned(top: 0, left: 0, right: 0, child: bar),
          // The bars float over the photo, so showing or hiding them never
          // resizes or shifts it; dark glass keeps both readable.
          if (_ui && _drag == 0 && (a.caption.isNotEmpty || many))
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: Colors.black54,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (a.caption.isNotEmpty)
                      SafeArea(
                        top: false,
                        bottom: !many,
                        child: GestureDetector(
                          key: const Key('viewerCaption'),
                          behavior: HitTestBehavior.opaque,
                          onTap: _info,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                            child: Text(
                              a.caption,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    if (many)
                      SafeArea(
                        top: false,
                        child: SizedBox(
                          height: _thumb + 16,
                          child: ListView.separated(
                            key: const Key('viewerThumbs'),
                            controller: _thumbs,
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            itemCount: _images.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 6),
                            itemBuilder: (c, i) => GestureDetector(
                              key: Key('viewerThumb_$i'),
                              onTap: () => _page.jumpToPage(i),
                              child: Container(
                                width: _thumb,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: i == _index
                                        ? context.accent
                                        : Colors.transparent,
                                    width: 2,
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: Opacity(
                                    opacity: i == _index ? 1 : 0.6,
                                    child: EncryptedImage(
                                      attachmentId: _images[i].id,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Follows the fingers over the pages of a viewer: two of them always zoom
/// the photo under the first. Once a page begins to turn, the pages let no
/// touch through to the photo, so the second finger is seen only from up
/// here.
class PinchArea extends StatefulWidget {
  final Widget child;
  const PinchArea({super.key, required this.child});

  static _PinchAreaState? _of(BuildContext c) =>
      c.findAncestorStateOfType<_PinchAreaState>();

  @override
  State<PinchArea> createState() => _PinchAreaState();
}

class _PinchAreaState extends State<PinchArea> {
  final _fingers = <int, Offset>{};
  _ZoomablePhotoState? _photo;
  bool _on = false;

  void _take(_ZoomablePhotoState p) {
    if (_fingers.isEmpty) _photo = p;
  }

  _ZoomablePhotoState? get _live => (_photo?.mounted ?? false) ? _photo : null;

  void _down(PointerDownEvent e) {
    _fingers[e.pointer] = e.position;
    if (_fingers.length == 2 && !_on && _live != null) {
      _on = true;
      _live!._pinchStart();
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    final before = _fingers.values.take(2).toList();
    _fingers[e.pointer] = e.position;
    if (_on) _live?._pinchMove(before, _fingers.values.take(2).toList());
  }

  void _up(PointerEvent e) {
    _fingers.remove(e.pointer);
    if (_fingers.isNotEmpty) return;
    if (_on) _live?._pinchEnd();
    _on = false;
    _photo = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    child: widget.child,
  );
}

/// Puts a page turn begun by the first finger of a pinch back.
void keepPage(PageController page, int index) =>
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (page.hasClients && page.page != index.toDouble()) {
        page.jumpToPage(index);
      }
    });

/// The heart in the bar of a photo, a video or a sound.
class FavoriteButton extends StatelessWidget {
  final Attachment attachment;
  const FavoriteButton({super.key, required this.attachment});

  @override
  Widget build(BuildContext context) => QuietBuilder(
    listenable: context.vault,
    builder: (c, _) {
      final fav = c.vault.media.favorites.contains(attachment.id);
      return IconButton(
        key: const Key('viewerFavorite'),
        tooltip: fav ? 'Убрать из избранного' : 'В избранное',
        icon: Icon(
          fav ? Icons.favorite : Icons.favorite_border,
          color: fav ? NColors.danger : null,
        ),
        onPressed: () => c.vault.toggleFavorite(attachment.id),
      );
    },
  );
}

/// «Заметки» in the bar of a photo or video on the whole screen.
class MediaNotesButton extends StatelessWidget {
  final Attachment attachment;

  /// Called once it is closed, or one is back from the note it opened.
  final VoidCallback? onDone;
  const MediaNotesButton({super.key, required this.attachment, this.onDone});

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('viewerNotes'),
    tooltip: 'Заметки',
    icon: const Icon(Icons.description_outlined),
    onPressed: () async {
      await showMediaNotes(context, attachment);
      onDone?.call();
    },
  );
}

/// One photo full screen: pinch or double tap to zoom in (where tapped),
/// drag to move around; double tap again or pinch out to go back.
class ZoomablePhoto extends StatefulWidget {
  final String attachmentId;
  final ValueChanged<bool> onZoom;
  final VoidCallback onClose;

  /// Shown in place of the photo (a playing video), zoomed the same way.
  final Widget? child;
  final VoidCallback? onTap;

  /// A double tap not zoomed in, with where it was across (0 left, 1
  /// right): true when it was taken (a video skips back or ahead), else
  /// it zooms in.
  final bool Function(double across)? onDoubleTapAt;

  /// A finger held down and lifted (a video plays faster meanwhile).
  final VoidCallback? onHoldStart;
  final VoidCallback? onHoldEnd;

  /// Zoomed in and pulled on past its side: to the next one (1) or the one
  /// before (−1), without zooming out first.
  final ValueChanged<int>? onPast;

  /// Says when the photos turned away from are to be whole again.
  final Listenable? whole;
  const ZoomablePhoto({
    this.whole,
    super.key,
    required this.attachmentId,
    required this.onZoom,
    required this.onClose,
    this.child,
    this.onTap,
    this.onDoubleTapAt,
    this.onHoldStart,
    this.onHoldEnd,
    this.onPast,
  });

  @override
  State<ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<ZoomablePhoto>
    with SingleTickerProviderStateMixin {
  /// A pinch began and not every finger is up yet.
  bool _pinch = false;

  void _pinchStart() {
    _anim.stop();
    _pinch = true;
    widget.onZoom(true);
    setState(() {});
  }

  /// The fingers went from [before] to [after] (places on the screen: the
  /// page may have moved under the first of them).
  void _pinchMove(List<Offset> before, List<Offset> after) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final size = box.size;
    Offset mid(List<Offset> l) =>
        box.globalToLocal(l.length < 2 ? l.first : (l[0] + l[1]) / 2);
    final from = mid(before), to = mid(after);
    final m = _t.value;
    final k = m.getMaxScaleOnAxis();
    var next = k;
    if (after.length == 2) {
      final was = (before[0] - before[1]).distance;
      final now = (after[0] - after[1]).distance;
      if (was > 1 && now > 1) next = (k * now / was).clamp(1.0, _maxScale);
    }
    // The spot between the fingers stays between them.
    final shift = m.getTranslation();
    final x = to.dx - (from.dx - shift.x) * next / k;
    final y = to.dy - (from.dy - shift.y) * next / k;
    _t.value = Matrix4.identity()
      ..translateByDouble(
        x.clamp(size.width * (1 - next), 0),
        y.clamp(size.height * (1 - next), 0),
        0,
        1,
      )
      ..scaleByDouble(next, next, 1, 1);
  }

  void _pinchEnd() {
    _pinch = false;
    if (!_zoomed) _t.value = Matrix4.identity();
    widget.onZoom(_zoomed);
    if (mounted) setState(() {});
  }

  static const _maxScale = 8.0;

  /// How far the photo could still go to its left side and to its right one
  /// as the finger came down, and how far the finger went.
  double _toLeft = 0, _toRight = 0;
  Offset _pulled = Offset.zero;

  void _panStart(ScaleStartDetails d) {
    final w = context.size?.width ?? 0;
    final x = _t.value.getTranslation().x;
    final k = _t.value.getMaxScaleOnAxis();
    _pulled = Offset.zero;
    _toLeft = math.max(0, -x);
    _toRight = math.max(0, x - w * (1 - k));
  }

  void _panEnd(ScaleEndDetails d) {
    final dx = _pulled.dx, w = context.size?.width ?? 0;
    if (!_zoomed || _pinch || widget.onPast == null || w == 0) return;
    if (dx.abs() < _pulled.dy.abs() * 1.2) return;
    final room = dx > 0 ? _toLeft : _toRight;
    // What of the way went on past the side.
    final past = dx.abs() - room;
    // At the side already a short pull or a flick is enough; from the middle
    // of the photo it is to be meant.
    final near = room < w * 0.07;
    final vx = d.velocity.pixelsPerSecond.dx;
    final flick = vx.abs() > 500 && (vx > 0) == (dx > 0);
    if (near ? past > w * 0.11 || flick && past > 12 : past > w * 0.2) {
      widget.onPast!(dx > 0 ? -1 : 1);
    }
  }

  /// Turned away from close up: whole again when one is back.
  void _whole() {
    if (!mounted || _pinch || !_zoomed) return;
    _anim.stop();
    _t.value = Matrix4.identity();
  }

  final _t = TransformationController();
  late final _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _to;
  Offset _tap = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _t.addListener(_changed);
    widget.whole?.addListener(_whole);
    _anim.addListener(() {
      if (_to != null) _t.value = _to!.value;
    });
  }

  void _changed() {
    final z = _t.value.getMaxScaleOnAxis() > 1.01;
    if (z != _zoomed) {
      _zoomed = z;
      // While two fingers are down the page stays put either way.
      if (!_pinch) widget.onZoom(z);
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.whole?.removeListener(_whole);
    _t.dispose();
    _anim.dispose();
    super.dispose();
  }

  void _animateTo(Matrix4 m) {
    _to = Matrix4Tween(
      begin: _t.value,
      end: m,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.forward(from: 0);
  }

  void _doubleTap() {
    if (_zoomed) {
      _animateTo(Matrix4.identity());
      return;
    }
    final w = context.size?.width ?? 0;
    if (w > 0 && (widget.onDoubleTapAt?.call(_tap.dx / w) ?? false)) return;
    const k = 2.5;
    // The tapped spot stays under the finger.
    final m = Matrix4.identity()
      ..translateByDouble(-_tap.dx * (k - 1), -_tap.dy * (k - 1), 0, 1)
      ..scaleByDouble(k, k, 1, 1);
    _animateTo(m);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => PinchArea._of(context)?._take(this),
      child: GestureDetector(
        key: Key('zoomPhoto_${widget.attachmentId}'),
        onDoubleTapDown: (d) => _tap = d.localPosition,
        onDoubleTap: _doubleTap,
        onTap: widget.onTap,
        onLongPressStart: widget.onHoldStart == null
            ? null
            : (_) {
                if (!_pinch) widget.onHoldStart!();
              },
        onLongPressEnd: widget.onHoldEnd == null
            ? null
            : (_) => widget.onHoldEnd!(),
        child: InteractiveViewer(
          transformationController: _t,
          maxScale: _maxScale,
          scaleEnabled: false,
          // Pan only once zoomed in: a drag of a whole photo turns the
          // page.
          panEnabled: _zoomed && !_pinch,
          onInteractionStart: _panStart,
          onInteractionUpdate: (d) => _pulled += d.focalPointDelta,
          onInteractionEnd: _panEnd,
          child: SizedBox.expand(
            child:
                widget.child ??
                EncryptedImage(
                  attachmentId: widget.attachmentId,
                  fit: BoxFit.contain,
                  cacheWidth: null,
                ),
          ),
        ),
      ),
    );
  }
}

/// What is added most, for the bar below a note and the row over the
/// keyboard. The rest is under «Ещё», and nothing stands in both.
/// [context] must outlive the button: the keyboard goes when it is pressed.
List<(String, IconData, Color, String, VoidCallback)> _added(
  BuildContext context,
  Node node,
) => [
  (
    'image',
    Icons.photo_library,
    const Color(0xFF81C784),
    'Галерея',
    () => addFromPhone(context, node),
  ),
  (
    'camera',
    Icons.photo_camera,
    const Color(0xFF4DD0E1),
    'Камера',
    () => addFromCamera(context, node),
  ),
  (
    'audio',
    Icons.mic,
    const Color(0xFFFFB74D),
    'Голос',
    () => recordVoice(context, node),
  ),
  (
    'file',
    Icons.attach_file,
    const Color(0xFF90A4AE),
    'Файл',
    () => addFromFiles(context, node),
  ),
  (
    'more',
    Icons.add_circle_outline,
    const Color(0xFF64B5F6),
    'Ещё',
    () => showAddSheet(context, node, rest: true),
  ),
];

Widget _addedRow(BuildContext context, Node node, String prefix, double high) =>
    SizedBox(
      height: high,
      child: Row(
        children: [
          for (final (id, icon, color, label, onTap) in _added(context, node))
            Expanded(
              child: InkWell(
                key: Key('$prefix$id'),
                onTap: onTap,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: color, size: high < 60 ? 23 : 26),
                    SizedBox(height: high < 60 ? 0 : 2),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: NColors.textDim, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );

/// Bottom bar of the editor.
class AttachmentBar extends StatelessWidget {
  final Node node;
  const AttachmentBar({super.key, required this.node});

  @override
  Widget build(BuildContext context) => Material(
    color: NColors.bar,
    child: SafeArea(child: _addedRow(context, node, 'bar_', 60)),
  );
}

/// The rows over the keyboard: what is added to the note (the bar below is
/// behind the keyboard then), and the styles of the text. On a phone lying on
/// its side there is height for one row only.
class WritingBars extends StatefulWidget {
  final Node node;

  /// Whether the note has the bar of files at all.
  final bool files;
  final VoidCallback? onBlock;
  const WritingBars({
    super.key,
    required this.node,
    required this.files,
    this.onBlock,
  });

  @override
  State<WritingBars> createState() => _WritingBarsState();
}

class _WritingBarsState extends State<WritingBars> with WidgetsBindingObserver {
  /// The keyboard is up; the Scaffold hides it from what is inside.
  bool _keys = false;
  bool _low = false;

  bool _look() {
    final view = View.of(context);
    final keys = view.viewInsets.bottom > 0;
    final low = view.physicalSize.height / view.devicePixelRatio < 500;
    if (keys == _keys && low == _low) return false;
    _keys = keys;
    _low = low;
    return true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didChangeMetrics() {
    if (mounted && _look()) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.files && _keys;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (files && !_low)
          Material(
            key: const Key('keysFiles'),
            color: NColors.bar,
            child: _addedRow(context, widget.node, 'keys_', 48),
          ),
        StyleBar(
          node: widget.node,
          onBlock: widget.onBlock,
          more: [
            if (files && _low)
              for (final (id, icon, color, label, onTap) in _added(
                context,
                widget.node,
              ))
                IconButton(
                  key: Key('keys_$id'),
                  tooltip: label,
                  icon: Icon(icon, color: color),
                  onPressed: onTap,
                ),
          ],
        ),
      ],
    );
  }
}

/// The voice, kept as a sound of [node], with its words if asked for.
Future<void> recordVoice(BuildContext context, Node node) async {
  final vault = context.vault;
  final services = context.services;
  final dir = await services.tempDir();
  final path = '${dir.path}/rec_${DateTime.now().millisecondsSinceEpoch}.m4a';
  if (!context.mounted) return;
  if (!await services.startRecording(path)) {
    if (context.mounted) showSnack(context, 'Нет доступа к микрофону');
    return;
  }
  if (!context.mounted) return;
  final save = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => const _RecordingSheet(),
  );
  if (save == null) {
    await services.cancelRecording();
    return;
  }
  final out = await services.stopRecording();
  if (out == null) return;
  final f = File(out);
  final name =
      'Запись ${DateFormat('dd.MM.yyyy HH:mm').format(DateTime.now())}.m4a';
  await vault.addFileAttachment(
    node,
    f,
    kind: AttachmentKind.audio,
    name: name,
  );
  try {
    // The record is kept first: whatever goes wrong with the words, what
    // was said is not lost.
    if (save == 'text' && context.mounted && await speechReady(context)) {
      if (context.mounted) await recordToNote(context, node, f);
    }
  } finally {
    if (await f.exists()) await f.delete();
  }
}

/// A link in [node]: to a site ('web'), a place ('geo') or a note ('note').
Future<void> addLinkTo(BuildContext context, Node node, String kind) async {
  final vault = context.vault;
  switch (kind) {
    case 'web':
      final url = await promptText(
        context,
        'Веб ссылка',
        hint: 'https://…',
        keyboard: TextInputType.url,
      );
      if (url == null || url.trim().isEmpty || !context.mounted) return;
      final name = await promptText(
        context,
        'Имя ссылки',
        hint: 'необязательно',
      );
      await vault.addLink(node, url, name: name);
    case 'geo':
      final place = await promptText(
        context,
        'Адрес или координаты',
        hint: 'Алматы, Абая 10  или  43.2389, 76.8897',
      );
      if (place == null || place.trim().isEmpty) return;
      final coords = RegExp(r'^\s*(-?\d+(\.\d+)?)\s*,\s*(-?\d+(\.\d+)?)\s*$')
          .firstMatch(place);
      final url = coords != null
          ? 'geo:${coords.group(1)},${coords.group(3)}'
          : 'geo:0,0?q=${Uri.encodeComponent(place.trim())}';
      await vault.addLink(node, url, name: place.trim());
    case 'note':
      final target = await showDialog<Node>(
        context: context,
        builder: (_) => NotePickerDialog(vault: vault, exclude: node.id),
      );
      if (target != null) await vault.addNoteLink(node, target);
  }
}

/// Records what is said to be translated; null: changed my mind or the
/// microphone was not given. The file is the caller's to delete.
Future<File?> recordToTranslate(BuildContext context, String lang) async {
  final services = context.services;
  final dir = await services.tempDir();
  final path = '${dir.path}/say_${DateTime.now().millisecondsSinceEpoch}.m4a';
  if (!await services.startRecording(path)) {
    if (context.mounted) showSnack(context, 'Нет доступа к микрофону');
    return null;
  }
  if (!context.mounted) {
    await services.cancelRecording();
    return null;
  }
  final go = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => _RecordingSheet(lang: lang),
  );
  if (go == null) {
    await services.cancelRecording();
    return null;
  }
  final out = await services.stopRecording();
  return out == null ? null : File(out);
}

class _RecordingSheet extends StatefulWidget {
  /// Only to be translated: the language spoken.
  final String? lang;
  const _RecordingSheet({this.lang});
  @override
  State<_RecordingSheet> createState() => _RecordingSheetState();
}

class _RecordingSheetState extends State<_RecordingSheet> {
  final _sw = Stopwatch()..start();
  late final Timer _t = Timer.periodic(
    const Duration(milliseconds: 250),
    (_) => setState(() {}),
  );

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _sw.elapsed;
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.mic, color: NColors.danger, size: 48),
              const SizedBox(height: 8),
              if (widget.lang case final l?)
                Text('Говорите: ${l.toLowerCase()}'),
              Text(
                '${s.inMinutes}:${(s.inSeconds % 60).toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 32),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('ОТМЕНА'),
                  ),
                  if (widget.lang != null)
                    FilledButton.icon(
                      key: const Key('recordTranslate'),
                      onPressed: () => Navigator.pop(context, 'go'),
                      icon: const Icon(Icons.translate),
                      label: const Text('ПЕРЕВЕСТИ'),
                    )
                  else ...[
                    OutlinedButton.icon(
                      key: const Key('recordText'),
                      onPressed: () => Navigator.pop(context, 'text'),
                      icon: const Icon(Icons.hearing),
                      label: const Text('В ТЕКСТ'),
                    ),
                    FilledButton.icon(
                      key: const Key('recordSave'),
                      onPressed: () => Navigator.pop(context, 'save'),
                      icon: const Icon(Icons.stop),
                      label: const Text('СОХРАНИТЬ'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NotePickerDialog extends StatefulWidget {
  final Vault vault;
  final String exclude;
  final bool Function(Node)? filter;
  final String hint;

  /// When set, typing a name that does not exist offers "Создать «…»":
  /// a note of this template (null = plain note) is made in [createIn].
  final bool allowCreate;
  final String? createTemplate;
  final NodeType createType;
  final String? createIn;

  /// Puts likely picks first (higher = earlier); they are marked "похоже".
  final int Function(Node)? rank;
  const NotePickerDialog({
    super.key,
    required this.vault,
    required this.exclude,
    this.filter,
    this.rank,
    this.hint = 'Найти заметку или папку',
    this.allowCreate = false,
    this.createTemplate,
    this.createType = NodeType.note,
    this.createIn,
  });
  @override
  State<NotePickerDialog> createState() => _NotePickerState();
}

class _NotePickerState extends State<NotePickerDialog> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list =
        (_q.trim().isEmpty ? widget.vault.allNotes() : widget.vault.search(_q))
            .where(
              (n) => n.id != widget.exclude && (widget.filter?.call(n) ?? true),
            )
            .toList();
    final rank = widget.rank;
    final scores = <String, int>{};
    if (rank != null) {
      for (final n in list) {
        scores[n.id] = rank(n);
      }
      // Stable: within the same score, search order / title order stays.
      final order = {for (var i = 0; i < list.length; i++) list[i].id: i};
      list.sort((a, b) {
        final c = scores[b.id]!.compareTo(scores[a.id]!);
        return c != 0 ? c : order[a.id]!.compareTo(order[b.id]!);
      });
    }
    if (list.length > 100) list.removeRange(100, list.length);
    final q = _q.trim();
    final exact = list.any(
      (n) => n.displayTitle.toLowerCase() == q.toLowerCase(),
    );
    return AlertDialog(
      title: TextField(
        key: const Key('pickerSearch'),
        autofocus: true,
        decoration: InputDecoration(hintText: widget.hint),
        onChanged: (v) => setState(() => _q = v),
      ),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        width: 340,
        height: 380,
        child: ListView(
          children: [
            if (widget.allowCreate && q.isNotEmpty && !exact)
              ListTile(
                key: const Key('pickerCreate'),
                leading: const Icon(Icons.add_circle, color: NColors.ok),
                title: Text('Создать «$q»'),
                subtitle: Text(
                  templateById(widget.createTemplate)?.name ??
                      (widget.createType == NodeType.person
                          ? 'Человек'
                          : 'Заметка'),
                ),
                onTap: () async {
                  final nav = Navigator.of(context);
                  final n = await widget.vault.createNode(
                    widget.createType,
                    widget.createIn,
                    title: q,
                    template: widget.createTemplate,
                  );
                  nav.pop(n);
                },
              ),
            for (final n in list)
              ListTile(
                leading: SizedBox(
                  width: 36,
                  child: ItemIcon(node: n, size: 30),
                ),
                title: Text(
                  n.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(pathLabel(widget.vault, n), maxLines: 1),
                trailing: (scores[n.id] ?? 0) >= 3
                    ? Icon(Icons.auto_awesome, size: 18, color: NColors.yellow)
                    : null,
                onTap: () => Navigator.pop(context, n),
              ),
          ],
        ),
      ),
    );
  }
}
