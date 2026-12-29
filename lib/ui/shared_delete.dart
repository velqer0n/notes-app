/// Files standing in several notes are not deleted without a word: one
/// question for all of them, with the notes that show them too.
library;

import 'package:material_ui/material_ui.dart';

import '../core/natural_sort.dart';
import '../data/manga.dart';
import '../data/models.dart';
import '../data/story.dart' show manyWord;
import '../data/vault.dart';
import 'app_scope.dart';
import 'loved.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;
import 'widgets/media_grid.dart' show MediaItem;

/// What of the files about to go other notes show as well.
class SharedFiles {
  /// The files about to go, each once.
  final Map<String, Attachment> files;

  /// By file: the other notes with it. Notes in the trash and those behind a
  /// password are not told of.
  final Map<String, List<Node>> others;

  /// Those of [others] that are pages of a comic there: they stay.
  final Set<String> pages;

  /// Those that a note behind a password shows too: they stay there, and
  /// only that much is told.
  final Set<String> shut;
  const SharedFiles._(this.files, this.others, this.pages, this.shut);

  factory SharedFiles.of(Vault v, Iterable<MediaItem> items) {
    final files = <String, Attachment>{};
    final from = <(String, String)>{};
    for (final (n, a) in items) {
      if (!a.hasBlob) continue;
      files[a.id] = a;
      from.add((n.id, a.id));
    }
    final others = <String, List<Node>>{};
    final pages = <String>{};
    final shut = <String>{};
    if (files.isNotEmpty) {
      for (final n in v.all) {
        final here = [
          for (final a in n.attachments)
            if (files.containsKey(a.id) && !from.contains((n.id, a.id))) a.id,
        ];
        if (here.isEmpty || v.isHidden(n)) continue;
        if (v.isClosed(n)) {
          shut.addAll(here);
          continue;
        }
        final comic = {
          for (final c in chaptersOf(n)) ...[c.att, ...c.words.values],
        };
        for (final id in here) {
          (others[id] ??= []).add(n);
          if (comic.contains(id)) pages.add(id);
        }
      }
    }
    return SharedFiles._(files, others, pages, shut);
  }

  bool get isEmpty => others.isEmpty;

  /// The notes with how many of the files each shows, the most first.
  List<(Node, int)> get notes {
    final n = <String, (Node, int)>{};
    for (final l in others.values) {
      for (final x in l) {
        n[x.id] = (x, (n[x.id]?.$2 ?? 0) + 1);
      }
    }
    return n.values.toList()..sort(
      (a, b) => a.$2 != b.$2
          ? b.$2.compareTo(a.$2)
          : naturalCompare(a.$1.displayTitle, b.$1.displayTitle),
    );
  }

  /// Where else they are to be taken out of, to be gone everywhere.
  List<MediaItem> get rest => [
    for (final MapEntry(:key, :value) in others.entries)
      if (!pages.contains(key))
        for (final n in value) (n, files[key]!),
  ];

  int _bytes(bool Function(String id) which) => files.values
      .where((a) => !shut.contains(a.id) && which(a.id))
      .fold(0, (sum, a) => sum + a.size);

  /// What the trash gives back when emptied.
  int get bytesHere => _bytes((id) => !others.containsKey(id));
  int get bytesAll => _bytes((id) => !pages.contains(id));

  /// «Видео: 40 из 52 стоят и в других заметках».
  String get says {
    final kinds = {for (final id in others.keys) files[id]!.kind};
    final what = switch (kinds.length == 1 ? kinds.single : null) {
      AttachmentKind.image => 'фото',
      AttachmentKind.video => 'видео',
      AttachmentKind.audio => 'аудио',
      _ => manyWord(others.length, 'файл', 'файла', 'файлов'),
    };
    final n = notes.length;
    final where = '$n ${manyWord(n, 'заметке', 'заметках', 'заметках')}';
    if (files.length == 1) {
      final one = '${what[0].toUpperCase()}${what.substring(1)}';
      return '$one используется ещё в $where:';
    }
    return others.length == files.length
        ? 'Все выбранные файлы (${files.length}) используются ещё в $where:'
        : '${others.length} $what из ${files.length} '
              '${manyWord(others.length, 'используется', 'используются', 'используются')} '
              'ещё в $where:';
  }
}

