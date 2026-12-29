import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/background_work.dart';
import '../app_scope.dart';
import '../dialogs/poster_sources.dart';
import '../theme.dart';
import 'now_playing.dart' show aboveBar, typing;

/// The bar at the bottom while background work runs (or has just ended):
/// what it is, how far it got, «Стоп»; at the end how it went, «Повторить»
/// what did not come, ×. A tap opens the details with the journal.
class WorkBar extends StatelessWidget {
  final Widget child;

  /// Locked: no titles shown.
  final bool private;
  final NavigatorState? Function() navigator;
  const WorkBar({
    super.key,
    required this.child,
    required this.navigator,
    this.private = false,
  });

  @override
  Widget build(BuildContext context) {
    final w = BackgroundWork.instance;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) {
        final t =
            w.tasks.where((t) => t.running && !t.waiting).lastOrNull ??
            w.tasks.lastOrNull;
        // Under the keyboard it is not seen, only pushes the page up.
        final show = t != null && w.covered == 0 && !typing(context);
        return Column(
          children: [
            Expanded(
              child: aboveBar(context, bar: show, child: child),
            ),
            if (show) _bar(context, w, t),
          ],
        );
      },
    );
  }

  Widget _bar(BuildContext context, BackgroundWork w, WorkTask t) {
    final others = w.tasks.length - 1;
    final missed = t.retry.length;
    // Something did not come or was not done: never a green tick.
    final bad = missed > 0 || t.failed;
    final line = t.running ? t.line : (t.result ?? 'Готово');
    return Material(
      key: const Key('workBar'),
      color: NColors.panel,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.textScalerOf(context).scale(52).clamp(52, 90),
          child: Row(
            children: [
              const SizedBox(width: 14),
              SizedBox(
                width: 22,
                height: 22,
                child: t.running
                    ? CircularProgressIndicator(
                        strokeWidth: 2.5,
                        value: t.progress,
                        color: NColors.yellow,
                      )
                    : Icon(
                        bad ? Icons.error_outline : Icons.check_circle,
                        key: Key(bad ? 'workBad' : 'workOk'),
                        color: bad ? NColors.yellow : NColors.ok,
                        size: 22,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  key: const Key('workOpen'),
                  behavior: HitTestBehavior.opaque,
                  onTap: private ? null : () => _open(),
                  // A long press: where posters come from, straight away.
                  onLongPress: private ? null : _sources,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        private
                            ? (t.running
                                  ? 'Идёт загрузка'
                                  : 'Загрузка закончена')
                            : t.title + (others > 0 ? '  +$others' : ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                      if (!private && line.isNotEmpty)
                        Text(
                          line,
                          key: const Key('workLine'),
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
              if (t.running)
                TextButton(
                  key: const Key('workStop'),
                  onPressed: t.stopping ? null : () => w.stop(t),
                  child: const Text('СТОП'),
                )
              else ...[
                if (missed > 0 && !private)
                  TextButton(
                    key: const Key('workRetry'),
                    onPressed: () => w.retryFailed(t),
                    child: const Text('ПОВТОРИТЬ'),
                  ),
                if (t.action != null && !private)
                  TextButton(
                    key: const Key('workAction'),
                    onPressed: () {
                      final c = navigator()?.context;
                      if (c != null) t.action!(c);
                      w.dismiss(t);
                    },
                    child: Text(t.actionLabel ?? 'ОТКРЫТЬ'),
                  ),
                IconButton(
                  // No tooltip: this bar is above the navigator's overlay.
                  key: const Key('workClose'),
                  icon: const Icon(Icons.close),
                  onPressed: () => w.dismiss(t),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Open already: taps while it opens or is shown do not stack copies.
  static bool _shown = false;

  /// For tests: a test that ends with the journal open leaves it marked.
  @visibleForTesting
  static void resetShown() => _shown = false;

  Future<void> _sources() async {
    final ctx = navigator()?.context;
    if (ctx == null || !ctx.app.isUnlocked) return;
    await pickPosterSources(ctx);
  }

  Future<void> _open() async {
    final nav = navigator();
    if (_shown || nav == null) return;
    _shown = true;
    try {
      await nav.push(MaterialPageRoute(builder: (_) => const WorkScreen()));
    } finally {
      _shown = false;
    }
  }
}

/// Everything that runs or ran, and the journal of downloads.
class WorkScreen extends StatelessWidget {
  const WorkScreen({super.key});

  /// When heavy work is to go.
  Widget _wait(BuildContext context, BackgroundWork w) {
    void set(WorkWait x) {
      w.wait = x;
      context.app.keepView('workWait', x.name);
    }

    final held = w.queue.firstOrNull;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const Key('workCharge'),
            title: const Text('Тяжёлое — только на зарядке'),
            subtitle: Text(
              w.wait == WorkWait.no
                  ? 'Перевод, сжатие, поиск по фото подождут, пока телефон '
                        'не поставят заряжаться'
                  : 'Пока ждёт, не закрывайте приложение. Само оно тоже не '
                        'заблокируется, но закрыть его замком можно: дела '
                        'тогда остановятся',
            ),
            value: w.wait != WorkWait.no,
            onChanged: (on) => set(on ? WorkWait.charge : WorkWait.no),
          ),
          if (w.wait != WorkWait.no)
            SwitchListTile(
              key: const Key('workNight'),
              title: const Text('И только ночью, с 23 до 7'),
              value: w.wait == WorkWait.night,
              onChanged: (on) => set(on ? WorkWait.night : WorkWait.charge),
            ),
          if (w.wait != WorkWait.no && held != null && held.waiting)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const Key('workNow'),
                onPressed: () => w.hurry(held),
                child: const Text('ПЕРВОЕ — СЕЙЧАС'),
              ),
            ),
        ],
      ),
    );
  }

  /// What takes the whole phone goes one after another: the order is here.
  List<Widget> _queue(BuildContext context, BackgroundWork w) => [
    Text(
      'По очереди, сверху вниз. Порядок меняется перетаскиванием, сделанное '
      'не пропадает',
      style: TextStyle(color: NColors.textDim, fontSize: 13),
    ),
    ReorderableListView(
      key: const Key('workQueue'),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: (a, b) => w.move(w.queue[a], b),
      children: [
        for (final (i, t) in w.queue.indexed)
          Card(
            key: ObjectKey(t),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 0, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.title, style: const TextStyle(fontSize: 15)),
                        const SizedBox(height: 4),
                        Text(
                          i > 0 && !t.waiting && t.line.isEmpty
                              ? 'Ждёт очереди'
                              : t.line,
                          style: TextStyle(color: NColors.textDim),
                        ),
                        if (t.progress != null) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: t.progress),
                        ],
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (i > 0)
                              TextButton(
                                key: Key('workNow_$i'),
                                onPressed: () => w.move(t, 0),
                                child: const Text('СЕЙЧАС'),
                              ),
                            TextButton(
                              key: Key('workStop_$i'),
                              onPressed: () => w.stop(t),
                              child: const Text('СТОП'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  ReorderableDragStartListener(
                    index: i,
                    child: const Padding(
                      padding: EdgeInsets.all(14),
                      child: Icon(Icons.drag_handle),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
    const SizedBox(height: 8),
  ];

  @override
  Widget build(BuildContext context) {
    final w = BackgroundWork.instance;
    return Scaffold(
      key: const Key('workScreen'),
      appBar: AppBar(
        title: const Text('Очередь и загрузки'),
        actions: [
          // «Стоп» on a card stops that one only; this stops them all.
          ListenableBuilder(
            listenable: w,
            builder: (context, _) =>
                w.tasks.where((t) => t.running && !t.stopping).length < 2
                ? const SizedBox.shrink()
                : IconButton(
                    key: const Key('workStopAll'),
                    tooltip: 'Остановить всё',
                    icon: const Icon(Icons.stop_circle_outlined),
                    onPressed: w.stopAll,
                  ),
          ),
          if (context.app.isUnlocked)
            IconButton(
              key: const Key('workSources'),
              tooltip: 'Откуда постеры',
              icon: const Icon(Icons.image_search),
              onPressed: () => pickPosterSources(context),
            ),
          IconButton(
            key: const Key('workCopy'),
            tooltip: 'Скопировать журнал',
            icon: const Icon(Icons.copy),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: w.log.join('\n')));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Журнал скопирован')),
                );
              }
            },
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: w,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (w.queue.isNotEmpty || w.wait != WorkWait.no) _wait(context, w),
            if (w.queue.length > 1) ..._queue(context, w),
            for (final t in w.tasks.reversed)
              if (w.queue.length < 2 || !w.queue.contains(t))
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.title, style: const TextStyle(fontSize: 15)),
                        const SizedBox(height: 4),
                        Text(
                          t.running ? t.line : (t.result ?? 'Готово'),
                          style: TextStyle(color: NColors.textDim),
                        ),
                        if (t.running && t.progress != null) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: t.progress),
                        ],
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (t.running)
                              TextButton(
                                onPressed: t.stopping ? null : () => w.stop(t),
                                child: const Text('СТОП'),
                              ),
                            if (!t.running && t.retry.isNotEmpty)
                              TextButton(
                                onPressed: () => w.retryFailed(t),
                                child: Text('ПОВТОРИТЬ (${t.retry.length})'),
                              ),
                            if (!t.running)
                              TextButton(
                                onPressed: () => w.dismiss(t),
                                child: const Text('УБРАТЬ'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 12),
            Text(
              'Журнал загрузки',
              style: TextStyle(color: NColors.textDim, fontSize: 13),
            ),
            const SizedBox(height: 6),
            if (w.log.isEmpty)
              Text('Пока пусто', style: TextStyle(color: NColors.textDim))
            else
              SelectableText(
                w.log.reversed.join('\n'),
                key: const Key('workLog'),
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
          ],
        ),
      ),
    );
  }
}
