/// Photos lying in notes that are pages of a comic too: found by their looks
/// and, if the user says so, put into the bin.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/page_zip.dart';
import '../../data/phone_folder.dart' show sealed;
import '../../data/title_parts.dart';
import '../../data/variants.dart' show longSide, samePicture;
import '../../data/vault.dart';
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart'
    show EncryptedImage, formatSize, picturesInParts;
import '../widgets/media_gallery.dart' show trashMedia;
import '../widgets/media_grid.dart' show MediaItem;
import '../widgets/similar_media.dart' show looksSame, pictureHash;

/// [photo] of a note is the page [page] of a comic as well.
class PhotoTwin {
  final MediaItem photo;
  final Node comic;
  final int page;

  /// More points than the page has: worth keeping.
  final bool finer;
  const PhotoTwin(this.photo, this.comic, this.page, {this.finer = false});
}

/// Photos of plain notes: no covers, nothing hidden or behind a lock.
List<MediaItem> _photos(Vault v, Set<String> comics) {
  final off = {...v.hiddenMedia, ...v.media.hidden};
  return [
    for (final n in v.all)
      if (!n.isFolder &&
          !n.isTrashed &&
          !comics.contains(n.id) &&
          !v.isHidden(n) &&
          !v.isClosed(n))
        for (final a in n.attachments)
          if (a.kind == AttachmentKind.image &&
              a.hasBlob &&
              !off.contains(a.id) &&
              n.data['photoId'] != a.id &&
              !n.titleParts.any((p) => p.poster == a.id))
            (n, a),
  ];
}

/// Photos of the notes that are pages of [chapters] (a title and a chapter).
Future<List<PhotoTwin>> photoTwins(
  Vault v,
  List<(String, String)> chapters, {
  void Function(String line, double share)? progress,
  bool Function()? stopped,
}) async {
  bool stop() => v.isDisposed || (stopped?.call() ?? false);
  final comics = {for (final (n, _) in chapters) n};
  final photos = _photos(v, comics);
  if (photos.isEmpty) return const [];
  final bare = {
    for (final (_, a) in photos)
      if (!v.media.hashes.containsKey(a.id)) a.id,
  };
  // A photo and a page take about the same: the line goes evenly.
  final pages = chapters.fold(0, (a, x) {
    final n = v.get(x.$1);
    final c = n == null
        ? null
        : chaptersOf(n).where((c) => c.id == x.$2).firstOrNull;
    return a + (c?.pages ?? 0);
  });
  final first = bare.length / (bare.length + pages).clamp(1, 1 << 40);
  var done = 0;
  for (final id in bare) {
    if (stop()) return const [];
    int? h;
    try {
      h = await pictureHash(await v.readAttachment(id));
    } catch (_) {}
    // 0 marks a picture that could not be read: not asked again.
    v.media.hashes[id] = h ?? 0;
    if (++done % 50 == 0) await v.saveMedia();
    progress?.call(
      'Смотрю фото: $done из ${bare.length}',
      done / bare.length * first,
    );
  }
  if (bare.isNotEmpty) await v.saveMedia();
  final by = <String, List<MediaItem>>{};
  for (final it in photos) {
    (by[it.$2.id] ??= []).add(it);
  }
  final out = <PhotoTwin>[];
  for (final (at, (node, chapter)) in chapters.indexed) {
    final n = v.get(node);
    if (n == null) continue;
    final c = chaptersOf(n).where((c) => c.id == chapter).firstOrNull;
    if (c == null || c.away) continue;
    try {
      final z = await PageZip.open(sealed(v, c.att));
      for (final (i, e) in z.pages().indexed) {
        if (stop()) return const [];
        progress?.call(
          n.displayTitle,
          first + (1 - first) * (at + i / z.pages().length) / chapters.length,
        );
        final page = await z.read(e);
        final print = await pictureHash(page) ?? 0;
        if (print == 0) continue;
        for (final id in [...by.keys]) {
          final h = v.media.hashes[id] ?? 0;
          if (h == 0 || !looksSame(h, print)) continue;
          Uint8List own;
          try {
            own = await v.readAttachment(id);
            if (!await samePicture(own, page)) continue;
          } catch (_) {
            continue;
          }
          final finer = await longSide(own) > await longSide(page) * 1.05;
          for (final it in by.remove(id)!) {
            out.add(PhotoTwin(it, n, i + 1, finer: finer));
          }
        }
      }
    } catch (_) {
      // A chapter that does not open has nothing to compare.
    } finally {
      SealedSource.forget();
    }
  }
  return out;
}

