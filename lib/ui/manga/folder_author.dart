/// «Автор всему внутри»: a folder is named after an author, all in it is
/// theirs.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/author_of.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// Asks for the author of all in [ids] (notes and folders). True = given.
Future<bool> giveAuthorTo(BuildContext context, List<String> ids) async {
  final v = context.vault;
  final notes = authoredIn(v, ids);
  final first = v.get(ids.first);
  final folder = ids.length == 1 && first != null && first.isFolder
      ? first
      : null;
  final said = await showModalBottomSheet<(String, bool, bool)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _Ask(notes, folder),
  );
  if (said == null) return false;
  final (author, replace, later) = said;
  final had = folder?.data['author'];
  final was = await giveAuthor(v, [
    for (final n in notes)
      if (replace || n.str('author').trim().isEmpty) n,
  ], author);
  Future<void> folderAuthor(Object? x) async {
    if (folder == null || folder.data['author'] == x) return;
    x == null ? folder.data.remove('author') : folder.data['author'] = x;
    await v.save(folder, touch: false);
  }

  await folderAuthor(later ? author : null);
  Toasts.instance.show(
    was.isEmpty
        ? (later ? 'Новое здесь будет с автором «$author»' : 'Менять нечего')
        : 'Автор «$author»: ${was.length}',
    action: was.isEmpty
        ? null
        : ToastAction('ОТМЕНИТЬ', () {
            unawaited(putAuthorsBack(v, was));
            unawaited(folderAuthor(had));
          }),
  );
  return true;
}

class _Ask extends StatefulWidget {
  final List<Node> notes;
  final Node? folder;
  const _Ask(this.notes, this.folder);

  @override
  State<_Ask> createState() => _AskState();
}

class _AskState extends State<_Ask> {
  late final _name = TextEditingController(
    text: switch (widget.folder) {
      final f? when f.str('author').isNotEmpty => f.str('author'),
      final f? => f.title.trim(),
      _ => '',
    },
  );
  var _replace = false;
  var _later = true;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    int of(AuthoredKind k) =>
        widget.notes.where((n) => authoredKind(n) == k).length;
    final others = [
      for (final n in widget.notes)
        if (n.str('author').trim() case final a when a.isNotEmpty && a != name)
          n,
    ];
    final dim = TextStyle(color: NColors.textDim, fontSize: 12);
    final counts = [
      if (of(AuthoredKind.comic) case final n when n > 0) 'комиксы и книги: $n',
      if (of(AuthoredKind.photos) case final n when n > 0) 'заметки с фото: $n',
      if (of(AuthoredKind.story) case final n when n > 0) 'рассказы: $n',
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.folder == null
                    ? 'Автор выбранному'
                    : 'Автор всему внутри',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                counts.isEmpty
                    ? 'Комиксов, рассказов и заметок с фото здесь пока нет'
                    : 'Здесь ${counts.join(', ')}',
                key: const Key('authorCounts'),
                style: dim,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('authorName'),
                controller: _name,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Автор'),
              ),
              if (others.isNotEmpty)
                CheckboxListTile(
                  key: const Key('authorReplace'),
                  contentPadding: EdgeInsets.zero,
                  value: _replace,
                  title: Text('Заменить другого автора: ${others.length}'),
                  subtitle: Text(
                    [
                      for (final n in others.take(3))
                        '${n.displayTitle} — ${n.str('author')}',
                      if (others.length > 3) 'и ещё ${others.length - 3}',
                    ].join('\n'),
                    style: dim,
                  ),
                  onChanged: (x) => setState(() => _replace = x ?? false),
                ),
              if (widget.folder != null)
                CheckboxListTile(
                  key: const Key('authorLater'),
                  contentPadding: EdgeInsets.zero,
                  value: _later,
                  title: const Text('И комиксам, которые добавлю сюда потом'),
                  onChanged: (x) => setState(() => _later = x ?? false),
                ),
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('authorSave'),
                onPressed: name.isEmpty
                    ? null
                    : () => Navigator.pop(context, (name, _replace, _later)),
                child: const Text('Готово'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
