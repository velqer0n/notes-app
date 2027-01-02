import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/folder_clean.dart';
import '../data/models.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart'
    show AudioTile, EncryptedImage, formatSize;
import 'widgets/note_media.dart' show iconOf;
import 'widgets/look_pages.dart';
import 'widgets/media_facts.dart';
import 'widgets/media_grid.dart';
import 'widgets/video_view.dart' show VideoStill;

/// What «Освободить место» takes away, one by one: the ticked go, the rest
/// stays. Nothing is thrown out from here.
class CleanPickScreen extends StatefulWidget {
  final String title;

  /// Asked again after a film was opened: it may have been loved there.
  final List<CleanFile> Function() list;

  /// The files that stay, by id; written to right away.
  final Set<String> keep;
  const CleanPickScreen({
    super.key,
    required this.title,
    required this.list,
    required this.keep,
  });

  @override
  State<CleanPickScreen> createState() => _CleanPickScreenState();
}

class _CleanPickScreenState extends State<CleanPickScreen> {
  final _sel = MediaSelection()..begin();
  late List<CleanFile> _all = widget.list();
  AttachmentKind? _kind;

  /// The heaviest first instead of note by note.
  bool _big = false;

  @override
  void initState() {
    super.initState();
    _sel
      ..set([
        for (final (_, a) in _all)
          if (!widget.keep.contains(a.id)) a,
      ], true)
      ..addListener(_changed);
  }

  @override
  void dispose() {
    _sel.dispose();
    super.dispose();
  }

  void _changed() {
    for (final (_, a) in _all) {
      _sel.has(a) ? widget.keep.remove(a.id) : widget.keep.add(a.id);
    }
    if (mounted) setState(() {});
  }

  List<CleanFile> get _shown {
    final l = [
      for (final f in _all)
        if (_kind == null || f.$2.kind == _kind) f,
    ];
    if (_big) l.sort((a, b) => b.$2.size.compareTo(a.$2.size));
    return l;
  }

  Widget? _player(CleanFile f) => switch (f.$2.kind) {
    AttachmentKind.image => null,
    AttachmentKind.video => Center(
      child: Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: VideoStill(attachment: f.$2),
          ),
          IconButton.filled(
            key: const Key('cleanPlay'),
            tooltip: 'Смотреть',
            iconSize: 44,
            icon: const Icon(Icons.play_arrow),
            onPressed: () => openMediaItem(context, [f], f),
          ),
        ],
      ),
    ),
    AttachmentKind.audio => Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: AudioTile(attachment: f.$2, from: f.$1.displayTitle),
      ),
    ),
    _ => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(iconOf(f.$2), size: 56, color: context.accent),
            const SizedBox(height: 12),
            Text(f.$2.name, textAlign: TextAlign.center),
            Text(
              formatSize(f.$2.size),
              style: TextStyle(color: NColors.textDim),
            ),
          ],
        ),
      ),
    ),
  };

  Future<void> _look(CleanFile at) async {
    final l = _shown;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => LookPages(
          count: l.length,
          from: l.indexOf(at),
          on: (i) => _sel.has(l[i].$2),
          tick: (i) async => _sel.toggle(l[i].$2),
          info: (i) => unawaited(showMediaFacts(context, [l[i]])),
          picture: (i) => EncryptedImage(
            attachmentId: l[i].$2.id,
            cacheWidth: 1600,
            fit: BoxFit.contain,
          ),
          player: (i) => _player(l[i]),
        ),
      ),
    );
    if (mounted) setState(() => _all = widget.list());
  }

  @override
  Widget build(BuildContext context) {
    final l = _shown;
    final go = [
      for (final f in _all)
        if (_sel.has(f.$2)) f,
    ];
    final stay = {
      for (final f in _all)
        if (!_sel.has(f.$2)) f.$2.id,
    }.length;
    final every = l.isNotEmpty && l.every((f) => _sel.has(f.$2));
    final kinds = {for (final f in _all) f.$2.kind};
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            key: const Key('cleanBig'),
            tooltip: _big ? 'По заметкам' : 'Сначала большие',
            isSelected: _big,
            icon: const Icon(Icons.sort),
            onPressed: () => setState(() => _big = !_big),
          ),
          IconButton(
            key: const Key('cleanEvery'),
            tooltip: every ? 'Снять все' : 'Отметить все',
            icon: Icon(every ? Icons.deselect : Icons.select_all),
            onPressed: () => _sel.set([for (final f in l) f.$2], !every),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Уйдёт ${go.length} · ${formatSize(cleanBytes(go))}\n'
                  'Останется $stay',
                  key: const Key('cleanSum'),
                ),
              ),
              FilledButton(
                key: const Key('cleanDone'),
                onPressed: () => Navigator.pop(context),
                child: const Text('ГОТОВО'),
              ),
            ],
          ),
        ),
      ),
      body: MediaGrid(
        items: l,
        selection: _sel,
        gaps: false,
        onLook: (f) => unawaited(_look(f)),
        groupOf: _big ? null : (f) => f.$1.displayTitle,
        header: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            child: Text(
              'С галочкой уйдёт, без галочки останется. Нажмите, чтобы снять, '
              'ведите пальцем, чтобы снять сразу несколько; значок в углу '
              'открывает крупно',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
          ),
          if (kinds.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final (k, name) in const [
                    (null, 'Всё'),
                    (AttachmentKind.image, 'Фото'),
                    (AttachmentKind.video, 'Видео'),
                    (AttachmentKind.audio, 'Звук'),
                    (AttachmentKind.file, 'Файлы'),
                  ])
                    if (k == null || kinds.contains(k))
                      ChoiceChip(
                        key: Key('cleanShow_${k?.name ?? 'all'}'),
                        label: Text(name),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k),
                      ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
