import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/day_log.dart' show isSecret;
import '../data/models.dart';
import '../data/variants.dart' show samePicture;
import '../data/vault.dart';
import '../services/background_work.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'compare/compare_screen.dart' show compareMedia;
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show EncryptedImage, formatSize;
import 'widgets/media_grid.dart' show MediaItem;
import 'widgets/note_media.dart' show openAnyMedia;
import 'widgets/similar_media.dart';

/// A photo just added and one that was here before it.
class AlikeAdded {
  final MediaItem fresh, had;

  /// The same picture, perhaps of another size; otherwise a variant of it.
  final bool copy;
  const AlikeAdded(this.fresh, this.had, {required this.copy});
}

/// Which of the photos [added] to [n] are like those that were here before.
/// What lies behind a password is not looked at and not told of.
Future<List<AlikeAdded>> alikeAdded(
  Vault v,
  Node n,
  Set<String> added, {
  void Function(int left)? progress,
  Future<void> Function()? turn,
  bool Function()? stopped,
}) async {
  bool stop() => v.isDisposed || (stopped?.call() ?? false);
  if (added.isEmpty || isSecret(v, n)) return const [];
  final all = [
    for (final it in allFiles(v))
      if (it.$2.kind == AttachmentKind.image && !isSecret(v, it.$1)) it,
  ];
  final missing = [
    for (final it in all)
      if (!v.media.hashes.containsKey(it.$2.id)) it.$2.id,
  ];
  for (final (i, id) in missing.indexed) {
    if (i % 20 == 0) await turn?.call();
    if (stop()) break;
    progress?.call(missing.length - i);
    int? h;
    try {
      h = await pictureHash(await v.readAttachment(id));
    } catch (_) {}
    if (v.isDisposed) return const [];
    // 0 marks a picture that could not be read: not asked again.
    v.media.hashes[id] = h ?? 0;
    if (i % 200 == 199) await v.saveMedia();
  }
  if (v.isDisposed) return const [];
  if (missing.isNotEmpty) await v.saveMedia();
  final before = [
    for (final it in all)
      if (!added.contains(it.$2.id))
        if (v.media.hashes[it.$2.id] case final h? when h != 0) (h, it),
  ];
  final out = <AlikeAdded>[];
  for (final it in all) {
    if (!added.contains(it.$2.id)) continue;
    final h = v.media.hashes[it.$2.id] ?? 0;
    if (h == 0) continue;
    final near = [
      for (final (o, x) in before)
        if (looksSame(o, h)) x,
    ];
    if (near.isEmpty) continue;
    if (stop()) break;
    // The copy itself before its variants; of a hundred a few are enough.
    AlikeAdded? best;
    try {
      final bytes = await v.readAttachment(it.$2.id);
      final look = await CloseLook.of(bytes);
      for (final x in near.take(12)) {
        final b = await v.readAttachment(x.$2.id);
        final l = await CloseLook.of(b);
        if (look == null || l == null) continue;
        if (look.sameAs(l) && await samePicture(bytes, b)) {
          best = AlikeAdded(it, x, copy: true);
          break;
        }
      }
    } catch (_) {
      if (v.isDisposed) return const [];
    }
    out.add(best ?? AlikeAdded(it, near.first, copy: false));
  }
  return out;
}

/// Looks for them after photos were added and says how many there are, with
/// a button to see them; silent when there are none.
Future<void> sayAlikeAdded(
  Vault v,
  PlatformServices s,
  Node n,
  Iterable<Attachment> list,
) async {
  final added = {
    for (final a in list)
      if (a.kind == AttachmentKind.image) a.id,
  };
  if (added.isEmpty || v.isDisposed) return;
  final work = BackgroundWork.instance;
  WorkTask? t;
  var stop = false;
  List<AlikeAdded> found = const [];
  try {
    found = await alikeAdded(
      v,
      n,
      added,
      stopped: () => stop,
      turn: () async {
        if (t case final t?) await work.turn(t);
      },
      progress: (left) {
        // Once, for the photos that were here before this was made.
        if (left > 150) {
          t ??= work.start(
            s,
            'Сверяю новые фото с вашими',
            onStop: () => stop = true,
          );
        }
        if (t case final t?) work.update(t, line: 'Осталось: $left');
      },
    );
  } catch (_) {
    // Only a hint.
  }
  if (t case final t?) {
    work.finish(t);
    work.dismiss(t);
  }
  if (found.isEmpty || v.isDisposed) return;
  final copies = found.where((x) => x.copy).length;
  work.tell(
    'Похожих на уже имеющиеся: ${found.length}',
    copies == 0 ? 'Это другие варианты' : 'Из них та же картинка: $copies',
    label: 'ПОСМОТРЕТЬ',
    action: (c) => unawaited(
      Navigator.of(
        c,
      ).push(MaterialPageRoute<void>(builder: (_) => AlikeAddedScreen(found))),
    ),
  );
}

