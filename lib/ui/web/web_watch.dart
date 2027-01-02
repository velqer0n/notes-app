/// New chapters looked for by themselves: when, and who does it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app_state.dart';
import '../../data/models.dart';
import '../../data/vault.dart';
import '../../data/web_chapters.dart' show newChapters;
import '../../data/web_files.dart';
import '../../data/web_watch.dart';
import '../../services/background_work.dart';
import '../../services/net_gate.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets/toasts.dart';
import 'web_news_screen.dart';

/// The comics [n] stands for: itself, or those in it that no nearer folder
/// looks after.
List<Node> comicsWatchedBy(Vault v, Node n) => [
  for (final c in comicsOfSites(v))
    if (watcherOf(v, c)?.id == n.id) c,
];

bool canWatch(Vault v, Node n) {
  if (WebWatch.of(n) != null) return true;
  final l = comicsOfSites(v);
  if (!n.isFolder) return l.any((c) => c.id == n.id);
  return l.any((c) {
    var at = c.parentId;
    for (var i = 0; at != null && i < 64; i++) {
      if (at == n.id) return true;
      at = v.get(at)?.parentId;
    }
    return false;
  });
}

/// When [n] is to be looked at.
Future<void> editWatch(BuildContext context, Node n) async {
  final v = context.vault, app = context.app;
  final was = WebWatch.of(n);
  final r = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _When(n, was),
  );
  if (r is WebWatch) {
    await keepWatch(v, n, r);
    await app.rescheduleReminders();
    WebWatcher.instance.again();
    Toasts.instance.show('Буду проверять ${r.words}');
  } else if (r == 'off') {
    await keepWatch(v, n, null);
    await app.rescheduleReminders();
    Toasts.instance.show('Сам проверять больше не буду');
  }
}

class _When extends StatefulWidget {
  final Node n;
  final WebWatch? was;
  const _When(this.n, this.was);
  @override
  State<_When> createState() => _WhenState();
}

class _WhenState extends State<_When> {
  late var _w = widget.was ?? WebWatch(last: DateTime.now());

