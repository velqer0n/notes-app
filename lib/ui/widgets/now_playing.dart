import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/day_log.dart' show addRecent;
import '../../data/models.dart';
import '../../data/vault.dart';
import '../dialogs/dialogs.dart' show Toasts;
import '../theme.dart';

/// What the app needs of a sound player: the real one plays files through
/// audioplayers, tests put in their own.
abstract class SoundPlayer {
  Future<void> play(String path);
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration d);
  Future<void> setRate(double r);
  Future<void> setLoop(bool on);
  Future<void> setVolume(double v);
  Future<void> dispose();
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<void> get completed;
}

class _RealSound implements SoundPlayer {
  final _p = AudioPlayer();
  _RealSound() {
    // By a timer, not by drawn frames: with the screen off nothing is
    // drawn, and A–B, «где остановились» and the shade would stand still.
    _p.positionUpdater = TimerPositionUpdater(
      getPosition: _p.getCurrentPosition,
      interval: const Duration(milliseconds: 200),
    );
  }
  @override
  Future<void> play(String path) => _p.play(DeviceFileSource(path));
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> resume() => _p.resume();
  @override
  Future<void> stop() => _p.stop();
  @override
  Future<void> seek(Duration d) => _p.seek(d);
  @override
  Future<void> setRate(double r) => _p.setPlaybackRate(r);
  @override
  Future<void> setLoop(bool on) =>
      _p.setReleaseMode(on ? ReleaseMode.loop : ReleaseMode.stop);
  @override
  Future<void> setVolume(double v) => _p.setVolume(v.clamp(0, 1));
  @override
  Future<void> dispose() => _p.dispose();
  @override
  Stream<Duration> get position => _p.onPositionChanged;
  @override
  Stream<Duration> get duration => _p.onDurationChanged;
  @override
  Stream<void> get completed => _p.onPlayerComplete;
}

/// What comes after a sound ends.
enum NpRepeat {
  off('Дальше по списку', 'в конце списка — стоп'),
  all('Повтор списка', 'список по кругу'),
  one('Повтор одного', 'одно и то же по кругу');

  final String label, hint;
  const NpRepeat(this.label, this.hint);
}

/// One sound of the queue: the file is made when it is first played.
class NpTrack {
  final Attachment attachment;

  /// The note it is from (title shown under the name).
  final String from;
  final String? noteId;
  String? path;
  NpTrack(this.attachment, {this.from = '', this.noteId, this.path});
}

/// One sound for the whole app: starting another stops the one playing,
/// a video pauses it, and it goes on when the note is left, with a small
/// bar at the bottom of the screen and a full player behind it.
class NowPlaying extends ChangeNotifier {
  NowPlaying._();
  static final instance = NowPlaying._();

  /// Made when the first sound plays.
  @visibleForTesting
  static SoundPlayer Function() makePlayer = _RealSound.new;

  /// A player for another part of the app (reading aloud).
  static SoundPlayer newPlayer() => makePlayer();

  /// Silences the reading aloud: one sound for the whole app.
  Future<void> Function()? quiet;

  /// Makes a playable file of a sound (decrypts it); set once unlocked.
  Future<String> Function(Attachment)? opener;

  /// The open vault: where long sounds were left, own marks. Null while
  /// locked: nothing is kept then.
  Vault? vault;

  SoundPlayer? _p;
  final _subs = <StreamSubscription<Object?>>[];
  final _rnd = math.Random();

  List<NpTrack> _queue = const [];
  int _index = 0;
  NpTrack? get track => _queue.isEmpty ? null : _queue[_index];
  Attachment? get current => track?.attachment;
  List<NpTrack> get queue => List.unmodifiable(_queue);

  /// The note's title, shown in the bar.
  String get from => track?.from ?? '';

  bool playing = false;
  bool get started => current != null;
  Duration position = Duration.zero, duration = Duration.zero;
  double rate = 1;
  NpRepeat repeat = NpRepeat.off;
  bool shuffle = false;

  /// Round and round: one sound alone, or the whole list.
  bool get loop => repeat != NpRepeat.off;

  /// The piece played round and round, A to B.
  Duration? a, b;

  /// Went on from here (a long sound left before), for «С НАЧАЛА».
  Duration? resumedFrom;

  /// More than one in the queue: "Играть все".
  bool get isQueue => _queue.length > 1;
  int get queueIndex => _index;
  int get queueLength => _queue.length;

  /// Sound tiles on screen, by attachment: the bottom bar hides while the
  /// tile of what plays is in sight.
  final _shown = <String, int>{};
  bool get tileShown =>
      _shown.containsKey(bigPlayer) || (_shown[current?.id] ?? 0) > 0;

