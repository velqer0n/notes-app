import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/now_playing.dart';

/// Records what it was asked; "ends" a file when told to.
class _FakeSound implements SoundPlayer {
  final played = <String>[];
  final calls = <String>[];
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  void end() => _done.add(null);

  @override
  Future<void> play(String path) async => played.add(path);
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> stop() async => calls.add('stop');
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setRate(double r) async => calls.add('rate $r');
  @override
  Future<void> setLoop(bool on) async => calls.add('loop $on');
  @override
  Future<void> dispose() async {}
  @override
  Stream<Duration> get position => _pos.stream;
  @override
  Stream<Duration> get duration => _dur.stream;
  @override
  Stream<void> get completed => _done.stream;
}

Attachment _a(String id) =>
    Attachment(id: id, kind: AttachmentKind.audio, name: '$id.mp3');

void main() {
  late _FakeSound fake;
  final np = NowPlaying.instance;
  setUp(() async {
    await np.reset();
    fake = _FakeSound();
    NowPlaying.makePlayer = () => fake;
  });

  test('one sound at a time: a new one takes the place of the old', () async {
    await np.play([(_a('banka'), '/b.mp3')], 0);
    expect(np.isPlaying('banka'), isTrue);
    await np.play([(_a('getsuga'), '/g.mp3')], 0);
    expect(np.isPlaying('banka'), isFalse);
    expect(np.isPlaying('getsuga'), isTrue);
    // Still one player, not two playing over each other.
    expect(fake.played, ['/b.mp3', '/g.mp3']);
  });

  test('«Играть все» goes on to the next sound when one ends', () async {
    await np.play([
      (_a('1'), '/1.mp3'),
      (_a('2'), '/2.mp3'),
      (_a('3'), '/3.mp3'),
    ], 0);
    fake.end();
    await Future<void>.delayed(Duration.zero);
    fake.end();
    await Future<void>.delayed(Duration.zero);
    expect(fake.played, ['/1.mp3', '/2.mp3', '/3.mp3']);
    expect(np.queueIndex, 2);
    fake.end();
    await Future<void>.delayed(Duration.zero);
    // The last one ended: nothing more.
    expect(np.playing, isFalse);
    expect(fake.played, hasLength(3));
  });

  test(
    'a video pauses the sound; the bar hides while its tile shows',
    () async {
      await np.play([(_a('x'), '/x.mp3')], 0);
      np.show('x');
      expect(np.tileShown, isTrue);
      np.hide('x');
      expect(np.tileShown, isFalse);
      await np.pause();
      expect(np.playing, isFalse);
      expect(fake.calls, contains('pause'));
      await np.toggle();
      expect(np.playing, isTrue);
    },
  );
}
