/// Work that goes on while the user does other things: filling a title from
/// Shikimori, its pictures, a library refresh, downloading an update.
///
/// Nothing of it is tied to a screen: leaving the note or the app does not
/// stop it. While any runs, auto-lock waits, and Android is told the app
/// is busy (a notification in the shade), so it is not frozen in the
/// background. A bar at the bottom shows what runs, with «Стоп»; what did
/// not come can be tried again.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'platform_services.dart';

/// When heavy work goes: at once, on the charger, on the charger at night.
enum WorkWait { no, charge, night }

WorkWait workWaitOf(Map<String, dynamic> views) =>
    WorkWait.values.asNameMap()[views['workWait']] ?? WorkWait.no;

class WorkTask {
  /// What it is, e.g. «Shikimori: Ребёнок идола».
  final String title;

  /// What it does now, e.g. «Картинки: 2 из 7».
  String line = '';

  /// 0..1 when the share done is known (a download).
  double? progress;

  bool running = true;
  bool stopping = false;

  /// Takes the whole phone (translating, compressing): such go one after
  /// another, see [BackgroundWork.turn].
  bool heavy = false;

  /// Comes from a site: a few at a time, see [BackgroundWork.webTurn].
  bool web = false;

  /// Of a site, and waits for what the browser will find next: holds up
  /// nobody.
  bool resting = false;

  /// Others are before it now.
  bool waiting = false;

  /// «СЕЙЧАС»: does not wait for the charger.
  bool now = false;

  /// Its own, whatever is chosen for the rest: some work is only for the
  /// night.
  WorkWait? wait;

  /// How it ended, shown in the bar until closed.
  String? result;

  /// It ended with something missing or not done: the bar shows an error
  /// sign, not a green tick (pictures that did not come, no answer).
  bool failed = false;

  /// Pieces that did not come (pictures): tried again by «Повторить».
  final retry = <Future<bool> Function()>[];

  /// A button for what to do next, shown with [result] (e.g. «РАЗЛОЖИТЬ»
  /// many new characters into organisations).
  String? actionLabel;
  void Function(BuildContext context)? action;

  final VoidCallback? onStop;

  /// Run before «Повторить» starts (a stop flag is lowered).
  final VoidCallback? beforeRetry;
  WorkTask(this.title, {this.onStop, this.beforeRetry});
}

class BackgroundWork extends ChangeNotifier with WidgetsBindingObserver {
  BackgroundWork._();
  static final instance = BackgroundWork._();

  PlatformServices? _services;
  final tasks = <WorkTask>[];

  /// The download journal: what came, how long it took, what failed.
  final log = <String>[];
  static const logSize = 300;

  /// Whether the app is on screen (an installer cannot be opened from the
  /// background).
  bool inFront = true;
  final _whenInFront = <VoidCallback>[];
  bool _observing = false;

  /// Called when the last running work has ended.
  VoidCallback? whenIdle;

  /// Screens that take the whole phone (a page being read): no bar there.
  int get covered => _covered;
  int _covered = 0;
  void cover(bool on) {
    _covered += on ? 1 : -1;
    // Called while screens are being built or taken down.
    scheduleMicrotask(notifyListeners);
  }

  bool get idle => tasks.every((t) => !t.running);
  bool get running => tasks.any((t) => t.running);

  void note(String line) {
    final now = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    log.add('${two(now.hour)}:${two(now.minute)}:${two(now.second)} $line');
    if (log.length > logSize) log.removeRange(0, log.length - logSize);
  }

  WorkTask start(
    PlatformServices s,
    String title, {
    VoidCallback? onStop,
    VoidCallback? beforeRetry,
    bool web = false,
  }) {
    _services = s;
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    // One bar per kind of work: an older ended one with the same title goes.
    tasks.removeWhere((t) => !t.running && t.title == title);
    final t = WorkTask(title, onStop: onStop, beforeRetry: beforeRetry)
      ..web = web;
    tasks.add(t);
    s.busy++; // no auto-lock while it runs, even in background
    if (!_askedNotes) {
      // Without the permission Android hides the line in the shade (the
      // work goes on, unseen): asked once, at the first work.
      _askedNotes = true;
      unawaited(s.requestNotificationPermission());
    }
    note('▶ $title');
    _changed(force: true);
    return t;
  }

  /// Heavy work in the order it goes.
  List<WorkTask> get queue => [
    for (final t in tasks)
      if (t.heavy && t.running && !t.stopping) t,
  ];

  /// What comes from sites, in the order it goes.
  List<WorkTask> get webQueue => [
    for (final t in tasks)
      if (t.web && t.running && !t.stopping) t,
  ];

  /// So many sites are asked at once: more would only share the line, and a
  /// phone with its hands full drops the app.
  static const webAtOnce = 2;

  bool _webFirst(WorkTask t) {
    var before = 0;
    for (final x in webQueue) {
      if (x == t) return before < webAtOnce;
      if (!x.resting) before++;
    }
    return true;
  }