class AlikeAddedScreen extends StatefulWidget {
  final List<AlikeAdded> found;
  const AlikeAddedScreen(this.found, {super.key});
  @override
  State<AlikeAddedScreen> createState() => _AlikeAddedScreenState();
}

class _AlikeAddedScreenState extends State<AlikeAddedScreen> {
  late final _left = [...widget.found];

  Future<void> _drop(List<AlikeAdded> l) async {
    final v = context.vault;
    for (final x in l) {
      final n = v.get(x.fresh.$1.id);
      if (n != null) await v.trashAttachment(n, x.fresh.$2.id);
    }
    if (!mounted) return;
    setState(() => _left.removeWhere(l.contains));
    showSnack(
      context,
      l.length == 1
          ? 'Новое — в корзине файлов'
          : 'В корзине файлов: ${l.length}',
    );
  }

  /// New variants go to where the ones before them are.
  Future<void> _together(List<AlikeAdded> l) async {
    final v = context.vault;
    final done = <(Node from, Node to, AlikeAdded x, bool had)>[];
    for (final x in l) {
      final from = v.get(x.fresh.$1.id), to = v.get(x.had.$1.id);
      if (from == null || to == null || from.id == to.id) continue;
      final id = x.fresh.$2.id;
      final had = to.attachments.any((a) => a.id == id);
      await v.moveAttachments(from, to, {id});
      done.add((from, to, x, had));
    }
    if (!mounted) return;
    setState(() => _left.removeWhere(l.contains));
    Toasts.instance.show(
      'Положено к прежним: ${done.length}',
      action: ToastAction('ОТМЕНИТЬ', () async {
        for (final (from, to, x, had) in done.reversed) {
          if (v.isDisposed) return;
          if (had) {
            await v.shareAttachmentTo(from, x.fresh.$2);
          } else {
            await v.moveAttachments(to, from, {x.fresh.$2.id});
          }
        }
        if (mounted) setState(() => _left.addAll([for (final d in done) d.$3]));
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copies = [
      for (final x in _left)
        if (x.copy) x,
    ];
    final variants = [
      for (final x in _left)
        if (!x.copy && x.fresh.$1.id != x.had.$1.id) x,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Похожие на имеющиеся')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              _left.isEmpty
                  ? 'Всё разобрано'
                  : 'Слева только что добавленное, справа то, что уже было. '
                        'Само ничего не удаляется',
              style: TextStyle(color: NColors.textDim),
            ),
          ),
          if (copies.length > 1)
            ListTile(
              key: const Key('alikeDropAll'),
              leading: const Icon(Icons.delete_sweep_outlined),
              title: Text('Убрать новые, где картинка та же: ${copies.length}'),
              subtitle: const Text('Другие варианты рисунка останутся'),
              onTap: () => _drop(copies),
            ),
          if (variants.length > 1)
            ListTile(
              key: const Key('alikeTogether'),
              leading: const Icon(Icons.drive_file_move_outlined),
              title: Text('Варианты — к прежним: ${variants.length}'),
              subtitle: const Text(
                'Каждый перейдёт в ту заметку, где лежит похожий на него',
              ),
              onTap: () => _together(variants),
            ),
          for (final x in _left)
            Padding(
              key: Key('alike_${x.fresh.$2.id}'),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final it in [x.fresh, x.had])
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                InkWell(
                                  onTap: () => openAnyMedia(context, [
                                    x.fresh,
                                    x.had,
                                  ], it),
                                  child: AspectRatio(
                                    aspectRatio: 1,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: EncryptedImage(
                                        attachmentId: it.$2.id,
                                        fit: BoxFit.cover,
                                        cacheWidth: 500,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${it.$1.displayTitle} · '
                                  '${formatSize(it.$2.size)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: NColors.textDim,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, top: 2),
                    child: Text(
                      x.copy ? 'Та же картинка' : 'Другой вариант',
                      style: TextStyle(color: context.accent),
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => compareMedia(context, x.fresh, x.had),
                        child: const Text('СРАВНИТЬ'),
                      ),
                      if (variants.contains(x))
                        TextButton(
                          key: Key('alikeMove_${x.fresh.$2.id}'),
                          onPressed: () => _together([x]),
                          child: const Text('К ПРЕЖНЕМУ'),
                        ),
                      TextButton(
                        key: Key('alikeDrop_${x.fresh.$2.id}'),
                        onPressed: () => _drop([x]),
                        child: const Text('УБРАТЬ НОВОЕ'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