enum DeleteFrom { here, single, everywhere }

/// Asks once about all of [shared]; null: nothing is to be deleted. [node]:
/// a note or folder itself goes, so its own files cannot stay.
Future<DeleteFrom?> askShared(
  BuildContext context,
  SharedFiles shared, {
  required String title,
  String? message,
  String here = 'Убрать только здесь',
  bool node = false,
  int loved = 0,
}) {
  final notes = shared.notes;
  final mixed = !node && shared.others.length < shared.files.length;
  final dim = TextStyle(color: NColors.textDim, fontSize: 13);
  String frees(int bytes) =>
      bytes == 0 ? 'Место не освободится' : 'Освободится ${formatSize(bytes)}';
  return showDialog<DeleteFrom>(
    context: context,
    builder: (c) {
      Widget choice(String key, String name, String about, DeleteFrom r) =>
          ListTile(
            key: Key(key),
            contentPadding: EdgeInsets.zero,
            title: Text(
              name,
              style: TextStyle(
                color: r == DeleteFrom.everywhere ? NColors.danger : c.accent,
              ),
            ),
            subtitle: Text(about),
            onTap: () => Navigator.pop(c, r),
          );
      return AlertDialog(
        key: const Key('trashShared'),
        title: Text(title),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(shared.says),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(c).height * 0.22,
                  ),
                  child: ListView.builder(
                    key: const Key('sharedNotes'),
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: notes.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Text(
                        '• ${notes[i].$1.displayTitle}'
                        '${shared.files.length > 1 ? ' · ${notes[i].$2}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
                if (shared.shut.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Есть и там, где сейчас не показано: ${shared.shut.length}. '
                      'Там останется',
                      style: dim,
                    ),
                  ),
                if (loved > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.favorite,
                          size: 18,
                          color: NColors.danger,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('Среди удаляемого избранное: $loved'),
                        ),
                      ],
                    ),
                  ),
                if (message != null) ...[
                  const SizedBox(height: 8),
                  Text(message, style: dim),
                ],
                const Divider(),
                choice(
                  'trashOne',
                  here,
                  'В других заметках останутся. ${frees(shared.bytesHere)}',
                  DeleteFrom.here,
                ),
                if (mixed)
                  choice(
                    'trashSingle',
                    'Только те, которых больше нигде нет',
                    'Остальные не трогать. ${frees(shared.bytesHere)}',
                    DeleteFrom.single,
                  ),
                if (shared.rest.isNotEmpty)
                  choice(
                    'trashAll',
                    'Удалить отовсюду',
                    '${frees(shared.bytesAll)}'
                        '${shared.pages.isEmpty ? '' : '. Страницы комиксов в других заметках останутся'}',
                    DeleteFrom.everywhere,
                  ),
                Text(
                  'Место освобождается, когда очищена корзина',
                  style: dim.copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ОТМЕНА'),
          ),
        ],
      );
    },
  );
}

/// What is really to be deleted of [items] (and of other notes), after the
/// one question needed: about files shown elsewhere, else about favourites.
/// Null: thought better of it.
Future<List<MediaItem>?> askDelete(
  BuildContext context,
  List<MediaItem> items, {
  String? title,
  String? message,
  bool always = false,
  String here = 'Убрать только здесь',
}) async {
  final vault = context.vault;
  title ??= items.length == 1 ? 'Удалить?' : 'Удалить: ${items.length}?';
  final shared = SharedFiles.of(vault, items);
  if (shared.isEmpty) {
    return await confirmLoved(
          context,
          title,
          loved: lovedFiles(vault, items),
          message: message,
          always: always,
        )
        ? items
        : null;
  }
  final r = await askShared(
    context,
    shared,
    title: title,
    message: message,
    here: here,
    loved: lovedFiles(vault, [...items, ...shared.rest]).length,
  );
  return switch (r) {
    null => null,
    DeleteFrom.here => items,
    DeleteFrom.single => [
      for (final it in items)
        if (!shared.others.containsKey(it.$2.id)) it,
    ],
    DeleteFrom.everywhere => [...items, ...shared.rest],
  };
}
