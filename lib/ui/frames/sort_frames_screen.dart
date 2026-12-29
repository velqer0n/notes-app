/// «Разложить по вариациям»: looks which photos are one drawing with a
/// detail changed, shows what came out, and saves it when agreed.
library;

import 'dart:async';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import '../../data/media_library.dart' show PictureFrame;
import '../../data/models.dart';
import '../../data/variants.dart';
import '../../data/vault.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show EncryptedImage;
import '../widgets/media_grid.dart' show MediaItem;
import '../widgets/toasts.dart';
import 'frames.dart';

/// True when something was saved.
Future<bool> sortFrames(BuildContext context, List<MediaItem> items) async =>
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => SortFramesScreen(items: items)),
    ) ??
    false;

class SortFramesScreen extends StatefulWidget {
  final List<MediaItem> items;
  const SortFramesScreen({super.key, required this.items});

  @override
  State<SortFramesScreen> createState() => _SortFramesScreenState();
}

/// A drawing as it is proposed.
class _Row {
  final List<MediaItem> items;

  /// Taken out by hand.
  final off = <String>{};

  /// Of the same story as the row above.
  bool linked = false;
  final String? scene;

  /// It was here before and nothing came to it.
  final bool old;
  _Row(this.items, {this.scene, this.old = false});

  List<String> get on => [
    for (final it in items)
      if (!off.contains(it.$2.id)) it.$2.id,
  ];
}

