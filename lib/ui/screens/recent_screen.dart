import 'package:material_ui/material_ui.dart';

import '../../data/covers.dart' show coverOf;
import '../../data/day_log.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../manga/manga_reader.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart';
import '../widgets/item_tile.dart' show CoverIcon;
import '../widgets/note_media.dart';
import '../widgets/toasts.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/video_view.dart' show VideoStill;
import 'day_log_screen.dart';

Future<void> openRecent(BuildContext context, RecentShown r) async {
  if (r.chapter case final c?) return readManga(context, r.note, c);
  if (r.file case final f?) {
    return openAnyMedia(context, [(r.note, f)], (r.note, f));
  }
  return openNode(context, r.note);
}

/// What stands for it: the picture itself, the note's own, or a sign.
class RecentPicture extends StatelessWidget {
  final RecentShown it;
  final double size;
  const RecentPicture(this.it, {super.key, this.size = 48});

  @override
  Widget build(BuildContext context) {
    final f = it.file;
    // The same picture as in the folder.
    if (f == null && it.note.gallery.isEmpty) {
      final v = context.vault;
      if (coverOf(v, it.note) != null) {
        return SizedBox(
          width: size,
          height: size,
          child: Center(
            child: CoverIcon(node: it.note, vault: v, size: size),
          ),
        );
      }
    }
    final pic = f != null
        ? (f.kind == AttachmentKind.image ? f.id : null)
        : it.note.gallery.firstOrNull;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: size,
        height: size,
        color: NColors.panel,
        child: pic != null
            ? EncryptedImage(
                attachmentId: pic,
                fit: BoxFit.cover,
                cacheWidth: 200,
              )
            : f?.kind == AttachmentKind.video
            ? VideoStill(attachment: f!)
            : Icon(
                f != null ? iconOf(f) : Icons.description_outlined,
                color: NColors.textDim,
              ),
      ),
    );
  }
}

String recentTitle(RecentShown r) =>
    r.file?.name ?? r.chapter?.label ?? r.note.displayTitle;

/// «Недавнее»: the last notes, files and chapters opened.
class RecentScreen extends StatelessWidget {
  const RecentScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Недавнее'),
        actions: [
          IconButton(
            key: const Key('recentClear'),
            tooltip: 'Очистить список',
            icon: const Icon(Icons.playlist_remove),
            onPressed: () {
              if (v.log.recent.isEmpty) return;
              _put(v, [], 'Список очищен');
            },
          ),
        ],
      ),
      body: QuietBuilder(
        listenable: v,
        builder: (context, _) {
          final list = recentOf(v);
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'Здесь будет то, что вы открывали последним',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
            );
          }
          return ListView.builder(
            itemCount: list.length,
            itemBuilder: (_, i) => _row(context, v, list[i], i),
          );
        },
      ),
    );
  }

  /// Another list, with a way back; what was opened meanwhile stays.
  void _put(Vault v, List<RecentItem> list, String done) {
    final was = v.log.recent;
    void set(List<RecentItem> l) {
      v.log.recent = l;
      v.saveLog();
      v.notifyListeners();
    }

    set(list);
    Toasts.instance.show(
      done,
      action: ToastAction(
        'ВЕРНУТЬ',
        () => set([
          for (final x in v.log.recent)
            if (!was.contains(x)) x,
          ...was,
        ]),
      ),
    );
  }

  Widget _row(BuildContext context, Vault v, RecentShown r, int i) => ListTile(
    key: Key('recent_$i'),
    leading: RecentPicture(r),
    title: Text(recentTitle(r), maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      [
        if (r.file != null || r.chapter != null)
          r.note.displayTitle
        else
          pathLabel(v, r.note),
        '${dayWord(r.item.at, v.clock()).toLowerCase()} '
            '${clockWord(r.item.at)}',
      ].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: () => openRecent(context, r),
    trailing: IconButton(
      key: Key('recentDrop_$i'),
      tooltip: 'Убрать из списка',
      icon: Icon(Icons.close, size: 18, color: NColors.textDim),
      onPressed: () => _put(v, [
        for (final x in v.log.recent)
          if (x != r.item) x,
      ], 'Убрано из «Недавнего»'),
    ),
  );
}