  /// The big player is open: no bar under it.
  static const bigPlayer = '*player';
  void show(String id) {
    _shown[id] = (_shown[id] ?? 0) + 1;
    // Called while a tile is built: listeners hear of it right after.
    scheduleMicrotask(notifyListeners);
  }

  void hide(String id) {
    final n = (_shown[id] ?? 1) - 1;
    n <= 0 ? _shown.remove(id) : _shown[id] = n;
    scheduleMicrotask(notifyListeners);
  }

  SoundPlayer _player() {
    if (_p != null) return _p!;
    final p = makePlayer();
    _subs
      ..add(p.position.listen(_moved))
      ..add(
        p.duration.listen((d) {
          duration = d;
          notifyListeners();
        }),
      )
      ..add(p.completed.listen((_) => _ended()));
    return _p = p;
  }

  int _lastKept = 0;
  int _skips = 0;

  /// Grows with each start: an older one still opening its file gives up.
  int _turn = 0;

  /// Silent since then though asked to play: another app took the sound
  /// (a call, a video elsewhere), and the player does not say so.
  DateTime? _still;
  bool _taken = false;

  void _watch(Duration d) {
    if (d != position) {
      _still = null;
      if (_taken) {
        // The call has ended: it went on by itself.
        _taken = false;
        playing = true;
      }
      return;
    }
    if (!playing || d == Duration.zero || d >= duration) return;
    final now = DateTime.now();
    _still ??= now;
    if (now.difference(_still!) > const Duration(seconds: 2)) {
      _still = null;
      _taken = true;
      playing = false;
      _remember();
    }
  }

  void _moved(Duration d) {
    if (_opening) return; // still of the one before
    _watch(d);
    position = d;
    final a = this.a, b = this.b;
    if (a != null && b != null && playing && d >= b) unawaited(seek(a));
    // Where a long sound is, now and then: the app may be closed any time.
    if ((d.inSeconds - _lastKept).abs() >= 15) {
      _lastKept = d.inSeconds;
      _remember();
    }
    notifyListeners();
  }

  /// Plays [queue] from [index]: one file, or all of a note's sounds.
  Future<void> play(
    List<(Attachment, String)> queue,
    int index, {
    String from = '',
    String? noteId,
  }) => playTracks([
    for (final (a, path) in queue)
      NpTrack(a, from: from, noteId: noteId, path: path),
  ], index);

  /// Plays these from [index]; files are made as each comes up.
  Future<void> playTracks(List<NpTrack> tracks, int index) async {
    _remember();
    _heard.clear();
    _back.clear();
    _soon.clear();
    _queue = [...tracks];
    _index = index.clamp(0, _queue.length - 1);
    if (shuffle && index < 0) _index = _rnd.nextInt(_queue.length);
    await _start();
  }

  bool _opening = false;

  Future<void> _start() async {
    final t = track;
    if (t == null) return;
    unawaited(quiet?.call());
    final turn = ++_turn;
    bool late() => turn != _turn;
    final p = _player();
    _opening = true;
    _taken = false;
    _still = null;
    _heard.add(t);
    _soon.remove(t);
    position = Duration.zero;
    duration = Duration.zero;
    a = b = null;
    resumedFrom = null;
    _fading = false;
    notifyListeners();
    var ok = false;
    try {
      await p.setVolume(1);
      t.path ??= await opener?.call(t.attachment);
      if (late()) return;
      if (t.path != null) {
        await p.setLoop(repeat == NpRepeat.one && !_sleepEndOfTrack);
        await p.play(t.path!);
        ok = true;
      }
    } catch (_) {
      // Not a sound the phone can play, or its file is gone.
      t.path = null;
    }
    if (late()) return;
    _opening = false;
    if (!ok) {
      if (opener != null) {
        Toasts.instance.show('Не играет: ${t.attachment.name}');
      }
      // Could not be opened (deleted, locked): the next one, unless none
      // of them can.
      if (++_skips >= _queue.length) {
        _skips = 0;
        playing = false;
        await p.stop();
        notifyListeners();
        return;
      }
      return _advance(byUser: false);
    }
    _skips = 0;
    if (rate != 1) await p.setRate(rate);
    playing = true;
    final at = vault?.media.resume[t.attachment.id];
    if (at != null && at > 0) {
      resumedFrom = Duration(milliseconds: at);
      await p.seek(resumedFrom!);
      position = resumedFrom!;
    }
    _lastKept = position.inSeconds;
    notifyListeners();
  }

