import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/ages.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../services/age_check.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show ImageViewer;
import '../widgets/media_grid.dart';
import '../widgets/toasts.dart';
import '../widgets/video_view.dart' show VideoViewer;
import 'age_gate.dart';
import 'age_mark.dart';

Future<void> openUnsure(BuildContext context) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => const UnsureScreen()),
);

/// What the app could not tell for sure, in groups by what it looks like:
/// a tap or a slide of the finger picks, three buttons mark.
class UnsureScreen extends StatefulWidget {
  const UnsureScreen({super.key});

  @override
  State<UnsureScreen> createState() => _UnsureScreenState();
}

class _UnsureScreenState extends State<UnsureScreen> {
  final _sel = MediaSelection();

  @override
  void dispose() {
    _sel.dispose();
    super.dispose();
  }

  Future<void> _mark(List<Attachment> files, Age age) async {
    final v = context.vault;
    final was = {for (final a in files) a.id: ?v.media.ages[a.id]};
    await v.setAge(was.keys, age);
    _sel.clear();
    Toasts.instance.show(
      files.length == 1
          ? 'Метка: ${age.label}'
          : 'Метка ${age.label}: ${files.length}',
      action: ToastAction('ОТМЕНИТЬ', () {
        v.media.ages.addAll(was);
        unawaited(v.saveMedia());
      }),
    );
  }

  void _open(List<MediaItem> all, MediaItem it) {
    final l = [
      for (final x in all)
        if (x.$2.kind == it.$2.kind) x,
    ];
    final files = [for (final x in l) x.$2], notes = [for (final x in l) x.$1];
    unawaited(
      Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => ShowAnyAge(
            child: it.$2.kind == AttachmentKind.video
                ? VideoViewer(
                    node: it.$1,
                    videos: files,
                    owners: notes,
                    initial: l.indexOf(it),
                  )
                : ImageViewer(
                    node: it.$1,
                    images: files,
                    owners: notes,
                    initial: l.indexOf(it),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return ShowAnyAge(
      child: ListenableBuilder(
        listenable: Listenable.merge([v, _sel]),
        builder: (context, _) {
          final all = AgeCheck.of(v).unsure();
          Age of(Attachment a) => v.media.ages[a.id]!.age;
          final pictures = [
            for (final g in Age.values)
              for (final x in all)
                if (x.$2.kind != AttachmentKind.file && of(x.$2) == g) x,
          ];
          final chapters = [
            for (final x in all)
              if (x.$2.kind == AttachmentKind.file) x,
          ];
          final picked = _sel.of(pictures);
          return Scaffold(
            appBar: AppBar(
              title: Text(
                picked.isEmpty ? 'Не уверен' : 'Выбрано ${picked.length}',
              ),
              leading: picked.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: _sel.clear,
                    ),
              actions: [
                if (pictures.isNotEmpty)
                  IconButton(
                    key: const Key('unsureAll'),
                    tooltip: 'Выбрать все',
                    icon: const Icon(Icons.select_all),
                    onPressed: () =>
                        _sel.set([for (final x in pictures) x.$2], true),
                  ),
              ],
            ),
            body: all.isEmpty
                ? Center(
                    child: Text(
                      'Разбирать нечего',
                      style: TextStyle(color: NColors.textDim),
                    ),
                  )
                : MediaGrid(
                    items: pictures,
                    selection: _sel,
                    groupOf: (x) => switch (of(x.$2)) {
                      Age.ordinary => 'Похоже на обычное',
                      final a => 'Похоже на ${a.label}',
                    },
                    onOpen: (x) => _open(pictures, x),
                    header: [
                      if (pictures.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                          child: Text(
                            'Удержите фото и ведите пальцем, чтобы выбрать '
                            'сразу много. Нажатие открывает целиком.',
                            style: TextStyle(color: NColors.textDim),
                          ),
                        ),
                      for (final (n, a) in chapters)
                        _ChapterLine(
                          note: n,
                          file: a,
                          onMark: (x) => _mark([a], x),
                        ),
                    ],
                  ),
            bottomNavigationBar: picked.isEmpty
                ? null
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        spacing: 8,
                        children: [
                          for (final a in Age.values)
                            Expanded(
                              child: FilledButton.tonal(
                                key: Key('unsure_${a.name}'),
                                onPressed: () =>
                                    _mark([for (final x in picked) x.$2], a),
                                child: FittedBox(child: Text(a.label)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }
}

class _ChapterLine extends StatelessWidget {
  final Node note;
  final Attachment file;
  final void Function(Age) onMark;
  const _ChapterLine({
    required this.note,
    required this.file,
    required this.onMark,
  });

  @override
  Widget build(BuildContext context) {
    final c = chaptersOf(note).where((c) => c.att == file.id).firstOrNull;
    return ListTile(
      key: Key('unsureChapter_${file.id}'),
      leading: const Icon(Icons.auto_stories),
      title: Text(note.displayTitle),
      subtitle: Text(c?.label ?? file.name),
      trailing: PopupMenuButton<Age>(
        icon: const Icon(Icons.label_outline),
        tooltip: 'Возраст',
        onSelected: onMark,
        itemBuilder: (_) => [
          for (final a in Age.values)
            PopupMenuItem(
              value: a,
              child: Row(
                spacing: 12,
                children: [Icon(ageIcon(a)), Text(a.label)],
              ),
            ),
        ],
      ),
    );
  }
}
