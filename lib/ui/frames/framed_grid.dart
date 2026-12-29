/// The grid of an album or a note, by drawings when [FrameTile]s are given.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../widgets/media_grid.dart';
import 'frame_viewer.dart';
import 'frames.dart';

bool hasFrames(MediaLibrary m, List<MediaItem> items) {
  if (m.frames.isEmpty) return false;
  final ids = {for (final f in m.frames) ...f.files};
  return items.any((it) => ids.contains(it.$2.id));
}

Widget framedGrid(
  BuildContext context,
  List<FrameTile>? tiles, {
  required List<MediaItem> items,
  required MediaSelection selection,
  String? Function(MediaItem it)? groupOf,
  List<Widget> header = const [],
  void Function(MediaItem it)? onOpen,
  Widget? empty,
  bool list = false,
}) {
  if (tiles == null) {
    return MediaGrid(
      items: items,
      selection: selection,
      groupOf: groupOf,
      header: header,
      onOpen: onOpen,
      empty: empty,
      list: list,
    );
  }
  final m = context.vault.media;
  final by = {for (final t in tiles) t.items.first.$2.id: t};
  final scenes = tiles.any((t) => t.scene != null);
  return MediaGrid(
    items: [for (final t in tiles) t.items.first],
    selection: selection,
    groupOf: scenes ? (it) => sceneHeading(m, by[it.$2.id]!, scenes) : null,
    header: [...header, FramesNote(tiles)],
    onOpen: (it) {
      if (it.$2.kind != AttachmentKind.image) {
        (onOpen ?? (x) => openMediaItem(context, items, x))(it);
        return;
      }
      unawaited(
        openFrames(context, [
          for (final t in tiles)
            if (t.items.first.$2.kind == AttachmentKind.image) t,
        ], by[it.$2.id]!),
      );
    },
    empty: empty,
    list: list,
    stacks: {
      for (final t in tiles)
        if (t.items.length > 1)
          t.items.first.$2.id: [for (final it in t.items) it.$2],
    },
  );
}