  void _ended() {
    _forget();
    if (_sleepEndOfTrack) {
      _sleepEndOfTrack = false;
      playing = false;
      position = duration;
      notifyListeners();
      return;
    }
    if (repeat == NpRepeat.one) {
      unawaited(_start());
      return;
    }
    unawaited(_advance(byUser: false));
  }

  /// «Вразброс»: what was played already (each once a round), the way back,
  /// and what was asked to be next.
  final _heard = <NpTrack>{};
  final _back = <NpTrack>[];
  final _soon = <NpTrack>[];

  /// The next one: in order, at random, or round to the first.
  Future<void> _advance({required bool byUser}) async {
    final n = _queue.length;
    if (n == 0) return;
    if (shuffle && n > 1) {
      final now = _queue[_index];
      var left = [
        for (final t in _queue)
          if (!_heard.contains(t)) t,
      ];
      if (left.isEmpty && (byUser || repeat == NpRepeat.all)) {
        // All were played: a new round.
        _heard.clear();
        left = [
          for (final t in _queue)
            if (t != now) t,
        ];
      }
      if (left.isNotEmpty) {
        _back.add(now);
        _index = _queue.indexOf(
          _soon.where(_queue.contains).firstOrNull ??
              left[_rnd.nextInt(left.length)],
        );
        return _start();
      }
      playing = false;
      position = duration;
      notifyListeners();
      return;
    }
    if (_index + 1 < n) {
      _index++;
      return _start();
    }
    if (repeat == NpRepeat.all || byUser) {
      _index = 0;
      return _start();
    }
    playing = false;
    position = duration;
    notifyListeners();
  }

  Future<void> next() async {
    _remember();
    await _advance(byUser: true);
  }

  /// Back to the start of this one; at its start, the one before.
  Future<void> previous() async {
    if (position > const Duration(seconds: 3) || _queue.length < 2) {
      return seek(Duration.zero);
    }
    _remember();
    // In a shuffle: the one really played before.
    while (shuffle && _back.isNotEmpty) {
      final i = _queue.indexOf(_back.removeLast());
      if (i < 0) continue;
      _index = i;
      return _start();
    }
    _index = (_index - 1 + _queue.length) % _queue.length;
    await _start();
  }

  Future<void> jump(int i) async {
    if (i < 0 || i >= _queue.length) return;
    _remember();
    _index = i;
    await _start();
  }

  bool isPlaying(String id) => playing && current?.id == id;

  Future<void> toggle() async {
    final p = _p;
    if (p == null || current == null || _opening) return;
    _still = null;
    _taken = false;
    if (playing) {
      await p.pause();
      playing = false;
      _remember();
    } else if (duration > Duration.zero && position >= duration) {
      // Played to the end: from the start again.
      await _start();
      return;
    } else if (track!.path == null) {
      // Its file is gone (the app was locked) or never opened.
      await _start();
      return;
    } else {
      unawaited(quiet?.call());
      await p.resume();
      playing = true;
    }
    notifyListeners();
  }

  /// A video starts: the sound waits.
  Future<void> pause() async {
    unawaited(quiet?.call());
    if (!playing) return;
    await _p?.pause();
    playing = false;
    _remember();
    notifyListeners();
  }

  Future<void> stop() async {
    _remember();
    _turn++;
    _opening = _taken = false;
    playing = false;
    _queue = const [];
    await _p?.stop();
    a = b = null;
    cancelSleep();
    position = duration = Duration.zero;
    notifyListeners();
  }

  Future<void> seek(Duration d) async {
    if (d < Duration.zero) d = Duration.zero;
    if (duration > Duration.zero && d > duration) d = duration;
    await _p?.seek(d);
    position = d;
    notifyListeners();
  }

  Future<void> seekBy(Duration by) => seek(position + by);

  Future<void> setRate(double r) async {
    rate = r;
    notifyListeners();
    await _p?.setRate(r);
  }

  /// The old round button of a sound: one alone, or the whole list.
  Future<void> setLoop(bool on) =>
      setRepeat(on ? (isQueue ? NpRepeat.all : NpRepeat.one) : NpRepeat.off);

  Future<void> setRepeat(NpRepeat r) async {
    repeat = r;
    notifyListeners();
    await _p?.setLoop(r == NpRepeat.one && !_sleepEndOfTrack);
  }

  void setShuffle(bool on) {
    shuffle = on;
    _back.clear();
    _heard
      ..clear()
      ..addAll([?track]);
    notifyListeners();
  }

