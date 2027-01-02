import 'dart:async';

import 'services/net_gate.dart';
import 'data/small_pictures.dart';
import 'services/slow_log.dart';
import 'data/move_in.dart';
import 'ui/manga/comic_cover.dart';
import 'ui/media_add.dart' show MediaAdder;
import 'data/lifestyle.dart';

import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:intl/intl.dart';

import 'core/crypto.dart';
import 'data/models.dart';
import 'data/settings.dart';
import 'data/templates.dart';
import 'data/vault.dart';
import 'data/web_watch.dart' show watchReminders;
import 'ui/poster_clean.dart';
import 'ui/widgets/now_playing.dart';
import 'ui/widgets/video_view.dart' show VideoStills;
import 'data/vault_store.dart';
import 'services/background_work.dart';
import 'services/comic_auto.dart';
import 'services/strip_maker.dart';
import 'services/platform_services.dart';
import 'services/read_aloud.dart';
import 'services/voice_store.dart';
import 'data/backup_check.dart';
import 'data/exported_packs.dart';
import 'data/updates.dart' show formatSize;
import 'services/age_check.dart';
import 'services/age_net.dart';

enum LockStatus { loading, needsSetup, locked, unlocked }

/// Owns the vault lifecycle: setup, unlock, auto-lock, biometrics.
/// See [AppState.entry].
class EntryTimes {
  final Duration? start, password, notes;
  final int count;

  /// What [notes] were spent on.
  final List<(String, Duration)> steps;
  const EntryTimes({
    this.start,
    this.password,
    this.notes,
    this.count = 0,
    this.steps = const [],
  });

  EntryTimes copyWith({
    Duration? start,
    Duration? password,
    Duration? notes,
    int? count,
    List<(String, Duration)>? steps,
  }) => EntryTimes(
    start: start ?? this.start,
    password: password ?? this.password,
    notes: notes ?? this.notes,
    count: count ?? this.count,
    steps: steps ?? this.steps,
  );
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  final PlatformServices services;
  final int iterations;

  /// Tests switch the automatic backup off unless they test it.
  bool autoBackupAllowed;
  late VaultStore _main;

  /// The decoy notebook: another password opens it instead of the real one.
  late VaultStore decoyStore;
  bool _decoy = false;

  /// The decoy notebook is open (nothing on screen may hint at it).
  bool get isDecoy => _decoy;
  VaultStore get store => _decoy ? decoyStore : _main;
  Vault? _vault;
  LockStatus status = LockStatus.loading;
  bool biometricsReady = false;
  DateTime? _backgroundSince;
  DateTime Function() clock;

  /// Called right before the vault is closed, so screens can be popped.
  VoidCallback? onLock;

  // ------------------------------------------------- where the user was
  // Folder and note screens say when they open and close; the top one is
  // kept in a small file (an id, nothing readable), and after unlocking
  // the app opens there again.
  final _places = <String>[];
  bool _placeFrozen = true;

  /// Where to go once unlocked: the folder or note open last time.
  String? pendingPlace;

  /// The story part being written when the app was left: words are copied
  /// in a browser meanwhile, so after the password it opens there again.
  ({String node, String part, bool isNew, DateTime since})? writing;

  /// The screens are being closed by the lock, not by the user.
  bool get closing => _placeFrozen;

  File get _placeFile => File('${store.root.path}/place');

  void enterPlace(String id) {
    if (_placeFrozen) return;
    _places.add(id);
    _savePlace();
  }

  void leavePlace(String id) {
    if (_placeFrozen) return;
    final i = _places.lastIndexOf(id);
    if (i >= 0) _places.removeAt(i);
    _savePlace();
  }

  void _savePlace() {
    final f = _placeFile;
    final top = _places.isEmpty ? null : _places.last;
    unawaited(
      (top == null ? f.delete().then((_) {}) : f.writeAsString(top)).then(
        (_) {},
        onError: (_) {},
      ),
    );
  }

  /// Open editors register here to write unsaved edits before locking.
  final Set<VoidCallback> beforeLock = {};

  /// Note to open once unlocked (a tapped reminder).
  String? pendingOpenId;

  /// Shared from another app, waiting for the vault to be opened.
  SharedData? pendingShare;

  /// Called when a reminder is tapped while the app is unlocked.
  void Function(String id)? onOpenRequest;

  /// Screens showing secrets (accounts, cards, locked folders).
  int _secureHolds = 0;
  bool? _secureApplied;

  /// Status of the last automatic backup, for the settings screen.
  String? lastBackupError;
  bool backupRunning = false;

