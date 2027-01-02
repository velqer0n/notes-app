import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/parts.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'split_screen.dart' show partIcon;
import 'split_source.dart';
import '../widgets/picture_file.dart';

/// Ticks for what goes into a part of its own; null = left as it was.
Future<Set<int>?> pickInside(
  BuildContext context,
  SplitSource source,
  Set<int> ticked,
) => Navigator.push<Set<int>>(
  context,
  MaterialPageRoute(builder: (_) => PickInsideScreen(source, ticked)),
);

class PickInsideScreen extends StatefulWidget {
  final SplitSource source;
  final Set<int> ticked;
  const PickInsideScreen(this.source, this.ticked, {super.key});

  @override
  State<PickInsideScreen> createState() => _PickInsideScreenState();
}

class _PickInsideScreenState extends State<PickInsideScreen> {
  late final _on = {...widget.ticked};
  PartKind? _kind;
  final _closed = <String>{};

  /// Little pictures, one unlocked at a time; the last seen are kept.
  final _thumbs = <int, Future<Uint8List?>>{};
  Future<void> _line = Future.value();

  Future<Uint8List?> _thumb(PartItem i) {
    final was = _thumbs.remove(i.at);
    if (was != null) return _thumbs[i.at] = was;
    final f = _line.then((_) async {
      // Scrolled away before its turn came.
      if (!mounted || !_thumbs.containsKey(i.at)) return null;
      return widget.source.thumb(i);
    });
    _line = f.then((_) {}, onError: (_) {});
    _thumbs[i.at] = f;
    if (_thumbs.length > 60) _thumbs.remove(_thumbs.keys.first);
    return f;
  }

  List<PartItem> get _shown => [
    for (final i in widget.source.items)
      if (_kind == null || i.kind == _kind) i,
  ];

  void _set(Iterable<PartItem> l, bool on) => setState(() {
    for (final i in l) {
      on ? _on.add(i.at) : _on.remove(i.at);
    }
  });

  bool? _state(List<PartItem> l) {
    final n = l.where((i) => _on.contains(i.at)).length;
    return n == 0
        ? false
        : n == l.length
        ? true
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final groups = <String, List<PartItem>>{};
    for (final i in shown) {
      (groups[i.group] ??= []).add(i);
    }
    final rows = <(String, PartItem?)>[
      for (final g in groups.entries) ...[
        if (groups.length > 1) (g.key, null),
        if (!_closed.contains(g.key))
          for (final i in g.value) (g.key, i),
      ],
    ];
    final bytes = widget.source.items
        .where((i) => _on.contains(i.at))
        .fold(0, (a, i) => a + i.size);
    final all = _state(shown) ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(_on.isEmpty ? 'Что отдельно' : 'Отмечено: ${_on.length}'),
        actions: [
          IconButton(
            key: const Key('insideAll'),
            tooltip: all ? 'Снять все' : 'Отметить все',
            icon: Icon(all ? Icons.deselect : Icons.select_all),
            onPressed: () => _set(shown, !all),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: Row(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Все'),
                  selected: _kind == null,
                  onSelected: (_) => setState(() => _kind = null),
                ),
                for (final MapEntry(key: k, value: (n, _))
                    in widget.source.inside.entries)
                  if (k != PartKind.notes)
                    ChoiceChip(
                      key: Key('insideKind_${k.name}'),
                      label: Text('${k.label} $n'),
                      selected: _kind == k,
                      onSelected: (_) => setState(() => _kind = k),
                    ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (_, n) {
                final (g, i) = rows[n];
                return i == null ? _group(g, groups[g]!) : _file(i);
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: FilledButton(
            key: const Key('insideDone'),
            onPressed: () => Navigator.pop(context, _on),
            child: Text(
              _on.isEmpty ? 'Готово' : 'Готово · ${formatSize(bytes)}',
            ),
          ),
        ),
      ),
    );
  }

  Widget _group(String g, List<PartItem> l) {
    final shut = _closed.contains(g);
    final s = _state(l);
    return ListTile(
      key: Key('insideGroup_$g'),
      dense: true,
      leading: Icon(shut ? Icons.expand_more : Icons.expand_less),
      title: Text(
        g.isEmpty ? 'Без папки' : g,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          color: context.accent,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        '${l.length} · ${formatSize(l.fold(0, (a, i) => a + i.size))}',
      ),
      trailing: Checkbox(
        key: Key('insideGroupTick_$g'),
        tristate: true,
        value: s,
        onChanged: (_) => _set(l, s != true),
      ),
      onTap: () => setState(() => shut ? _closed.remove(g) : _closed.add(g)),
    );
  }

  Widget _file(PartItem i) {
    final on = _on.contains(i.at);
    final icon = Icon(partIcon(i.kind), color: NColors.textDim);
    final pic = i.kind == PartKind.photos || i.kind == PartKind.videos;
    return ListTile(
      key: Key('inside_${i.at}'),
      selected: on,
      leading: SizedBox.square(
        dimension: 52,
        child: !pic
            ? icon
            : FutureBuilder<Uint8List?>(
                future: _thumb(i),
                builder: (_, s) => s.data == null
                    ? icon
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: pictureOf(
                              s.data!,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => icon,
                            ),
                          ),
                          if (i.kind == PartKind.videos)
                            const Icon(
                              Icons.play_circle_outline,
                              color: Colors.white,
                            ),
                        ],
                      ),
              ),
      ),
      title: Text(
        p.posix.basename(i.name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(formatSize(i.size)),
      trailing: Checkbox(value: on, onChanged: (v) => _set([i], v ?? false)),
      onTap: () => _set([i], !on),
    );
  }
}