  /// Called before each piece that comes from a site, as [turn] is by heavy
  /// work. [stopped]: nobody wants it any more.
  Future<void> webTurn(WorkTask t, {bool Function()? stopped}) async {
    bool wanted() => t.running && !t.stopping && !(stopped?.call() ?? false);
    while (wanted() && !_webFirst(t)) {
      if (!t.waiting) {
        t
          ..waiting = true
          ..line = 'Ждёт очереди';
        _changed(force: true);
      }
      await (_moved ??= Completer<void>()).future.timeout(
        const Duration(seconds: 1),
        onTimeout: () {},
      );
    }
    if (!t.waiting) return;
    t.waiting = false;
    if (wanted()) t.line = '';
    _changed(force: true);
  }

  void rest(WorkTask t, bool on) {
    if (t.resting == on) return;
    t.resting = on;
    _wake();
  }

  /// Chosen by the user in the list of work.
  WorkWait get wait => _wait;
  WorkWait _wait = WorkWait.no;
  set wait(WorkWait w) {
    if (w == _wait) return;
    _wait = w;
    _wake();
    _changed(force: true);
  }

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// Whether [t] is to wait for the charger or the night.
  Future<bool> _held(WorkTask t) async {
    final wait = t.wait ?? _wait;
    if (wait == WorkWait.no || t.now) return false;
    final h = clock().hour;
    if (wait == WorkWait.night && h >= 7 && h < 23) return true;
    // Nobody to ask: better to do it than to wait for ever.
    return await _services?.charging() == false;
  }

  String _heldLine(WorkTask t) => (t.wait ?? _wait) == WorkWait.night
      ? 'Ждёт ночи и зарядки'
      : 'Ждёт, когда поставите на зарядку';

  /// Does [t] at once, whatever was chosen.
  void hurry(WorkTask t) {
    t.now = true;
    _wake();
    _changed(force: true);
  }

  DateTime? _awake;

  /// With the screen off the phone would fall asleep in the middle of it.
  void _keepAwake(bool on) {
    final now = DateTime.now();
    if (on
        ? _awake != null && now.difference(_awake!).inMinutes < 3
        : _awake == null) {
      return;
    }
    _awake = on ? now : null;
    unawaited(_services?.stayAwake(on));
  }

  Completer<void>? _moved;
  void _wake() {
    final c = _moved;
    _moved = null;
    c?.complete();
  }

  /// Called by heavy work before each piece (a page, a file): goes on once
  /// nothing stands before it in the queue, or when it is stopped. So a
  /// change of the order takes effect at the next piece.
  Future<void> turn(WorkTask t) async {
    if (!t.heavy) {
      t.heavy = true;
      _changed();
    }
    while (t.running && !t.stopping) {
      final held = await _held(t);
      if (!t.running || t.stopping) break;
      // What waits for the night by itself holds up nobody.
      final first =
          queue.where((x) => t.wait != null || x.wait == null).first == t;
      if (first && !held) break;
      final line = first ? _heldLine(t) : 'Ждёт очереди';
      if (!t.waiting || t.line != line) {
        t
          ..waiting = true
          ..line = line;
        _changed(force: true);
      }
      if (first) _keepAwake(false);
      final moved = (_moved ??= Completer<void>()).future;
      if (first) {
        // Nobody tells when the charger is put in: looked at now and then.
        final look = Timer(const Duration(minutes: 1), _wake);
        await moved;
        look.cancel();
      } else {
        await moved;
      }
    }
    if (t.running && !t.stopping) _keepAwake(true);
    if (t.waiting) {
      t.waiting = false;
      if (t.running && !t.stopping) t.line = '';
      _changed(force: true);
    }
  }

  /// Puts [t] at place [to] of the queue.
  void move(WorkTask t, int to) {
    final q = t.web ? webQueue : queue;
    if (!q.remove(t)) return;
    q.insert(to.clamp(0, q.length), t);
    final at = [
      for (final (i, x) in tasks.indexed)
        if (q.contains(x)) i,
    ];
    for (final (k, i) in at.indexed) {
      tasks[i] = q[k];
    }
    _wake();
    _changed(force: true);
  }

  /// Something found with no work seen: a line with a button, until closed.
  void tell(
    String title,
    String result, {
    required String label,
    required void Function(BuildContext) action,
  }) {
    tasks.add(
      WorkTask(title)
        ..running = false
        ..result = result
        ..actionLabel = label
        ..action = action,
    );
    notifyListeners();
  }

  void update(WorkTask t, {String? line, double? progress}) {
    if (line != null) t.line = line;
    t.progress = progress;
    _changed();
  }

  void finish(WorkTask t, {String? result, bool failed = false}) {
    if (!t.running) return;
    t.running = false;
    t.result = result;
    t.failed = failed;
    t.progress = null;
    _wake();
    if (queue.isEmpty) _keepAwake(false);
    _services?.busy--;
    if (idle) whenIdle?.call();
    note('■ ${t.title}${result == null ? '' : ': $result'}');
    _changed(force: true);
  }

  void stop(WorkTask t) {
    if (!t.running || t.stopping) return;
    t.stopping = true;
    t.line = 'Останавливаю…';
    t.onStop?.call();
    _wake();
    _changed(force: true);
  }

