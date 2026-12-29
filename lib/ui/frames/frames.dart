/// Variants of drawings in an album or a note: one tile for a drawing, with
/// how many variants it has; what can be done with the picked ones.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../../data/story.dart' show manyWord;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/media_grid.dart' show MediaItem;
import 'changes_screen.dart';

String variantsWord(int n) =>
    '$n ${manyWord(n, 'вариация', 'вариации', 'вариаций')}';

/// One drawing as it is shown: its variants that are here.
class FrameTile {
  final List<MediaItem> items;
  final String? scene;
  const FrameTile(this.items, this.scene);
}

/// [items] by drawings; those of one scene stand together, the scenes first.
List<FrameTile> frameTiles(MediaLibrary m, List<MediaItem> items) {
  final of = {
    for (final f in m.frames)
      for (final x in f.files) x: f,
  };
  final here = {for (final it in items) it.$2.id: it};
  final done = <PictureFrame>{};
  final all = <FrameTile>[
    for (final it in items)
      if (of[it.$2.id] case final f?) ...[
        if (done.add(f))
          FrameTile([for (final x in f.files) ?here[x]], f.scene),
      ] else
        FrameTile([it], null),
  ];
  final scenes = {for (final t in all) ?t.scene};
  // A story goes in its own order, however the album is sorted.
  final by = {
    for (final t in all)
      if (t.scene != null) of[t.items.first.$2.id]!: t,
  };
  return [
    for (final s in scenes)
      for (final f in m.frames)
        if (f.scene == s) ?by[f],
    for (final t in all)
      if (t.scene == null) t,
  ];
}

/// The heading over a tile, null when no scenes are made.
String? sceneHeading(MediaLibrary m, FrameTile t, bool any) => !any
    ? null
    : t.scene == null
    ? 'Без группы'
    : m.scenes[t.scene] ?? 'Группа';

bool canFrames(List<MediaItem> picked) =>
    picked.isNotEmpty &&
    picked.every((it) => it.$2.kind == AttachmentKind.image);

/// «Вариации и группы» of the picked photos; true when something was done.
Future<bool> framesMenu(BuildContext context, List<MediaItem> picked) async {
  final v = context.vault, m = v.media;
  final ids = [for (final it in picked) it.$2.id];
  final frames = {for (final x in ids) m.frameOf(x) ?? x};
  final many = [
    for (final f in frames)
      if (f is PictureFrame && f.files.length > 1) f,
  ];
  final inScene = frames.any((f) => f is PictureFrame && f.scene != null);
  final act = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) {
      Widget row(String id, IconData icon, String text, [String? sub]) =>
          ListTile(
            key: Key('frames_$id'),
            leading: Icon(icon),
            title: Text(text),
            subtitle: sub == null ? null : Text(sub),
            onTap: () => Navigator.pop(c, id),
          );
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text('Выбрано фото: ${ids.length}')),
              if (picked.length > 1)
                row(
                  'changes',
                  Icons.difference_outlined,
                  'Что изменилось',
                  'Покажет места, где картинки отличаются',
                ),
              if (picked.length > 1 && frames.length > 1)
                row(
                  'join',
                  Icons.filter_none,
                  'Это вариации одного кадра',
                  'Встанут одной картинкой с числом',
                ),
              if (many.isNotEmpty)
                row(
                  'part',
                  Icons.call_split,
                  'Это отдельные кадры',
                  'Выбранные выйдут из своих вариаций',
                ),
              row(
                'scene',
                Icons.auto_awesome_motion_outlined,
                'В группу…',
                'Кадры одного сюжета вместе под общим названием',
              ),
              if (inScene) ...[
                row('name', Icons.edit_outlined, 'Переименовать группу'),
                if (frames.length == 1) ...[
                  row('sooner', Icons.arrow_back, 'Раньше в группе'),
                  row('later', Icons.arrow_forward, 'Позже в группе'),
                ],
                row(
                  'turn',
                  Icons.swap_vert,
                  'Перевернуть порядок группы',
                  'Если страницы идут с конца',
                ),
                row('out', Icons.remove_circle_outline, 'Убрать из группы'),
              ],
            ],
          ),
        ),
      );
    },
  );
  if (act == null || !context.mounted) return false;
  switch (act) {
    case 'changes':
      await openChanges(context, picked, picked.length - 1);
      return false;
    case 'join':
      // The rest of a drawing comes along with the one picked.
      m.joinFrame([
        for (final f in frames)
          if (f is PictureFrame) ...f.files else f as String,
      ]);
    case 'part':
      m.partFrame(ids);
    case 'out':
      m.putInScene(ids, null);
    case 'turn':
      for (final s in {
        for (final f in frames.whereType<PictureFrame>()) ?f.scene,
      }) {
        m.orderScene(m.ofScene(s).reversed.toList());
      }
    case 'sooner' || 'later':
      final f = frames.single as PictureFrame;
      final l = m.ofScene(f.scene!), at = l.indexOf(f);
      final to = act == 'sooner' ? at - 1 : at + 1;
      if (to < 0 || to >= l.length) return false;
      m.orderScene(
        l
          ..removeAt(at)
          ..insert(to, f),
      );
    case 'name':
      final id = frames.whereType<PictureFrame>().map((f) => f.scene).nonNulls;
      final t = await promptText(
        context,
        'Название группы',
        initial: m.scenes[id.first] ?? '',
        required: true,
      );
      if (t == null || t.trim().isEmpty) return false;
      m.scenes[id.first] = t.trim();
    case 'scene':
      final s = await _pickScene(context, m, ids);
      if (s == null) return false;
      m.scenes[s.$1] = s.$2;
      m.putInScene(ids, s.$1);
  }
  await v.saveMedia();
  return true;
}

/// A scene there is, or a new one.
Future<(String, String)?> _pickScene(
  BuildContext context,
  MediaLibrary m,
  List<String> ids,
) async {
  if (m.scenes.isNotEmpty) {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(c).height * 0.7,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                key: const Key('sceneNew'),
                leading: Icon(Icons.add, color: c.accent),
                title: const Text('Новая группа'),
                onTap: () => Navigator.pop(c, ''),
              ),
              for (final e in m.scenes.entries)
                ListTile(
                  key: Key('scene_${e.value}'),
                  title: Text(e.value),
                  onTap: () => Navigator.pop(c, e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !context.mounted) return null;
    if (r.isNotEmpty) return (r, m.scenes[r]!);
  }
  final t = await promptText(
    context,
    'Название группы',
    initial: freeScene(m),
    required: true,
  );
  return t == null || t.trim().isEmpty ? null : (newId(), t.trim());
}

/// «Группа 3»: the first number not used yet.
String freeScene(MediaLibrary m, [Set<String> more = const {}]) {
  final had = {...m.scenes.values, ...more};
  for (var i = 1; ; i++) {
    if (!had.contains('Группа $i')) return 'Группа $i';
  }
}

/// How many variants stand behind a tile.
class FrameCount extends StatelessWidget {
  final int count;
  const FrameCount(this.count, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.65),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.filter_none, size: 11, color: Colors.white),
        const SizedBox(width: 4),
        Text(
          '$count',
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ],
    ),
  );
}

/// Under the header while the drawings are shown one by one.
class FramesNote extends StatelessWidget {
  final List<FrameTile> tiles;
  const FramesNote(this.tiles, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
    child: Text(
      'Кадров: ${tiles.length}. Число на картинке — сколько у неё вариаций. '
      'Внутри: вбок — следующий кадр, вверх и вниз — вариации',
      style: TextStyle(color: NColors.textDim, fontSize: 12),
    ),
  );
}