  Future<void> _time([int? old]) async {
    final t = await showTimePicker(
      context: context,
      initialTime: old == null
          ? const TimeOfDay(hour: 20, minute: 0)
          : TimeOfDay(hour: old ~/ 60, minute: old % 60),
    );
    if (t == null || !mounted) return;
    final x = t.hour * 60 + t.minute;
    setState(
      () => _w = _w.copyWith(
        times: {
          for (final y in _w.times)
            if (y != old) y,
          x,
        }.toList()..sort(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: NColors.textDim, fontSize: 13);
    final n = widget.n;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Проверять новые главы',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Text(
              n.isFolder
                  ? 'Всё, что скачано с сайтов, в папке «${n.displayTitle}»'
                  : n.displayTitle,
              style: dim,
            ),
            const SizedBox(height: 14),
            Text('По каким дням', style: dim),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                ChoiceChip(
                  key: const Key('watchEvery'),
                  label: const Text('каждый день'),
                  selected: _w.days.isEmpty,
                  onSelected: (_) =>
                      setState(() => _w = _w.copyWith(days: const {})),
                ),
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    key: Key('watchDay_$d'),
                    showCheckmark: false,
                    label: Text(WebWatch.dayNames[d - 1]),
                    selected: _w.days.contains(d),
                    onSelected: (on) => setState(
                      () => _w = _w.copyWith(
                        days: on ? {..._w.days, d} : ({..._w.days}..remove(d)),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text('Во сколько', style: dim),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                for (final t in _w.times)
                  InputChip(
                    key: Key('watchTime_$t'),
                    label: Text(WebWatch.clock(t)),
                    onPressed: () => _time(t),
                    onDeleted: _w.times.length < 2
                        ? null
                        : () => setState(
                            () => _w = _w.copyWith(
                              times: [
                                for (final x in _w.times)
                                  if (x != t) x,
                              ],
                            ),
                          ),
                  ),
                if (_w.times.length < 6)
                  ActionChip(
                    key: const Key('watchTimeAdd'),
                    avatar: const Icon(Icons.add, size: 18),
                    label: const Text('Ещё время'),
                    onPressed: _time,
                  ),
              ],
            ),
            SwitchListTile(
              key: const Key('watchTell'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Напомнить, если Notty закрыт'),
              subtitle: const Text(
                'Закрытое приложение на сайты не ходит: всё зашифровано. '
                'Откроете его, и проверка начнётся сама',
              ),
              value: _w.tell,
              onChanged: (x) => setState(() => _w = _w.copyWith(tell: x)),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('watchSave'),
              onPressed: () => Navigator.pop(
                context,
                // What was missed before is not made up for.
                widget.was == null ? _w.copyWith(last: DateTime.now()) : _w,
              ),
              child: Text('Проверять ${_w.words}', textAlign: TextAlign.center),
            ),
            if (widget.was != null)
              TextButton(
                key: const Key('watchOff'),
                onPressed: () => Navigator.pop(context, 'off'),
                child: const Text('НЕ ПРОВЕРЯТЬ'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Looks when the time has come, while the app is open; what was due while
/// it was closed is looked at after the way in.
class WebWatcher {
  WebWatcher._();
  static final instance = WebWatcher._();

  AppState? _app;
  GlobalKey<NavigatorState> Function()? _nav;
  Timer? _timer;
  var _busy = false;

  /// Nothing opened the last time: not tried again at once.
  DateTime? _vain;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  void start(AppState app, GlobalKey<NavigatorState> Function() nav) {
    _app = app;
    _nav = nav;
    if (_timer != null || watchedOf(app.vault).isEmpty) return;
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    unawaited(look());
  }

  /// The first folder was given to it just now.
  void again() {
    if ((_app, _nav) case (final a?, final n?)) start(a, n);
  }

  void _tick() {
    final app = _app;
    if (app == null || !app.isUnlocked) return stop();
    unawaited(look());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @visibleForTesting
  Future<void> look() async {
    final app = _app, over = _nav?.call().currentState?.overlay;
    if (_busy || app == null || over == null || !app.isUnlocked) return;
    if (app.isDecoy || NetGate.instance.closed) return;
    // Behind other apps the phone does not draw a page.
    if (!BackgroundWork.instance.inFront) return;
    final now = clock(), v = app.vault;
    if (_vain case final x? when now.difference(x).inMinutes.abs() < 15) return;
    final who = [
      for (final (n, w) in watchedOf(v))
        if (w.due(now)) (n, w),
    ];
    if (who.isEmpty) return;
    final page = app.services.openWeb();
    if (page == null) return;
    _busy = true;
    // The page has to be drawn somewhere, or it stays empty.
    final e = OverlayEntry(
      builder: (_) => Positioned(
        right: 0,
        bottom: 0,
        width: 2,
        height: 3,
        child: ExcludeSemantics(
          child: IgnorePointer(
            child: FittedBox(
              child: SizedBox(width: 400, height: 600, child: page.view()),
            ),
          ),
        ),
      ),
    );
    over.insert(e);
    var gone = false;
    Future<void> lock() async => gone = true;
    v.beforeClose.add(lock);
    final seen = SeenNews.of(v);
    final fresh = <(Node, List<WebFile>)>[];
    var opened = 0, asked = 0;
    try {
      final site = SiteLook(page, () => gone || v.isDisposed);
      for (final (n, w) in who) {
        var ok = 0, all = 0;
        for (final c in comicsWatchedBy(v, n)) {
          asked++;
          all++;
          final x = await site.ask(c);
          if (x == null) return;
          if (x.why == SiteNews.shut) continue;
          opened++;
          ok++;
          seen[c.id] = x;
          final l = newChapters(c, x.links);
          if (l.isNotEmpty) fresh.add((c, l));
        }
        if (ok > 0 || all == 0) await keepWatch(v, n, w.copyWith(last: now));
      }
      _vain = asked > 0 && opened == 0 ? now : null;
      await app.rescheduleReminders();
      if (fresh.isEmpty) return;
      BackgroundWork.instance
        ..tasks.removeWhere((t) => !t.running && t.title == 'Вышли новые главы')
        ..tell(
          'Вышли новые главы',
          [
            for (final (c, l) in fresh.take(3))
              '${c.displayTitle}: ${l.length}',
            if (fresh.length > 3) 'и ещё ${fresh.length - 3}',
          ].join(', '),
          label: 'СМОТРЕТЬ',
          action: (c) => unawaited(openNewChapters(c)),
        );
    } catch (_) {
      _vain = now;
    } finally {
      if (!v.isDisposed) v.beforeClose.remove(lock);
      if (e.mounted) e.remove();
      e.dispose();
      page.leave();
      _busy = false;
    }
  }
}