/// Looks for them in the background and tells if there are any. [quiet]:
/// nobody asked, so nothing is said when there are none.
Future<void> lookForPhotoTwins(
  PlatformServices s,
  Vault v,
  List<(String, String)> chapters, {
  bool quiet = true,
}) async {
  if (v.isDisposed || chapters.isEmpty) return;
  if (quiet && _photos(v, {for (final (n, _) in chapters) n}).isEmpty) return;
  final work = BackgroundWork.instance;
  var stop = false;
  final task = work.start(
    s,
    'Те же фото в заметках',
    onStop: () => stop = true,
  );
  try {
    await work.turn(task);
    final found = await photoTwins(
      v,
      chapters,
      progress: (l, x) => work.update(task, line: l, progress: x),
      stopped: () => stop,
    );
    if (found.isEmpty) {
      work.finish(task, result: stop ? 'Остановлено' : 'Таких нет');
      if (quiet) work.dismiss(task);
      return;
    }
    final notes = {for (final t in found) t.photo.$1.displayTitle};
    task.actionLabel = 'ПОСМОТРЕТЬ';
    task.action = (c) => unawaited(
      Navigator.of(
        c,
      ).push(MaterialPageRoute<void>(builder: (_) => PhotoTwinsScreen(found))),
    );
    work.finish(
      task,
      result:
          'Найдено: ${found.length} · '
          '${notes.length == 1 ? '«${notes.single}»' : 'заметок: ${notes.length}'}',
    );
  } catch (e) {
    work.finish(task, result: 'Не удалось сверить: $e', failed: true);
  }
}

class PhotoTwinsScreen extends StatefulWidget {
  final List<PhotoTwin> found;
  const PhotoTwinsScreen(this.found, {super.key});

  @override
  State<PhotoTwinsScreen> createState() => _PhotoTwinsScreenState();
}

class _PhotoTwinsScreenState extends State<PhotoTwinsScreen> {
  late final Set<PhotoTwin> _on = {
    for (final t in widget.found)
      if (!t.finer && !_inText(t)) t,
  };
  bool _busy = false;

  bool _inText(PhotoTwin t) {
    final (n, a) = t.photo;
    return picturesInParts(n).contains(a.id) ||
        n.sections.any((s) => s.mediaIds.contains(a.id));
  }

  Future<void> _take() async {
    setState(() => _busy = true);
    final v = context.vault;
    final nav = Navigator.of(context);
    await trashMedia(v, [
      for (final t in _on)
        // Taken away since by hand.
        if (v.get(t.photo.$1.id) case final n?)
          if (n.attachments.any((a) => a.id == t.photo.$2.id)) (n, t.photo.$2),
    ]);
    if (nav.mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final by = <String, List<PhotoTwin>>{};
    for (final t in widget.found) {
      (by[t.photo.$1.id] ??= []).add(t);
    }
    final bytes = {for (final t in _on) t.photo.$2.id: t.photo.$2.size}.values
        .fold(0, (a, b) => a + b);
    return Scaffold(
      appBar: AppBar(title: const Text('Те же фото в заметках')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            sliver: SliverToBoxAdapter(
              child: Text(
                'Эти фото — ещё и страницы комикса. Отмеченные уйдут из '
                'заметок в корзину файлов, оттуда их можно вернуть. Комикс '
                'не изменится.',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
            ),
          ),
          for (final l in by.values) ...[
            SliverToBoxAdapter(child: _head(l)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 130,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.72,
                ),
                itemCount: l.length,
                itemBuilder: (_, i) => _tile(l[i]),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            key: const Key('twinsTake'),
            onPressed: _on.isEmpty || _busy ? null : _take,
            child: Text(
              _on.isEmpty
                  ? 'Ничего не отмечено'
                  : 'Убрать из заметок: ${_on.length} · ${formatSize(bytes)}',
            ),
          ),
        ),
      ),
    );
  }

  Widget _head(List<PhotoTwin> l) {
    final on = l.where(_on.contains).length;
    return CheckboxListTile(
      key: Key('twinsNote_${l.first.photo.$1.id}'),
      controlAffinity: ListTileControlAffinity.leading,
      tristate: true,
      value: on == 0
          ? false
          : on == l.length
          ? true
          : null,
      title: Text(
        l.first.photo.$1.displayTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text('$on из ${l.length}'),
      onChanged: (_) =>
          setState(() => on == l.length ? _on.removeAll(l) : _on.addAll(l)),
    );
  }

  Widget _tile(PhotoTwin t) {
    final on = _on.contains(t);
    final why = t.finer
        ? 'чётче страницы'
        : _inText(t)
        ? 'стоит в тексте'
        : null;
    return GestureDetector(
      key: Key('twin_${t.photo.$1.id}_${t.photo.$2.id}'),
      onTap: () => setState(() => on ? _on.remove(t) : _on.add(t)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            EncryptedImage(attachmentId: t.photo.$2.id, cacheWidth: 300),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: Colors.black54,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    ['стр. ${t.page}', ?why].join(' · '),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: Icon(
                on ? Icons.check_circle : Icons.circle_outlined,
                color: on ? context.accent : Colors.white,
                shadows: const [Shadow(blurRadius: 4)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