  AppState(
    this.services, {
    this.iterations = VaultStore.defaultIterations,
    this.autoBackupAllowed = true,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  Vault get vault => _vault!;
  bool get isUnlocked => _vault != null;

  Future<void> init({Directory? root}) async {
    final base = root ?? await services.appDir();
    _main = VaultStore(Directory('${base.path}/vault'));
    decoyStore = VaultStore(Directory('${base.path}/spare'));
    for (final x in [_main, decoyStore]) {
      try {
        await x.recover();
      } catch (_) {
        // Tried again at the next start; nothing is deleted till it is done.
      }
    }
    final settings = AppSettings.fromJson(await store.readSettings());
    _settingsBeforeUnlock = settings;
    NetGate.instance.closed = settings.offline;
    // Copies of picked files left in the cache (a pack picked earlier took
    // gigabytes there).
    unawaited(services.clearPickerCache());
    if (autoBackupAllowed) {
      unawaited(SlowLog.instance.start(base).catchError((_) {}));
    }
    // Side by side: the phone takes its time over each, and the first screen
    // waits for them all.
    await Future.wait([
      _soon(_applySecure(), null, 'защита экрана'),
      _soon(_cleanOldTemp(), null, 'уборка'),
      _soon(
        services.initNotifications(_onNotificationTap),
        null,
        'уведомления',
      ).then((id) => pendingOpenId = id),
    ]);
    // Listened to first: big files may arrive at any moment.
    services.onSharedArrived = () async {
      final d = await services.takeShared();
      if (d == null) return;
      await pendingShare?.discard();
      pendingShare = d;
      notifyListeners();
    };
    if (await _soon(services.takeShared(), null, 'поделиться') case final d?) {
      pendingShare = d;
    }
    if (await store.exists()) {
      biometricsReady =
          settings.biometrics &&
          await _soon(services.biometricsAvailable(), false, 'отпечаток') &&
          await _soon(services.readBiometricKey(), null, 'ключ') != null;
      status = LockStatus.locked;
      // Auto-lock "Никогда": open straight away, even after a restart.
      if (settings.autoLockSeconds < 0) {
        final key = await _soon(services.readSessionKey(), null, 'ключ');
        if (key != null) {
          try {
            await _open(key);
            return;
          } catch (_) {
            await services.clearSessionKey();
          }
        }
      }
    } else {
      status = LockStatus.needsSetup;
    }
    notifyListeners();
  }

  /// The phone's answer, or [other] when it keeps silent or fails: the first
  /// screen must come whatever happens.
  static Future<T> _soon<T>(Future<T> f, T other, String what) async {
    try {
      return await f.timeout(const Duration(seconds: 8));
    } catch (e) {
      BackgroundWork.instance.note('Запуск: $what — нет ответа ($e)');
      return other;
    }
  }

  Future<void> setup(String password) async {
    final key = await store.create(password, iterations: iterations);
    await _open(key);
  }

  /// Throws [WrongPasswordException].
  Future<void> unlock(String password) async {
    _decoy = false;
    final sw = Stopwatch()..start();
    List<int> key;
    try {
      key = await _main.unlock(password);
    } on WrongPasswordException {
      if (!await decoyStore.exists()) rethrow;
      key = await decoyStore.unlock(password); // throws if wrong too
      _decoy = true;
    }
    entry = entry.copyWith(password: sw.elapsed);
    try {
      await _open(key);
    } catch (_) {
      _decoy = false;
      rethrow;
    }
  }

  Future<bool> hasDecoy() => decoyStore.exists();

  /// Sets (or replaces) the decoy password; its notebook starts empty and
  /// looks like the real one (same theme and colours).
  Future<void> setDecoy(String password) async {
    if (_decoy) return;
    try {
      await _main.unlock(password);
      throw const VaultException('Это пароль от настоящего блокнота');
    } on WrongPasswordException {
      // As it must be.
    }
    await removeDecoy();
    await decoyStore.create(password, iterations: iterations);
    await decoyStore.writeSettings(
      vault.settings
          .copyWith(
            biometrics: false,
            autoBackupDays: 0,
            lastAutoBackup: 0,
            resetDrawer: true,
            resetCreate: true,
            criteriaSets: const {},
          )
          .toJson(),
    );
  }

  Future<void> removeDecoy() async {
    if (_decoy) return;
    if (await decoyStore.root.exists()) {
      await decoyStore.root.delete(recursive: true);
    }
  }

  Future<bool> unlockWithBiometrics() async {
    if (!biometricsReady) return false;
    _decoy = false;
    if (!await services.authenticate('Вход в Notty')) return false;
    final key = await services.readBiometricKey();
    if (key == null) return false;
    try {
      await _open(key);
      return true;
    } catch (_) {
      // Key no longer matches (e.g. backup restored): fall back to password.
      await services.clearBiometricKey();
      biometricsReady = false;
      notifyListeners();
      return false;
    }
  }

  /// How long the way in took: before the first screen, from the password
  /// to its check, and to the notes. Shown in the settings.
  EntryTimes entry = const EntryTimes();

  Future<void> _open(List<int> key) async {
    final sw = Stopwatch()..start();
    final v = await Vault.open(store, key, clock: clock);
    entry = entry.copyWith(
      notes: sw.elapsed,
      count: v.count,
      steps: v.openSteps,
    );
    if (v.count == 0 && v.broken.isNotEmpty) {
      throw const WrongPasswordException();
    }
    _vault = v;
    _attachSounds(v);
    ReadAloud.instance.unlocked(v);
    unawaited(VoiceStore.instance.look(services).catchError((_) {}));
    void clean() => unawaited(() async {
      bool gone() => !identical(_vault, v);
      await cleanPosters(v, stopped: gone);
      // Comics that came without a poster.
      await coverComics(v, services, stopped: gone).catchError((_) => 0);
    }());
    clean();
    // What a fill from Shikimori left behind goes at once.
    BackgroundWork.instance.whenIdle = clean;
    try {
      final f = _placeFile;
      pendingPlace = await f.exists() ? (await f.readAsString()).trim() : null;
      if (pendingPlace?.isEmpty ?? false) pendingPlace = null;
    } catch (_) {
      pendingPlace = null;
    }
    _places.clear();
    _placeFrozen = false;
    status = LockStatus.unlocked;
    v.addListener(_onVaultChanged);
    posterSources = v.settings.posterSources;
    tmdbKey = v.settings.tmdbKey;
    NetGate.instance
      ..closed = v.settings.offline
      ..unlocked(_decoy ? null : v);
    notifyListeners();
    await _syncSessionKey();
    await _applySecure();
    await rescheduleReminders();
    unawaited(MediaAdder.instance.resume(v, services).catchError((_) {}));
    unawaited(maybeAutoBackup());
    SlowLog.instance.paused = _decoy;
    BackgroundWork.instance.wait = workWaitOf(v.settings.views);
    _lookForChapters();
    if (AgePart.instance.dir != null) {
      _lookAtAges();
    } else {
      unawaited(
        AgePart.instance
            .look(services)
            .then((_) => _lookAtAges(), onError: (_) {}),
      );
    }
    if (autoBackupAllowed) {
      _agesAtNight = Timer.periodic(
        const Duration(minutes: 10),
        (_) => unawaited(agesAtNight().catchError((_) {})),
      );
    }
    unawaited(_smallPictures(v).catchError((_) {}));
    // Folder files exported over a day ago go.
    unawaited(services.appDir().then(purgeExports).catchError((_) {}));
    if (v.settings.historyDays > 0) {
      unawaited(
        v
            .dropOldHistory(Duration(days: v.settings.historyDays))
            .then((_) {}, onError: (_) {}),
      );
    }
  }

  AppSettings? _settingsBeforeUnlock;
  AppSettings get _settings =>
      _vault?.settings ?? _settingsBeforeUnlock ?? const AppSettings();

  /// Settings readable even while locked (theme, text size).
  AppSettings get settings => _settings;

  // ------------------------------------------------------------ secrets

  /// A screen with secrets is shown: block screenshots while it is open.
  void holdSecure() {
    _secureHolds++;
    unawaited(_applySecure());
  }

  void releaseSecure() {
    if (_secureHolds > 0) _secureHolds--;
    unawaited(_applySecure());
  }

  bool get secureNow => switch (_settings.secureMode) {
    SecureMode.always => true,
    SecureMode.off => false,
    // The lock screen (password typing) counts as secret too.
    SecureMode.sensitive => status != LockStatus.unlocked || _secureHolds > 0,
  };

  Future<void> _applySecure() async {
    final on = secureNow;
    if (_secureApplied == on) return;
    _secureApplied = on;
    await services.setSecureScreen(on);
  }

  // ----------------------------------------------------------- reminders

  bool _reschedulePending = false;
  String? _scheduledSignature;

  void _onVaultChanged() {
    if (_reschedulePending) return;
    _reschedulePending = true;
    scheduleMicrotask(() {
      _reschedulePending = false;
      _dropDeletedSounds();
      unawaited(rescheduleReminders());
      _lookForChapters();
      _lookAtAges();
    });
  }

  /// Chapters that came to a comic told to translate new ones.
  Timer? _chapters;
  bool _translating = false;
  void _lookForChapters() {
    final v = _vault;
    if (v == null ||
        _translating ||
        !anyNewForWords(v) && !SceneMaker.of(v).anyNew) {
      return;
    }
    // A whole shelf may be coming in: once it is quiet.
    _chapters?.cancel();
    _chapters = Timer(const Duration(seconds: 4), () async {
      if (!identical(v, _vault)) return;
      _translating = true;
      try {
        // Cut first: joined bubbles are read better.
        await SceneMaker.of(v).cutNew(services);
        await translateNew(v, services);
      } catch (_) {
        // Told by the work itself.
      } finally {
        _translating = false;
      }
      if (identical(v, _vault)) _lookForChapters();
    });
  }

  /// New pictures are told ordinary, 16+ or 18+ once they stopped coming.
  Timer? _ages, _agesAtNight;
  static const agesSinceKey = 'agesSince';
  void _lookAtAges() {
    final v = _vault;
    if (v == null || _decoy || !AgePart.instance.ready) return;
    _ages?.cancel();
    _ages = Timer(const Duration(seconds: 3), () async {
      try {
        if (!identical(v, _vault) || !AgeCheck.of(v).auto) return;
        final at = v.settings.views[agesSinceKey];
        if (at is! int) {
          // From now on: what was there before waits for the night.
          keepView(agesSinceKey, clock().millisecondsSinceEpoch);
          return;
        }
        await AgeCheck.of(v)
            .lookAtNew(services, DateTime.fromMillisecondsSinceEpoch(at));
      } catch (_) {
        // Told by the work itself.
      }
    });
  }

  /// What was there before, and the look by parts: at night on the charger,
  /// when the notebook happens to be open.
  Future<void> agesAtNight() async {
    final v = _vault;
    if (v == null || _decoy || BackgroundWork.instance.running) return;
    final h = clock().hour;
    if (h < 23 && h >= 7) return;
    final check = AgeCheck.of(v);
    if (!check.auto || await services.charging() != true) return;
    final part = AgePart.instance;
    if (part.dir == null) await part.look(services);
    if (part.ready && identical(v, _vault)) await check.run(services);
  }

  /// A sound deleted (or its note) while it plays or waits in the queue.
  void _dropDeletedSounds() {
    final v = _vault, np = NowPlaying.instance;
    if (v == null || !identical(np.vault, v) || !np.started) return;
    np.keepOnly({
      for (final n in v.all)
        if (!v.isHidden(n))
          for (final a in n.attachments)
            if (a.kind == AttachmentKind.audio) a.id,
    });
  }

  void _onNotificationTap(String id) {
    if (isUnlocked && onOpenRequest != null) {
      onOpenRequest!(id);
    } else {
      pendingOpenId = id;
    }
  }

  /// Running cooking timers (key = note id + step), until they ring.
  final Map<String, CookTimer> cookTimers = {};

  Future<void> startCookTimer(
    String key, {
    required String noteId,
    required String title,
    required String body,
    required Duration duration,
  }) async {
    cookTimers[key] = CookTimer(
      at: clock().add(duration),
      noteId: noteId,
      title: title,
      body: body,
    );
    notifyListeners();
    await rescheduleReminders();
  }

  Future<void> stopCookTimer(String key) async {
    if (cookTimers.remove(key) == null) return;
    notifyListeners();
    await rescheduleReminders();
  }

  /// Steps of [noteId] were moved or deleted: their timers follow them.
  /// [to] gives the new place of an old one, null when it is gone.
  Future<void> moveCookTimers(String noteId, int? Function(int) to) async {
    final old = {
      for (final e in cookTimers.entries)
        if (e.key.startsWith('$noteId#')) e.key: e.value,
    };
    if (old.isEmpty) return;
    cookTimers.removeWhere((k, _) => old.containsKey(k));
    for (final MapEntry(:key, value: t) in old.entries) {
      final i = to(int.parse(key.substring(noteId.length + 1)));
      if (i == null) continue;
      cookTimers['$noteId#$i'] = CookTimer(
        at: t.at,
        noteId: noteId,
        title: t.title,
        body: t.body.replaceFirst(RegExp(r'^Шаг \d+'), 'Шаг ${i + 1}'),
      );
    }
    notifyListeners();
    await rescheduleReminders();
  }

  static bool _timerNamed(Vault v, CookTimer t) {
    final n = v.get(t.noteId);
    return v.settings.notificationTitles &&
        (n == null || !v.isInLocked(n) && !v.isAgeOut(n));
  }

  /// What should be scheduled right now.
  List<ScheduledNote> plannedNotifications() {
    final v = _vault;
    if (v == null) return const [];
    final s = v.settings;
    final now = clock();
    // Seen by anyone on a locked phone: no names from a folder with a
    // password or of what is not shown now.
    bool named(Node n) =>
        s.notificationTitles && !v.isInLocked(n) && !v.isAgeOut(n);
    final out = <ScheduledNote>[];
    var id = 1;
    cookTimers.removeWhere((_, t) => !t.at.isAfter(now));
    for (final t in cookTimers.values) {
      out.add(
        ScheduledNote(
          id: id++,
          at: t.at,
          title: _timerNamed(v, t) ? '⏱ ${t.title}' : 'Таймер',
          body: _timerNamed(v, t) ? t.body : 'Время вышло',
          payload: t.noteId,
        ),
      );
    }
    for (final (n, at) in v.upcomingReminders(from: now)) {
      final r = n.reminder!;
      out.add(
        ScheduledNote(
          id: id++,
          at: at,
          repeat: r.repeat,
          title: named(n) ? n.displayTitle : 'Напоминание',
          body: named(n)
              ? (r.text.isEmpty ? 'Напоминание' : r.text)
              : 'Откройте Notty',
          payload: n.id,
        ),
      );
      if (out.length >= 60) break;
    }
    // New chapters: what is looked at is not named, and a tap just opens the
    // app, which then looks by itself.
    for (final at in watchReminders(v, now)) {
      out.add(
        ScheduledNote(
          id: id++,
          at: at,
          title: 'Новые главы',
          body: 'Пора проверить. Откройте Notty, он посмотрит сам',
          payload: '',
        ),
      );
    }
    // Medicines: each time of day, for the length of the course.
    for (final n in v.all) {
      if (n.template?.id != 'med' || v.isHidden(n)) continue;
      final plan = medSchedule(n, now);
      final body = named(n)
          ? [
              n.str('dose'),
              n.str('when'),
            ].where((x) => x.isNotEmpty).join(' · ')
          : 'Откройте Notty';
      final title = named(n) ? '💊 ${n.displayTitle}' : 'Напоминание';
      for (final at in plan.daily) {
        out.add(
          ScheduledNote(
            id: id++,
            at: at,
            repeat: Repeat.day,
            title: title,
            body: body.isEmpty ? 'Пора принять' : body,
            payload: n.id,
          ),
        );
      }
      for (final at in plan.once) {
        out.add(
          ScheduledNote(
            id: id++,
            at: at,
            title: title,
            body: body.isEmpty ? 'Пора принять' : body,
            payload: n.id,
          ),
        );
      }
      if (out.length >= 300) break;
    }
    // Deadlines: documents, insurance, expiry dates — in advance and on
    // the day, at 10:00.
    for (final n in v.all) {
      if (v.isHidden(n)) continue;
      for (final d in deadlinesOf(n)) {
        final before = d.day.subtract(Duration(days: d.field.remindDays));
        for (final (day, soon) in [(before, true), (d.day, false)]) {
          final at = DateTime(day.year, day.month, day.day, 10);
          if (!at.isAfter(now)) continue;
          out.add(
            ScheduledNote(
              id: id++,
              at: at,
              title: named(n) ? n.displayTitle : 'Напоминание',
              body: named(n)
                  ? '${d.text}${soon ? ' — осталось ${d.field.remindDays} дн.' : ' — сегодня'}'
                  : 'Откройте Notty',
              payload: n.id,
            ),
          );
        }
      }
      if (out.length >= 400) break;
    }
    if (s.birthdayReminders || s.characterBirthdays) {
      for (final (n, day) in v.upcomingBirthdays(
        days: 366,
        characters: s.characterBirthdays,
      )) {
        if (n.type == NodeType.person && !s.birthdayReminders) continue;
        var at = DateTime(day.year, day.month, day.day, 9);
        if (!at.isAfter(now)) {
          if (DateUtils.dateOnly(now) == DateUtils.dateOnly(day)) continue;
          at = DateTime(day.year + 1, day.month, day.day, 9);
        }
        out.add(
          ScheduledNote(
            id: id++,
            at: at,
            repeat: Repeat.year,
            title: 'День рождения',
            body: named(n)
                ? '${n.displayTitle} — ${DateFormat('d MMMM', 'ru').format(at)}'
                : 'Откройте Notty',
            payload: n.id,
          ),
        );
        if (out.length >= 450) break;
      }
    }
    return out;
  }

  Future<void> rescheduleReminders() async {
    // The decoy notebook leaves the real reminders as they are.
    if (_vault == null || _decoy) return;
    final plan = plannedNotifications();
    final sig = plan
        .map(
          (p) =>
              '${p.at.millisecondsSinceEpoch}|${p.repeat.name}|${p.title}|${p.body}|${p.payload}',
        )
        .join('\n');
    if (sig == _scheduledSignature) return;
    _scheduledSignature = sig;
    // One after another: two at once mixed, and an old reminder came back.
    // Of those waiting only the last one matters.
    return _planning = _planning.then((_) async {
      if (sig == _scheduledSignature) await services.replaceNotifications(plan);
    });
  }

  Future<void> _planning = Future.value();

  // -------------------------------------------------------------- backup

  static const autoPrefix = 'notty-auto-';

  /// Makes a backup in the backup folder if the last one is old enough.
  Future<File?> maybeAutoBackup({bool force = false}) async {
    final v = _vault;
    if (v == null || backupRunning || _decoy) return null;
    final s = v.settings;
    if (!force) {
      if (!autoBackupAllowed) return null;
      if (s.autoBackupDays <= 0) return null;
      final last = DateTime.fromMillisecondsSinceEpoch(s.lastAutoBackup);
      // Abs: one made while the phone was set to next year.
      if (clock().difference(last).abs() < Duration(days: s.autoBackupDays)) {
        return null;
      }
    }
    backupRunning = true;
    notifyListeners();
    try {
      await v.flush();
      final dir = await services.backupDir();
      final name =
          '$autoPrefix${DateFormat('yyyy-MM-dd_HH-mm').format(clock())}.zip';
      final part = File('${dir.path}/$name.part');
      final without = v.filesOf(s.autoCopySkip);
      // Said before gigabytes are written, not after the phone is full.
      final need = await store.backupSize(without: without);
      final free = await services.freeSpace();
      if (free != null && free < need + (20 << 20)) {
        throw VaultException(
          'мало места: нужно ${formatSize(need)}, '
          'свободно ${formatSize(free)}',
        );
      }
      // The copy is read from the encrypted files on disk only, so the app
      // stays usable (and may even lock) while it is being written.
      await store.exportBackup(part, without: without, skipped: s.autoCopySkip);
      // The older copies go only when the new one can be read.
      final check = await checkBackup(part, key: v.rawKey, deep: false);
      // A note already spoiled on the phone is so in the copy too.
      if (check.badNotes > v.broken.length) {
        await part.delete();
        throw const VaultException('копия записалась с ошибкой');
      }
      final done = await part.rename('${dir.path}/$name');
      await _pruneBackups(dir, s.autoBackupKeep);
      lastBackupError = null;
      final cur = _vault;
      if (cur != null && !cur.isDisposed) {
        await cur.saveSettings(
          cur.settings.copyWith(lastAutoBackup: clock().millisecondsSinceEpoch),
        );
      }
      return done;
    } catch (e) {
      // Half a copy left behind would eat the room it lacked.
      await _dropUnfinishedCopies();
      lastBackupError = e is VaultException ? e.message : '$e';
      return null;
    } finally {
      backupRunning = false;
      notifyListeners();
    }
  }

  Future<List<File>> autoBackups() async {
    // The decoy notebook must not reveal the real one's backups.
    if (_decoy) return [];
    try {
      final dir = await services.backupDir();
      final l = await dir
          .list()
          .where(
            (e) =>
                e is File &&
                e.uri.pathSegments.last.startsWith(autoPrefix) &&
                e.path.endsWith('.zip'),
          )
          .cast<File>()
          .toList();
      l.sort((a, b) => b.path.compareTo(a.path)); // names sort by date
      return l;
    } catch (_) {
      return [];
    }
  }

  Future<void> _pruneBackups(Directory dir, int keep) async {
    final all = await autoBackups();
    for (final f in all.skip(keep)) {
      try {
        await f.delete();
      } catch (_) {}
    }
    await _dropUnfinishedCopies();
  }

  Future<void> _dropUnfinishedCopies() async {
    try {
      final dir = await services.backupDir();
      await for (final e in dir.list()) {
        if (e is File && e.path.endsWith('.zip.part')) await e.delete();
      }
    } catch (_) {}
  }

  /// Keeps the key in the keystore only while auto-lock is "Никогда".
  Future<void> _syncSessionKey() async {
    final v = _vault;
    if (v == null || _decoy) return;
    if (v.settings.autoLockSeconds < 0) {
      await services.storeSessionKey(v.rawKey);
    } else {
      await services.clearSessionKey();
    }
  }

  /// Locking by hand (or for any reason) always asks for the password next
  /// time, also with "Никогда".
  Future<void> lock() =>
      _locking ??= _lock().whenComplete(() => _locking = null);
  Future<void>? _locking;

  Future<void> _lock() async {
    final v = _vault;
    if (v == null) return;
    await services.clearSessionKey();
    for (final f in v.beforeClose.toList()) {
      try {
        await f();
      } catch (_) {
        // A work that ends badly must not leave the notebook open.
      }
    }
    _flushEditors();
    // Screens closing now must not count as the user leaving them.
    _placeFrozen = true;
    onLock?.call();
    await v.flush();
    v.removeListener(_onVaultChanged);
    _chapters?.cancel();
    _ages?.cancel();
    _agesAtNight?.cancel();
    BackgroundWork.instance.whenIdle = null;
    _settingsBeforeUnlock = _decoy
        ? AppSettings.fromJson(await _main.readSettings())
        : v.settings;
    _decoy = false;
    _vault = null;
    // A sound playing goes on, but nothing more is read or kept.
    NowPlaying.instance.lockUp();
    ReadAloud.instance.lockUp();
    NetGate.instance.closed = _settingsBeforeUnlock!.offline;
    status = LockStatus.locked;
    _secureHolds = 0;
    notifyListeners();
    v.dispose();
    VideoStills.forget();
    await _applySecure();
    await _cleanTemp();
  }

  Future<void> _cleanTemp() async {
    try {
      final t = await services.tempDir();
      if (await t.exists()) await t.delete(recursive: true);
    } catch (_) {}
  }

  /// What the last run left unpacked. The phone closes the app without a
  /// word, so the cleaning at the lock often never came, and it piled up to
  /// gigabytes. Set aside first, so what comes in now is not touched.
  Future<void> _cleanOldTemp() async {
    try {
      final t = await services.tempDir();
      final name = t.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final old = <Directory>[];
      // Beside it lie its kin: the voice, what was given out.
      await for (final e in t.parent.list()) {
        if (e is! Directory) continue;
        final n = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (n == name || n.startsWith('${name}_')) {
          old.add(
            n.endsWith('_old')
                ? e
                : await e.rename('${t.parent.path}/${name}_${newId()}_old'),
          );
        }
      }
      unawaited(() async {
        for (final d in old) {
          try {
            await d.delete(recursive: true);
          } catch (_) {}
        }
      }());
    } catch (_) {}
  }

  /// [AppSettings.views]
  void keepView(String key, Object value) => keepViews({key: value});

  void keepViews(Map<String, Object> changed) {
    if (!isUnlocked) return;
    unawaited(
      updateSettings(settings.copyWith(views: {...settings.views, ...changed})),
    );
  }

  Future<void> updateSettings(AppSettings s) async {
    await vault.saveSettings(s);
    posterSources = s.posterSources;
    tmdbKey = s.tmdbKey;
    NetGate.instance.closed = s.offline;
    await _syncSessionKey();
    await _applySecure();
    notifyListeners(); // accent colour, etc.
    await rescheduleReminders();
  }

  /// Turns fingerprint unlock on (needs a successful scan) or off.
  Future<bool> setBiometrics(bool on) async {
    if (_decoy) {
      // Looks the same, but the real key stays in the keystore.
      await updateSettings(vault.settings.copyWith(biometrics: on));
      return true;
    }
    if (on) {
      if (!await services.biometricsAvailable()) return false;
      if (!await services.authenticate('Подтвердите отпечаток')) return false;
      await services.storeBiometricKey(vault.rawKey);
    } else {
      await services.clearBiometricKey();
    }
    biometricsReady = on;
    await updateSettings(vault.settings.copyWith(biometrics: on));
    return true;
  }

  static Future<bool> _opens(VaultStore s, String password) async {
    try {
      await s.unlock(password);
      return true;
    } on WrongPasswordException {
      return false;
    }
  }

  /// Whether [password] opens the notebook that is open now.
  Future<bool> isPassword(String password) => _opens(store, password);

  /// Whether it is the decoy's; inside the decoy nothing is told of it.
  Future<bool> isDecoyPassword(String password) async =>
      !_decoy &&
      await decoyStore.exists() &&
      await _opens(decoyStore, password);

  Future<void> changePassword(String oldPassword, String newPassword) async {
    await vault.flush();
    if (!_decoy && await decoyStore.exists()) {
      // The main notebook is tried first, so the decoy would be lost.
      try {
        await decoyStore.unlock(newPassword);
        throw const VaultException(
          'Этот пароль уже стоит как ложный — выберите другой',
        );
      } on WrongPasswordException {
        // As it must be.
      }
    }
    await store.changePassword(oldPassword, newPassword);
  }

  /// Replaces the vault with a backup; the app locks afterwards and the
  /// backup's own master password must be used.
  Future<void> restoreBackup(File backup, String password) async {
    if ((await MoveIn.pending(vault)).isNotEmpty) {
      // Half of such a file lies in this very notebook.
      throw const VaultException(
        'Сначала дождитесь, пока файл с телефона перенесётся до конца',
      );
    }
    final v = vault;
    _flushEditors();
    await v.flush();
    await v.seal();
    try {
      await store.importBackup(backup, password, mine: v.rawKey);
    } catch (_) {
      await v.unseal();
      rethrow;
    }
    if (!_decoy) {
      // The stored key belongs to the real notebook only.
      await services.clearBiometricKey();
      biometricsReady = false;
    }
    await lock();
  }

  /// The sound player reads files of this vault, and keeps where long
  /// sounds were left and own marks in it.
  void _attachSounds(Vault v) {
    NowPlaying.instance
      ..vault = v
      ..opener = (a) async {
        final dir = await services.tempDir();
        final safe = a.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
        final id = a.id.length > 8 ? a.id.substring(0, 8) : a.id;
        final f = File('${dir.path}/${id}_$safe');
        if (await f.exists() && await f.length() == a.size) return f.path;
        return (await v.exportAttachment(a.id, f)).path;
      };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _backgroundSince ??= clock();
        SlowLog.instance.paused = true;
        unawaited(SlowLog.instance.save());
        // Android may kill the app while it is in background: write what
        // open editors have not saved yet.
        _flushEditors();
      case AppLifecycleState.resumed:
        SlowLog.instance.paused = _decoy;
        // The window may be a new one, made with screenshots blocked.
        _secureApplied = null;
        unawaited(_applySecure());
        final since = _backgroundSince;
        if (since != null && isUnlocked) unawaited(maybeAutoBackup());
        _backgroundSince = null;
        if (since != null) maybeAutoLock(clock().difference(since));
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// The phone is short of memory: what is only kept to be quick goes, or
  /// Android ends the app.
  @override
  void didHaveMemoryPressure() => _vault?.freeMemory();

  /// Small copies of the photos are made while nobody touches the phone, so
  /// that they are there when the gallery is opened.
  Future<void> _smallPictures(Vault v) async {
    if (!autoBackupAllowed) return;
    bool gone() => !identical(_vault, v);
    await Future<void>.delayed(const Duration(seconds: 20));
    if (gone()) return;
    final free = await services.freeSpace();
    if (free != null && free < 1 << 30) return;
    await SmallPictures.of(v).fill(
      {
        for (final n in v.everyNote)
          for (final a in n.attachments)
            if (a.kind == AttachmentKind.image && a.hasBlob) a.id,
      },
      stopped: gone,
      quiet: () async {
        do {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        } while (!gone() &&
            (_backgroundSince != null ||
                backupRunning ||
                BackgroundWork.instance.running ||
                !SlowLog.instance.still(const Duration(seconds: 3))));
      },
    );
  }

  /// Typed in windows the locking closed, till the next entry; in memory
  /// only, and only for the notebook it was typed in.
  final _unsaved = <String>[];
  bool _unsavedDecoy = false;

  void leaveUnsaved(List<String> texts) {
    if (_unsavedDecoy != _decoy) _unsaved.clear();
    _unsavedDecoy = _decoy;
    _unsaved.addAll(texts);
  }

  /// Given once; the other notebook gets nothing.
  String takeUnsaved() {
    if (!isUnlocked || _unsavedDecoy != _decoy) return '';
    final t = _unsaved.join('\n\n');
    _unsaved.clear();
    return t;
  }

  void _flushEditors() {
    if (_vault == null) return;
    for (final f in beforeLock.toList()) {
      f();
    }
  }

  /// Locks if the app stayed in background longer than the setting allows.
  void maybeAutoLock(Duration away) {
    final v = _vault;
    if (v == null || services.busy > 0) return;
    final limit = v.settings.autoLockSeconds;
    if (limit < 0) return;
    if (away.inSeconds >= limit) unawaited(lock());
  }
}

class CookTimer {
  final DateTime at;
  final String noteId;
  final String title;
  final String body;
  const CookTimer({
    required this.at,
    required this.noteId,
    required this.title,
    required this.body,
  });
}