class _SortFramesScreenState extends State<SortFramesScreen> {
  late final Vault _vault = context.vault;
  late final _photos = [
    for (final it in widget.items)
      if (it.$2.kind == AttachmentKind.image && it.$2.hasBlob) it,
  ];
  int _done = 0;
  bool _started = false, _comparing = false;
  int _bad = 0, _single = 0;
  List<_Row>? _rows;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_work());
  }

  Future<void> _work() async {
    final m = _vault.media;
    final looks = <FrameLook?>[];
    for (final it in _photos) {
      if (!mounted) return;
      FrameLook? l;
      try {
        l = await FrameLook.of(await _vault.readAttachment(it.$2.id));
      } catch (_) {
        // Spoiled: it stays by itself.
      }
      if (l == null) _bad++;
      looks.add(l);
      if (mounted) setState(() => _done++);
    }
    if (!mounted) return;
    setState(() => _comparing = true);
    final at = {for (final (i, it) in _photos.indexed) it.$2.id: i};
    final known = [
      for (final f in m.frames)
        if ([for (final x in f.files) ?at[x]] case final l when l.isNotEmpty) l,
    ];
    final alone = {for (final x in m.alone) ?at[x]};
    final (:frames, :stories) = await _compare(looks, known, alone, [
      for (final f in m.frames)
        if (f.files.any(at.containsKey)) f.scene,
    ]);
    if (!mounted) return;
    final rows = <_Row>[];
    for (final story in stories) {
      var first = true;
      for (final n in story) {
        final f = frames[n];
        final was = m.frameOf(_photos[f.first].$2.id);
        if (f.length < 2 && story.length < 2 && was == null) {
          _single++;
          continue;
        }
        rows.add(
          _Row(
            [for (final i in f) _photos[i]],
            scene: was?.scene,
            old: n < known.length && known[n].length == f.length,
          )..linked = !first,
        );
        first = false;
      }
    }
    setState(() => _rows = rows);
  }

  /// Away from the screen's thread: thousands of pairs. `stories`: frames
  /// that belong together, all of them as they stand in the album.
  static Future<({List<List<int>> frames, List<List<int>> stories})> _compare(
    List<FrameLook?> looks,
    List<List<int>> known,
    Set<int> alone,
    List<String?> scenes,
  ) => Isolate.run(() {
    final (:frames, :links) = framesOf(looks, known: known, alone: alone);
    final to = [for (var i = 0; i < frames.length; i++) i];
    int root(int i) {
      while (to[i] != i) {
        i = to[i];
      }
      return i;
    }

    void join(int a, int b) {
      // Two put apart by hand stay so.
      if (a < known.length && b < known.length && scenes[a] != scenes[b]) {
        return;
      }
      to[root(a)] = root(b);
    }

    for (var a = 0; a < known.length; a++) {
      for (var b = 0; b < a; b++) {
        if (scenes[a] != null && scenes[a] == scenes[b]) join(a, b);
      }
    }
    links.forEach(join);
    // Drawings standing side by side, of the same colours: one story.
    final many = [
      for (var i = 0; i < frames.length; i++)
        if (frames[i].length > 1) i,
    ]..sort((a, b) => frames[a].first.compareTo(frames[b].first));
    for (final story in pagesOf(looks, frames, alone)) {
      for (final n in story.skip(1)) {
        join(n, story.first);
      }
    }
    for (var i = 1; i < many.length; i++) {
      final a = many[i - 1], b = many[i];
      if (a < known.length && b < known.length) continue;
      final p = looks[frames[a].last], q = looks[frames[b].first];
      if (p != null && q != null && coloursAlike(p, q) >= sameScene) {
        join(b, a);
      }
    }
    final order = [for (var i = 0; i < frames.length; i++) i]
      ..sort((a, b) {
        // What is in order already keeps it.
        final p = a < known.length, q = b < known.length;
        if (p && q && scenes[a] != null && scenes[a] == scenes[b]) return a - b;
        return frames[a].first.compareTo(frames[b].first);
      });
    final stories = <int, List<int>>{};
    for (final i in order) {
      (stories[root(i)] ??= []).add(i);
    }
    return (frames: frames, stories: [...stories.values]);
  });

  Future<void> _save() async {
    final m = _vault.media;
    final rows = _rows!;
    final apart = [for (final r in rows) ...r.off];
    m.partFrame(apart);
    final names = <String>{};
    String? scene;
    for (final (i, r) in rows.indexed) {
      final on = r.on;
      if (on.length > 1) {
        // Those of the drawing that are not in this album stay with it.
        final f = m.frameOf(on.first);
        m.joinFrame({...?f?.files, ...on}.toList());
      }
      final next = i + 1 < rows.length && rows[i + 1].linked;
      if (!r.linked) scene = null;
      if (r.linked || next) {
        scene ??= r.scene ?? (next ? rows[i + 1].scene : null);
        if (scene == null) {
          scene = newId();
          final name = freeScene(m, names);
          names.add(name);
          m.scenes[scene] = name;
        }
        final id = scene, name = m.scenes[id];
        m.putInScene(on, id);
        if (name != null) m.scenes[id] = name;
      }
    }
    // In the order shown here.
    for (final s in m.scenes.keys) {
      final l = <PictureFrame>{
        for (final r in rows)
          if (r.on.isNotEmpty)
            if (m.frameOf(r.on.first) case final f? when f.scene == s) f,
      };
      m.orderScene([...l, ...m.ofScene(s).where((f) => !l.contains(f))]);
    }
    await _vault.saveMedia();
    if (!mounted) return;
    Toasts.instance.show(
      'Разложено. Поменять: удержите фото → «Вариации и группы»',
    );
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: const Text('По вариациям')),
      body: rows == null
          ? _busy()
          : rows.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Вариаций одного кадра здесь не нашлось',
                  key: Key('framesNone'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: ListView.builder(
                    key: const Key('framesFound'),
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: rows.length + 1,
                    itemBuilder: (_, i) =>
                        i == 0 ? _head(rows) : _row(rows, i - 1),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const Key('framesSave'),
                        onPressed: () => unawaited(_save()),
                        child: const Text('Разложить так'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _busy() => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            value: _comparing || _photos.isEmpty
                ? null
                : _done / _photos.length,
          ),
          const SizedBox(height: 12),
          Text(
            _comparing
                ? 'Сравниваю кадры между собой…'
                : 'Смотрю фото: $_done из ${_photos.length}',
            style: TextStyle(color: NColors.textDim),
          ),
        ],
      ),
    ),
  );

  Widget _head(List<_Row> rows) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            'Кадров с вариациями: '
                '${rows.where((r) => r.items.length > 1).length}',
            if (rows.where((r) => r.linked).isNotEmpty)
              'сюжетов: ${[for (final (i, r) in rows.indexed)
                if (!r.linked && i + 1 < rows.length && rows[i + 1].linked) r].length}',
          ].join(', '),
          key: const Key('framesCount'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          [
            'Если фото не отсюда, нажмите на него: оно останется отдельно. '
                'Файлы не удаляются и не переносятся',
            if (_single > 0) 'Без вариаций, останутся как есть: $_single',
            if (_bad > 0) 'Не открылось: $_bad',
          ].join('. '),
          style: TextStyle(color: NColors.textDim, fontSize: 13),
        ),
      ],
    ),
  );

  Widget _row(List<_Row> rows, int i) {
    final r = rows[i];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (i > 0) ...[
          Divider(height: 18, color: NColors.textDim.withValues(alpha: 0.3)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  key: Key('frameLink_$i'),
                  label: const Text('Тот же сюжет, что выше'),
                  selected: r.linked,
                  onSelected: (x) => setState(() => r.linked = x),
                ),
                ActionChip(
                  key: Key('frameUp_$i'),
                  label: const Text('Тот же кадр'),
                  onPressed: () => setState(() {
                    final up = rows[i - 1];
                    final all = _Row([
                      ...up.items,
                      ...r.items,
                    ], scene: up.scene ?? r.scene);
                    all.off.addAll({...up.off, ...r.off});
                    all.linked = up.linked;
                    rows
                      ..removeAt(i)
                      ..[i - 1] = all;
                  }),
                ),
              ],
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Text(
            'Кадр ${i + 1}'
            '${r.items.length > 1 ? ' · ${variantsWord(r.on.length)}' : ''}'
            '${r.old ? ' · уже разложен' : ''}',
            key: Key('frameRow_$i'),
          ),
        ),
        if (!r.linked && i + 1 < rows.length && rows[i + 1].linked)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: Key('frameLoose_$i'),
              onPressed: () => setState(() {
                for (var k = i + 1; k < rows.length && rows[k].linked; k++) {
                  rows[k].linked = false;
                }
              }),
              child: const Text('Это не один сюжет: не собирать в группу'),
            ),
          ),
        SizedBox(
          height: 128,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: r.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, k) {
              final id = r.items[k].$2.id;
              final off = r.off.contains(id);
              return GestureDetector(
                key: Key('framePick_$id'),
                onTap: () =>
                    setState(() => off ? r.off.remove(id) : r.off.add(id)),
                child: SizedBox(
                  width: 112,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Opacity(
                          opacity: off ? 0.3 : 1,
                          child: EncryptedImage(
                            attachmentId: id,
                            cacheWidth: 320,
                          ),
                        ),
                      ),
                      if (off)
                        const Center(
                          child: Text(
                            'отдельно',
                            style: TextStyle(
                              color: Colors.white,
                              shadows: [Shadow(blurRadius: 6)],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