  /// A at the first tap, B at the second, off at the third.
  void abStep() {
    if (a == null) {
      a = position;
    } else if (b == null && position > a!) {
      b = position;
    } else {
      a = b = null;
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ the queue

  /// After the one playing: «Играть следующим».
  void playNext(List<NpTrack> tracks) {
    if (_queue.isEmpty) {
      unawaited(playTracks(tracks, 0));
      return;
    }
    _queue = [..._queue]..insertAll(_index + 1, tracks);
    _soon.insertAll(0, tracks);
    notifyListeners();
  }

  /// At the end: «В очередь».
  void addToQueue(List<NpTrack> tracks) {
    if (_queue.isEmpty) {
      unawaited(playTracks(tracks, 0));
      return;
    }
    _queue = [..._queue, ...tracks];
    notifyListeners();
  }

  void removeAt(int i) {
    if (i < 0 || i >= _queue.length) return;
    if (i == _index) {
      if (_queue.length == 1) {
        unawaited(stop());
        return;
      }
      _queue = [..._queue]..removeAt(i);
      if (_index >= _queue.length) _index = 0;
      unawaited(_start());
      return;
    }
    _queue = [..._queue]..removeAt(i);
    if (i < _index) _index--;
    notifyListeners();
  }

  /// Moves a queued sound from [from] to [to] (the index it gets).
  void move(int from, int to) {
    final l = [..._queue];
    final t = l.removeAt(from);
    l.insert(to.clamp(0, l.length), t);
    final cur = _queue[_index];
    _queue = l;
    _index = l.indexOf(cur);
    notifyListeners();
  }

  /// The app is locked: the files made for playing are gone; what plays
  /// goes on to its end.
  void lockUp() {
    _remember();
    vault = null;
    opener = null;
    for (final t in _queue) {
      t.path = null;
    }
    notifyListeners();
  }

  /// Sounds deleted from their notes leave the queue; [alive] says which
  /// files are still there.
  void keepOnly(Set<String> alive) {
    if (_queue.every((t) => alive.contains(t.attachment.id))) return;
    final now = track!;
    final left = [
      for (final t in _queue)
        if (alive.contains(t.attachment.id)) t,
    ];
    if (left.contains(now)) {
      _queue = left;
      _index = left.indexOf(now);
      notifyListeners();
    } else {
      unawaited(stop());
    }
  }

  // -------------------------------------------------------- the sleep timer

  DateTime? _sleepAt;
  bool _sleepEndOfTrack = false;
  bool _fading = false;
  Timer? _sleepTick;

  /// Minutes left of the sleep timer, or null.
  Duration? get sleepLeft {
    final at = _sleepAt;
    if (at == null) return null;
    final d = at.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  bool get sleepEndOfTrack => _sleepEndOfTrack;
  bool get sleepOn => _sleepAt != null || _sleepEndOfTrack;

  /// Stops in [after]; the last 8 seconds go quieter and quieter.
  void sleepIn(Duration after) {
    cancelSleep();
    _sleepAt = DateTime.now().add(after);
    _sleepTick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final left = sleepLeft;
      if (left == null) return;
      if (left <= const Duration(seconds: 8) && playing) {
        _fading = true;
        unawaited(_p?.setVolume(left.inMilliseconds / 8000));
      }
      if (left == Duration.zero) {
        // Paused first: the volume comes back only in silence.
        unawaited(pause().whenComplete(cancelSleep));
        _sleepTick?.cancel();
        _sleepTick = null;
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void sleepAtEndOfTrack() {
    cancelSleep();
    _sleepEndOfTrack = true;
    // A sound repeated by the player itself would never end.
    unawaited(_p?.setLoop(false));
    notifyListeners();
  }

  void cancelSleep() {
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleepAt = null;
    if (_sleepEndOfTrack && repeat == NpRepeat.one) {
      unawaited(_p?.setLoop(true));
    }
    _sleepEndOfTrack = false;
    if (_fading) {
      _fading = false;
      unawaited(_p?.setVolume(1));
    }
    notifyListeners();
  }

  // ------------------------------------------------- kept in the vault

  /// A long sound (over 3 minutes) goes on where it was left; in a list,
  /// one over 10: a song there starts from its beginning.
  void _remember() {
    final v = vault, t = track;
    if (v == null || t == null) return;
    final id = t.attachment.id;
    final long = duration >= Duration(minutes: isQueue ? 10 : 3);
    final p = position;
    final keep =
        long &&
        p > const Duration(seconds: 10) &&
        p < duration - const Duration(seconds: 10);
    final was = v.media.resume[id];
    if (keep) {
      if (was != null && (was - p.inMilliseconds).abs() < 3000) return;
      v.media.resume[id] = p.inMilliseconds;
      // For «Продолжить»: a long one, not every song.
      if (was == null && duration >= const Duration(minutes: 10)) {
        if (v.get(t.noteId ?? '') case final n?) addRecent(v, n, file: id);
      }
    } else if (long && was != null) {
      v.media.resume.remove(id);
    } else {
      return;
    }
    unawaited(v.saveMedia());
  }

  void _forget() {
    final v = vault, t = track;
    if (v == null || t == null) return;
    if (v.media.resume.remove(t.attachment.id) != null) {
      unawaited(v.saveMedia());
    }
  }

  List<int> get marks => vault?.media.marks[current?.id] ?? const [];

  /// A mark at this moment; two taps on one moment are one mark.
  Future<bool> addMark() async {
    final v = vault, id = current?.id;
    if (v == null || id == null) return false;
    final ms = position.inMilliseconds;
    final l = [...marks];
    if (l.any((m) => (m - ms).abs() < 1500)) return false;
    v.media.marks[id] = l
      ..add(ms)
      ..sort();
    await v.saveMedia();
    notifyListeners();
    return true;
  }

  Future<void> removeMark(int ms) async {
    final v = vault, id = current?.id;
    if (v == null || id == null) return;
    final l = [...marks]..remove(ms);
    l.isEmpty ? v.media.marks.remove(id) : v.media.marks[id] = l;
    await v.saveMedia();
    notifyListeners();
  }

  @visibleForTesting
  Future<void> reset() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    await _p?.dispose();
    _p = null;
    _queue = const [];
    _shown.clear();
    _heard.clear();
    _back.clear();
    _soon.clear();
    _opening = _taken = false;
    playing = false;
    rate = 1;
    repeat = NpRepeat.off;
    shuffle = false;
    a = b = null;
    vault = null;
    opener = null;
    cancelSleep();
    position = duration = Duration.zero;
  }
}

/// The screen above a bar at the bottom: the bar has the phone's own buttons
/// under it already, so the screen leaves no second gap for them.
Widget aboveBar(
  BuildContext context, {
  required bool bar,
  required Widget child,
}) {
  final mq = MediaQuery.of(context);
  return MediaQuery(
    data: bar ? mq.removePadding(removeBottom: true) : mq,
    child: child,
  );
}

/// Whether the keyboard is up: a bar at the bottom would hide behind it and
/// leave a gap of its own height above it.
bool typing(BuildContext context) =>
    MediaQuery.viewInsetsOf(context).bottom > 0;

/// The bar at the bottom of every screen while a sound plays whose tile is
/// out of sight: its name, where it is from, pause and stop.
class NowPlayingBar extends StatelessWidget {
  final Widget child;

  /// Opens the big player; a tap on the name.
  final VoidCallback? onOpen;

  /// While locked: no name of what plays, and nothing opens.
  final bool private;
  const NowPlayingBar({
    super.key,
    required this.child,
    this.onOpen,
    this.private = false,
  });

  @override
  Widget build(BuildContext context) {
    final np = NowPlaying.instance;
    return ListenableBuilder(
      listenable: np,
      builder: (context, _) {
        final a = np.current;
        final show = a != null && !np.tileShown && !typing(context);
        return Column(
          children: [
            Expanded(
              child: aboveBar(context, bar: show, child: child),
            ),
            if (show)
              Material(
                key: const Key('nowPlayingBar'),
                color: NColors.panel,
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 52,
                    child: Row(
                      children: [
                        IconButton(
                          key: const Key('nowPlayingToggle'),
                          icon: Icon(
                            np.playing ? Icons.pause_circle : Icons.play_circle,
                            color: NColors.yellow,
                            size: 30,
                          ),
                          onPressed: np.toggle,
                        ),
                        Expanded(
                          child: GestureDetector(
                            key: const Key('nowPlayingOpen'),
                            behavior: HitTestBehavior.opaque,
                            onTap: private ? null : onOpen,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  private
                                      ? 'Играет звук'
                                      : a.name.replaceFirst(
                                          RegExp(r'\.\w+$'),
                                          '',
                                        ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14),
                                ),
                                Text(
                                  [
                                    if (np.from.isNotEmpty && !private) np.from,
                                    if (np.isQueue)
                                      '${np.queueIndex + 1} из ${np.queueLength}',
                                  ].join(' · '),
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
                        if (!private && onOpen != null)
                          IconButton(
                            key: const Key('nowPlayingExpand'),
                            icon: const Icon(Icons.expand_less),
                            onPressed: onOpen,
                          ),
                        IconButton(
                          // No tooltip: this bar is above the navigator's
                          // overlay, which tooltips need.
                          key: const Key('nowPlayingStop'),
                          icon: const Icon(Icons.close),
                          onPressed: np.stop,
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
