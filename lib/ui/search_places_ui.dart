import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/day_log.dart' show isSecret;
import '../data/search_places.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'widgets/item_icon.dart' show FolderGlyph;

/// The places [what] is searched in were remembered.
SearchPlaces keptPlaces(BuildContext context, String what) {
  final v = context.vault;
  return (v.log.places[what] ?? const SearchPlaces()).shown(v);
}

void keepPlaces(BuildContext context, String what, SearchPlaces p) {
  final v = context.vault;
  v.log.places = {...v.log.places, what: p};
  unawaited(v.saveLog());
}

/// Folders in the order they are searched. Null: closed without a change.
Future<SearchPlaces?> askPlaces(
  BuildContext context,
  SearchPlaces now, {
  String? start,
}) => showModalBottomSheet<SearchPlaces>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _Places(now, start),
);

class _Places extends StatefulWidget {
  final SearchPlaces now;
  final String? start;
  const _Places(this.now, this.start);
  @override
  State<_Places> createState() => _PlacesState();
}

class _PlacesState extends State<_Places> {
  late final _folders = [...widget.now.folders];
  late bool _rest = widget.now.rest;

  Future<void> _add() async {
    final v = context.vault;
    final r = await pickFolder(
      context,
      v,
      title: 'В какой папке искать?',
      start: widget.start,
      okLabel: 'ЗДЕСЬ',
      puts: false,
    );
    if (r == null || !mounted) return;
    final f = v.get(r.$2);
    if (f == null) {
      return showSnack(context, 'Для поиска везде папки не нужны');
    }
    if (isSecret(v, f)) {
      return showSnack(context, 'В папках с паролем не ищу');
    }
    if (!_folders.contains(f.id)) setState(() => _folders.add(f.id));
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: const Text('Где искать'),
              subtitle: Text(
                _folders.isEmpty
                    ? 'Сейчас везде сразу. Добавьте папки — буду искать в '
                          'них по порядку'
                    : 'По порядку сверху вниз. Порядок меняется '
                          'перетаскиванием',
              ),
            ),
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorderItem: (a, b) =>
                  setState(() => _folders.insert(b, _folders.removeAt(a))),
              children: [
                for (final (i, id) in _folders.indexed)
                  ListTile(
                    key: Key('place_$id'),
                    leading: FolderGlyph(
                      size: 26,
                      color: Color(
                        v.get(id)?.color ?? NColors.yellow.toARGB32(),
                      ),
                    ),
                    title: Text('${i + 1}. ${v.get(id)?.displayTitle ?? ''}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: Key('placeDrop_$id'),
                          tooltip: 'Убрать',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() => _folders.remove(id)),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(12),
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            ListTile(
              key: const Key('placeAdd'),
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('Добавить папку'),
              onTap: _add,
            ),
            if (_folders.isNotEmpty)
              SwitchListTile(
                key: const Key('placeRest'),
                title: const Text('Потом во всём остальном'),
                value: _rest,
                onChanged: (x) => setState(() => _rest = x),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  if (_folders.isNotEmpty)
                    TextButton(
                      key: const Key('placeAll'),
                      onPressed: () =>
                          Navigator.pop(context, const SearchPlaces()),
                      child: const Text('ВЕЗДЕ'),
                    ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('placeOk'),
                    onPressed: () => Navigator.pop(
                      context,
                      _folders.isEmpty
                          ? const SearchPlaces()
                          : SearchPlaces([..._folders], _rest),
                    ),
                    child: const Text('ИСКАТЬ ТАК'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
