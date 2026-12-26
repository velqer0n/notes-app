import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../data/story.dart';
import '../../services/read_aloud.dart';
import '../../services/voice_store.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/now_playing.dart' show aboveBar, typing;
import 'cast_screen.dart';
import 'voices_screen.dart';

/// Begins to read [node] aloud, or shows where to get the voices.
Future<bool> listen(
  BuildContext context,
  Node node, {
  Place? from,
  List<String> queue = const [],
}) async {
  final services = context.services;
  final vault = context.vault;
  final store = VoiceStore.instance;
  if (store.dir == null) await store.look(services);
  if (!store.ready) {
    if (!context.mounted) return false;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const VoicesScreen()),
    );
    if (!store.ready || !context.mounted) return false;
  }
  await ReadAloud.instance.start(
    services,
    vault,
    node,
    from: from,
    queue: queue,
  );
  return true;
}

/// Reads several stories one after another, from the first not read yet.
Future<void> listenInRow(BuildContext context, List<Node> stories) async {
  if (stories.isEmpty) return;
  var at = stories.indexWhere((n) {
    final read = readParts(n);
    return storyParts(n).any((s) => !s.isBlank && !read.contains(s.id));
  });
  if (at < 0) at = 0;
  await listen(
    context,
    stories[at],
    // All were read: from the very beginning.
    queue: [for (final n in stories.skip(at + 1)) n.id],
  );
}

String rateLabel(double r) =>
    '${r.toStringAsFixed(r * 10 % 1 == 0 ? 1 : 2).replaceAll('.', ',')}×';

/// The controls of the reading aloud, in the reader.
class SayBar extends StatelessWidget {
  final Node node;

  /// Back to the words that sound, when the page was turned away.
  final VoidCallback? onReturn;
  const SayBar({super.key, required this.node, this.onReturn});

  @override
  Widget build(BuildContext context) {
    final r = ReadAloud.instance;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) => Material(
        elevation: 3,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        r.error ??
                            (r.opening
                                ? 'Готовлю рассказ…'
                                : [
                                    r.speaker,
                                    if (r.waiting) 'готовлю голос…',
                                    if (r.sleepAtPart) 'до конца части',
                                    if (r.sleepAt case final t?)
                                      'ещё ${t.difference(DateTime.now()).inMinutes + 1} мин',
                                  ].join(' · ')),
                        key: const Key('sayWho'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: NColors.textDim),
                      ),
                    ),
                    if (onReturn != null)
                      GestureDetector(
                        key: const Key('sayReturn'),
                        onTap: onReturn,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Text(
                            'К читаемому',
                            style: TextStyle(
                              fontSize: 13,
                              color: context.accent,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    key: const Key('sayCast'),
                    tooltip: 'Голоса рассказа',
                    icon: const Icon(Icons.record_voice_over_outlined),
                    onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            CastScreen(nodeId: node.id, part: r.now?.partId),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('sayPrev'),
                    tooltip: 'Предыдущая фраза',
                    icon: const Icon(Icons.skip_previous),
                    onPressed: r.previous,
                  ),
                  IconButton(
                    key: const Key('sayToggle'),
                    tooltip: r.playing ? 'Пауза' : 'Слушать',
                    icon: r.opening || r.waiting
                        ? const SizedBox(
                            width: 30,
                            height: 30,
                            child: CircularProgressIndicator(strokeWidth: 3),
                          )
                        : Icon(
                            r.playing ? Icons.pause_circle : Icons.play_circle,
                            size: 34,
                            color: context.accent,
                          ),
                    onPressed: r.toggle,
                  ),
                  IconButton(
                    key: const Key('sayNext'),
                    tooltip: 'Следующая фраза',
                    icon: const Icon(Icons.skip_next),
                    onPressed: r.next,
                  ),
                  PopupMenuButton<double>(
                    key: const Key('sayRate'),
                    tooltip: 'Скорость',
                    initialValue: r.rate,
                    onSelected: (v) async {
                      final app = context.app;
                      await r.setRate(v);
                      final s = app.vault.settings;
                      await app.updateSettings(
                        s.copyWith(speech: {...s.speech, 'rate': v}),
                      );
                    },
                    itemBuilder: (_) => [
                      for (final v in const [
                        0.75,
                        0.9,
                        1.0,
                        1.1,
                        1.25,
                        1.5,
                        1.75,
                        2.0,
                      ])
                        PopupMenuItem(value: v, child: Text(rateLabel(v))),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(rateLabel(r.rate)),
                    ),
                  ),
                  PopupMenuButton<int>(
                    key: const Key('saySleep'),
                    tooltip: 'Таймер сна',
                    icon: Icon(
                      Icons.bedtime_outlined,
                      color: r.sleepOn ? context.accent : null,
                    ),
                    onSelected: (m) => switch (m) {
                      0 => r.cancelSleep(),
                      -1 => r.sleepAfterPart(),
                      _ => r.sleepIn(Duration(minutes: m)),
                    },
                    itemBuilder: (_) => [
                      for (final m in const [10, 20, 30, 60])
                        PopupMenuItem(value: m, child: Text('Через $m минут')),
                      const PopupMenuItem(
                        value: -1,
                        child: Text('В конце части'),
                      ),
                      if (r.sleepOn)
                        const PopupMenuItem(
                          value: 0,
                          child: Text('Выключить таймер'),
                        ),
                    ],
                  ),
                  IconButton(
                    key: const Key('sayStop'),
                    tooltip: 'Закончить',
                    icon: const Icon(Icons.close),
                    onPressed: () => unawaited(r.stop()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bar at the bottom of the other screens while a story is read aloud.
class ReadingBar extends StatelessWidget {
  final Widget child;
  final VoidCallback? onOpen;
  final bool private;
  const ReadingBar({
    super.key,
    required this.child,
    this.onOpen,
    this.private = false,
  });

  @override
  Widget build(BuildContext context) {
    final r = ReadAloud.instance;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        final hide = private || r.private;
        final show = r.active && !r.shown && !typing(context);
        return Column(
          children: [
            Expanded(
              child: aboveBar(context, bar: show, child: child),
            ),
            if (show)
              Material(
                key: const Key('readingBar'),
                color: NColors.panel,
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 52,
                    child: Row(
                      children: [
                        IconButton(
                          key: const Key('readingToggle'),
                          icon: Icon(
                            r.playing ? Icons.pause_circle : Icons.play_circle,
                            color: NColors.yellow,
                            size: 30,
                          ),
                          onPressed: r.toggle,
                        ),
                        Expanded(
                          child: GestureDetector(
                            key: const Key('readingOpen'),
                            behavior: HitTestBehavior.opaque,
                            onTap: hide ? null : onOpen,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  hide ? 'Чтение вслух' : r.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14),
                                ),
                                if (!hide)
                                  Text(
                                    r.error ??
                                        (r.opening
                                            ? 'Готовлю рассказ…'
                                            : [
                                                if (r.partLabel != r.title)
                                                  r.partLabel,
                                                if (r.queue.isNotEmpty)
                                                  'дальше ещё ${r.queue.length}',
                                              ].join(' · ')),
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
                        if (!hide && onOpen != null)
                          IconButton(
                            icon: const Icon(Icons.expand_less),
                            onPressed: onOpen,
                          ),
                        IconButton(
                          key: const Key('readingStop'),
                          icon: const Icon(Icons.close),
                          onPressed: () => unawaited(r.stop()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
