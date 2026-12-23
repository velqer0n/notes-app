import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';

import '../ui/widgets/now_playing.dart';

/// The notification-shade and lock-screen controls (and headphone buttons)
/// of [NowPlaying]: they keep a sound going with the screen off.
class NottyAudioHandler extends BaseAudioHandler with SeekHandler {
  final NowPlaying np;
  NottyAudioHandler(this.np) {
    np.addListener(_sync);
  }

  String? _item;
  (bool, String?, double, int)? _state;
  int _posMs = 0;
  DateTime _at = DateTime.now();

  /// Called on every change of the player; only what the system shows is
  /// sent, and the position only when it jumped (the system counts it on
  /// by itself while playing).
  void _sync() {
    final t = np.current;
    // While locked, the name of what plays stays hidden here too.
    final private = np.vault == null;
    final title = t == null
        ? null
        : private
        ? 'Звук'
        : t.name.replaceFirst(RegExp(r'\.\w+$'), '');
    final itemKey = '${t?.id}|$title|${np.duration.inSeconds}';
    if (t != null && itemKey != _item) {
      _item = itemKey;
      mediaItem.add(
        MediaItem(
          id: t.id,
          title: title!,
          album: private || np.from.isEmpty ? 'Notty' : np.from,
          duration: np.duration > Duration.zero ? np.duration : null,
        ),
      );
    }
    final pos = np.position.inMilliseconds;
    final expected = np.playing
        ? _posMs +
              (DateTime.now().difference(_at).inMilliseconds * np.rate).round()
        : _posMs;
    final jumped = (pos - expected).abs() > 1500;
    final state = (np.playing, t?.id, np.rate, np.repeat.index);
    if (state == _state && !jumped) return;
    _state = state;
    _posMs = pos;
    _at = DateTime.now();
    playbackState.add(
      PlaybackState(
        controls: [
          if (np.isQueue) MediaControl.skipToPrevious,
          MediaControl.rewind,
          np.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.fastForward,
          if (np.isQueue) MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: np.isQueue
            ? const [0, 2, 4]
            : const [1, 2, 3],
        processingState: t == null
            ? AudioProcessingState.idle
            : AudioProcessingState.ready,
        playing: np.playing,
        updatePosition: np.position,
        speed: np.rate,
        repeatMode: switch (np.repeat) {
          NpRepeat.off => AudioServiceRepeatMode.none,
          NpRepeat.all => AudioServiceRepeatMode.all,
          NpRepeat.one => AudioServiceRepeatMode.one,
        },
      ),
    );
  }

  @override
  Future<void> play() async {
    if (!np.playing) await np.toggle();
  }

  @override
  Future<void> pause() => np.pause();

  @override
  Future<void> stop() async {
    await np.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => np.seek(position);

  @override
  Future<void> skipToNext() => np.next();

  @override
  Future<void> skipToPrevious() => np.previous();

  @override
  Future<void> fastForward() => np.seekBy(const Duration(seconds: 10));

  @override
  Future<void> rewind() => np.seekBy(const Duration(seconds: -10));

  @override
  Future<void> setSpeed(double speed) => np.setRate(speed);
}

/// Starts the shade controls; the app works without them (in tests, or if
/// the system refuses).
Future<void> startAudioService() async {
  try {
    await AudioService.init(
      builder: () => NottyAudioHandler(NowPlaying.instance),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.notty.audio',
        androidNotificationChannelName: 'Звук',
        androidNotificationIcon: 'drawable/ic_notification',
        androidStopForegroundOnPause: false,
      ),
    ).timeout(const Duration(seconds: 5));
    // Headphones pulled out: no sound out loud.
    final session = await AudioSession.instance;
    session.becomingNoisyEventStream.listen((_) => NowPlaying.instance.pause());
  } catch (_) {}
}
