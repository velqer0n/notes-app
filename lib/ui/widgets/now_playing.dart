import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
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
  Future<void> dispose();
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<void> get completed;
}

class _RealSound implements SoundPlayer {
  final _p = AudioPlayer();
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
  Future<void> dispose() => _p.dispose();
  @override
  Stream<Duration> get position => _p.onPositionChanged;
  @override
  Stream<Duration> get duration => _p.onDurationChanged;
  @override
  Stream<void> get completed => _p.onPlayerComplete;
}

/// One sound for the whole app: starting another stops the one playing,
/// a video pauses it, and it goes on when the note is left, with a small
/// bar at the bottom of the screen to pause or stop it.
class NowPlaying extends ChangeNotifier {
  NowPlaying._();
  static final instance = NowPlaying._();

  /// Made when the first sound plays.
  @visibleForTesting
  static SoundPlayer Function() makePlayer = _RealSound.new;

  SoundPlayer? _p;
  final _subs = <StreamSubscription<Object?>>[];

  /// What plays (or played last), with the files of the queue.
  List<(Attachment, String)> _queue = const [];
  int _index = 0;
  Attachment? get current => _queue.isEmpty ? null : _queue[_index].$1;

  /// The note's title, shown in the bar.
  String from = '';

  bool playing = false;
  bool get started => current != null;
  Duration position = Duration.zero, duration = Duration.zero;
  double rate = 1;
  bool loop = false;

  /// More than one in the queue: "Играть все".
  bool get isQueue => _queue.length > 1;
  int get queueIndex => _index;
  int get queueLength => _queue.length;

  /// Sound tiles on screen, by attachment: the bottom bar hides while the
  /// tile of what plays is in sight.
  final _shown = <String, int>{};
  bool get tileShown => (_shown[current?.id] ?? 0) > 0;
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
      ..add(
        p.position.listen((d) {
          position = d;
          notifyListeners();
        }),
      )
      ..add(
        p.duration.listen((d) {
          duration = d;
          notifyListeners();
        }),
      )
      ..add(p.completed.listen((_) => _ended()));
    return _p = p;
  }

  /// Plays [queue] from [index]: one file, or all of a note's sounds.
  Future<void> play(
    List<(Attachment, String)> queue,
    int index, {
    String from = '',
  }) async {
    _queue = queue;
    _index = index;
    this.from = from;
    await _start();
  }

  Future<void> _start() async {
    final p = _player();
    position = Duration.zero;
    duration = Duration.zero;
    await p.setLoop(loop && !isQueue);
    await p.play(_queue[_index].$2);
    if (rate != 1) await p.setRate(rate);
    playing = true;
    notifyListeners();
  }

  void _ended() {
    if (_index + 1 < _queue.length) {
      _index++;
      unawaited(_start());
      return;
    }
    if (isQueue && loop) {
      _index = 0;
      unawaited(_start());
      return;
    }
    playing = false;
    position = duration;
    notifyListeners();
  }

  bool isPlaying(String id) => playing && current?.id == id;

  Future<void> toggle() async {
    final p = _p;
    if (p == null || current == null) return;
    if (playing) {
      await p.pause();
      playing = false;
    } else if (duration > Duration.zero && position >= duration) {
      // Played to the end: from the start again.
      await _start();
      return;
    } else {
      await p.resume();
      playing = true;
    }
    notifyListeners();
  }

  /// A video starts: the sound waits.
  Future<void> pause() async {
    if (!playing) return;
    await _p?.pause();
    playing = false;
    notifyListeners();
  }

  Future<void> stop() async {
    await _p?.stop();
    playing = false;
    _queue = const [];
    position = duration = Duration.zero;
    notifyListeners();
  }

  Future<void> seek(Duration d) async {
    await _p?.seek(d);
    position = d;
    notifyListeners();
  }

  Future<void> setRate(double r) async {
    rate = r;
    notifyListeners();
    await _p?.setRate(r);
  }

  Future<void> setLoop(bool on) async {
    loop = on;
    notifyListeners();
    await _p?.setLoop(on && !isQueue);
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
    playing = false;
    rate = 1;
    loop = false;
    position = duration = Duration.zero;
  }
}

/// The bar at the bottom of every screen while a sound plays whose tile is
/// out of sight: its name, where it is from, pause and stop.
class NowPlayingBar extends StatelessWidget {
  final Widget child;
  const NowPlayingBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final np = NowPlaying.instance;
    return ListenableBuilder(
      listenable: np,
      builder: (context, _) {
        final a = np.current;
        final show = a != null && !np.tileShown;
        return Column(
          children: [
            Expanded(child: child),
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
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.name.replaceFirst(RegExp(r'\.\w+$'), ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                              Text(
                                [
                                  if (np.from.isNotEmpty) np.from,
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