  /// «Остановить всё»: each running piece of work, by its own «Стоп».
  void stopAll() {
    for (final t in List.of(tasks)) {
      stop(t);
    }
  }

  void dismiss(WorkTask t) {
    if (t.running) return;
    tasks.remove(t);
    _changed(force: true);
  }

  /// Runs [job] as background work titled [title]; its steps show in the
  /// bar, [summary] of its result at the end ([after] may add a button).
  WorkTask run<T>(
    PlatformServices s,
    String title,
    Future<T> Function(void Function(String line) step) job, {
    required String Function(T result) summary,
    void Function(WorkTask task, T result)? after,
    // Whether the result means something went wrong (an error sign).
    bool Function(T result)? failed,
    VoidCallback? onStop,
    VoidCallback? beforeRetry,
  }) {
    final t = start(s, title, onStop: onStop, beforeRetry: beforeRetry);
    unawaited(() async {
      try {
        final r = await job((line) => update(t, line: line));
        after?.call(t, r);
        finish(t, result: summary(r), failed: failed?.call(r) ?? false);
      } catch (e) {
        finish(t, result: 'Не вышло — проверьте интернет', failed: true);
      }
    }());
    return t;
  }

  /// «Повторить»: what did not come is asked for again, as new work.
  void retryFailed(WorkTask t) {
    final s = _services;
    if (s == null || t.running || t.retry.isEmpty) return;
    final jobs = List.of(t.retry);
    t.beforeRetry?.call();
    var stop = false;
    final again = start(
      s,
      t.title,
      onStop: () {
        stop = true;
        t.onStop?.call();
      },
      beforeRetry: t.beforeRetry,
      web: t.web,
    );
    unawaited(() async {
      final missed = await runPieces(
        jobs,
        stopped: () => stop,
        onProgress: (n, all) => update(
          again,
          line: t.web ? 'Ещё раз: $n из $all' : 'Картинки: $n из $all',
        ),
      );
      again
        ..retry.addAll(missed)
        ..actionLabel = t.actionLabel
        ..action = t.action;
      finish(
        again,
        result: missed.isEmpty
            ? 'Всё дошло'
            : 'Не дошло: ${missed.length} из ${jobs.length}',
        failed: missed.isNotEmpty,
      );
    }());
  }

  /// Runs [f] now if the app is on screen, else once it comes back.
  void whenInFront(VoidCallback f) {
    if (inFront) {
      f();
    } else {
      _whenInFront.add(f);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        inFront = true;
        final todo = List.of(_whenInFront);
        _whenInFront.clear();
        for (final f in todo) {
          f();
        }
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        inFront = false;
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  bool _askedNotes = false;
  DateTime _shown = DateTime(0);
  bool _noticeOn = false;

  void _changed({bool force = false}) {
    notifyListeners();
    final s = _services;
    if (s == null) return;
    final now = DateTime.now();
    // The shade is not told of every picture: twice a second at most.
    if (!force && now.difference(_shown) < const Duration(milliseconds: 500)) {
      return;
    }
    _shown = now;
    final run = tasks.where((t) => t.running).toList();
    if (run.isEmpty) {
      if (_noticeOn) {
        _noticeOn = false;
        unawaited(s.hideWork());
      }
      return;
    }
    final first = run.first;
    final text = [
      for (final t in run) t.line.isEmpty ? t.title : '${t.title} · ${t.line}',
    ].join('\n');
    final p = run.length == 1 ? first.progress : null;
    unawaited(
      s.showWork(
        run.length == 1 ? 'Notty: загрузка' : 'Notty: загрузок ${run.length}',
        text,
        percent: p == null ? null : (p * 100).round(),
        start: !_noticeOn,
      ),
    );
    _noticeOn = true;
  }

  /// For tests: forgets everything.
  @visibleForTesting
  void reset() {
    final s = _services;
    if (s != null) s.busy -= tasks.where((t) => t.running).length;
    tasks.clear();
    log.clear();
    _whenInFront.clear();
    inFront = true;
    _noticeOn = false;
    _askedNotes = false;
    _wake();
    notifyListeners();
  }
}

/// Runs [jobs], [atOnce] at a time; one that fails does not stop the rest.
/// Jobs answer whether their piece came; those that did not are returned.
Future<List<Future<bool> Function()>> runPieces(
  List<Future<bool> Function()> jobs, {
  int atOnce = 3,
  bool Function()? stopped,
  void Function(int done, int all)? onProgress,
}) async {
  var next = 0;
  var done = 0;
  final failed = <Future<bool> Function()>[];
  Future<void> worker() async {
    while (next < jobs.length && !(stopped?.call() ?? false)) {
      final job = jobs[next++];
      var ok = false;
      try {
        ok = await job();
      } catch (_) {}
      if (!ok) failed.add(job);
      done++;
      onProgress?.call(done, jobs.length);
    }
  }

  if (jobs.isEmpty) return failed;
  onProgress?.call(0, jobs.length);
  await Future.wait([for (var i = 0; i < atOnce; i++) worker()]);
  // Not started because of a stop: not come either.
  failed.addAll(jobs.skip(next));
  return failed;
}
