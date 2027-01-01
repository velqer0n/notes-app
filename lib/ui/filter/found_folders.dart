/// Folders are not rated and have no genres of their own: a filter finds
/// them by what lies inside.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/note_filter.dart';
import '../../data/vault.dart';
import '../navigation.dart';
import '../theme.dart';

typedef FoundFolder = ({Node folder, int count, double score});

/// Where [found] lie, the folder [but] aside; those with most first.
List<FoundFolder> foldersOf(Vault v, List<Node> found, {String? but}) {
  final by = <String, List<Node>>{};
  for (final n in found) {
    final id = n.parentId;
    if (id == null || id == but || n.isFolder || v.isBehindLock(n)) continue;
    (by[id] ??= []).add(n);
  }

  final out = <FoundFolder>[];
  for (final MapEntry(key: id, value: l) in by.entries) {
    final f = v.get(id);
    if (f == null || v.isHidden(f) || v.isClosed(f)) continue;
    final rated = [
      for (final n in l)
        if (n.rating > 0) n.rating,
    ];
    out.add((
      folder: f,
      count: l.length,
      score: rated.isEmpty ? 0 : rated.reduce((a, b) => a + b) / rated.length,
    ));
  }
  return out..sort((a, b) {
    final c = b.count - a.count;
    return c != 0 ? c : b.score.compareTo(a.score);
  });
}

/// Of the folders in [list], those with a note inside that fits both [ok]
/// and [filter].
List<Node> foldersWith(
  Vault v,
  List<Node> list,
  bool Function(Node n) ok,
  NoteFilter filter,
) => [
  for (final f in list)
    if (f.isFolder && !v.isClosed(f))
      if (v.notesUnder(f.id).where(ok).toList() case final l
          when FilterPool(v, l).found(filter).isNotEmpty)
        f,
];

/// The folders in a row over what is found.
class FoundFolders extends StatelessWidget {
  final List<FoundFolder> folders;
  const FoundFolders(this.folders, {super.key});

  static String said(FoundFolder f) => [
    f.folder.displayTitle,
    '${f.count}',
    if (f.score > 0)
      '★ ${f.score.toStringAsFixed(f.score % 1 == 0 ? 0 : 1).replaceAll('.', ',')}',
  ].join(' · ');

  @override
  Widget build(BuildContext context) => Padding(
    key: const Key('foundFolders'),
    padding: const EdgeInsets.only(top: 6),
    child: SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: math.min(folders.length, 60) + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, i) => i == 0
            ? Center(
                child: Text(
                  'В папках:',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              )
            : ActionChip(
                key: Key('foundFolder_${folders[i - 1].folder.id}'),
                avatar: Icon(Icons.folder, size: 18, color: context.accent),
                label: Text(said(folders[i - 1])),
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    unawaited(openNode(context, folders[i - 1].folder)),
              ),
      ),
    ),
  );
}
