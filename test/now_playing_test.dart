import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/now_playing.dart';

import 'helpers.dart';

/// Records what it was asked; "ends" a file when told to.
class _FakeSound implements SoundPlayer {
  final played = <String>[];
  final calls = <String>[];
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  void end() => _done.add(null);

  @override
  Future<void> play(String path) async {
    if (bad.contains(path)) throw StateError('no such sound');
    played.add(path);
  }

  final bad = <String>{};
  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> stop() async => calls.add('stop');
  final seeks = <Duration>[];
  @override
  Future<void> seek(Duration d) async => seeks.add(d);
  void at(Duration d) => _pos.add(d);
  void long(Duration d) => _dur.add(d);
  @override
  Future<void> setRate(double r) async => calls.add('rate $r');
  @override
  Future<void> setLoop(bool on) async => calls.add('loop $on');
  final volumes = <double>[];
  @override
  Future<void> setVolume(double v) async => volumes.add(v);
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

  Future<void> tick() => Future<void>.delayed(Duration.zero);
  List<NpTrack> three() => [
    for (final id in ['1', '2', '3']) NpTrack(_a(id), path: '/$id.mp3'),
  ];

  test('repeat: the list goes round, or one sound again and again', () async {
    await np.setRepeat(NpRepeat.all);
    await np.playTracks(three(), 2);
    fake.end();
    await tick();
    expect(np.current?.id, '1');
    await np.setRepeat(NpRepeat.one);
    expect(fake.calls.last, 'loop true');
    fake.end();
    await tick();
    expect(np.current?.id, '1');
    expect(fake.played, ['/3.mp3', '/1.mp3', '/1.mp3']);
  });

  test('shuffle never plays the same one twice in a row', () async {
    np.setShuffle(true);
    await np.playTracks(three(), 0);
    for (var i = 0; i < 10; i++) {
      final was = np.current!.id;
      await np.next();
      expect(np.current!.id, isNot(was));
    }
  });

  test('the queue: next, at the end, out, moved; what plays stays', () async {
    await np.playTracks(three(), 0);
    np.playNext([NpTrack(_a('n'), path: '/n.mp3')]);
    np.addToQueue([NpTrack(_a('e'), path: '/e.mp3')]);
    expect(
      [for (final t in np.queue) t.attachment.id],
      ['1', 'n', '2', '3', 'e'],
    );
    np.move(4, 0);
    expect(np.current!.id, '1');
    expect(np.queueIndex, 1);
    np.removeAt(0);
    expect(np.current!.id, '1');
    await np.next();
    expect(np.current!.id, 'n');
    // Taking out what plays goes on with the next one.
    np.removeAt(np.queueIndex);
    await tick();
    expect(np.current!.id, '2');
  });

  test('a file is made only when its turn comes', () async {
    final opened = <String>[];
    np.opener = (a) async {
      opened.add(a.id);
      return '/tmp/${a.id}';
    };
    await np.playTracks([
      for (final id in ['a', 'b']) NpTrack(_a(id)),
    ], 0);
    expect(opened, ['a']);
    fake.end();
    await tick();
    expect(opened, ['a', 'b']);
    expect(fake.played, ['/tmp/a', '/tmp/b']);
  });

  test('A–B plays the piece round and round', () async {
    await np.playTracks(three(), 0);
    fake.at(const Duration(seconds: 5));
    await tick();
    np.abStep();
    fake.at(const Duration(seconds: 9));
    await tick();
    np.abStep();
    expect(np.b, const Duration(seconds: 9));
    fake.at(const Duration(seconds: 9, milliseconds: 100));
    await tick();
    expect(fake.seeks.last, const Duration(seconds: 5));
    np.abStep();
    expect(np.a, isNull);
  });

  test('sleep timer: quieter at the end, then a pause', () async {
    await np.playTracks(three(), 0);
    np.sleepIn(const Duration(seconds: 2));
    expect(np.sleepOn, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 2700));
    expect(np.playing, isFalse);
    expect(np.sleepOn, isFalse);
    expect(fake.volumes.where((v) => v > 0 && v < 1), isNotEmpty);
    // The next play is loud again.
    await np.toggle();
    expect(fake.volumes.last, 1);
  });

  test('«в конце трека» stops after this one, not the list', () async {
    await np.playTracks(three(), 0);
    np.sleepAtEndOfTrack();
    fake.end();
    await tick();
    expect(np.playing, isFalse);
    expect(np.current!.id, '1');
    expect(np.sleepOn, isFalse);
    // Even with «повтор одного», which the player loops by itself.
    await np.setRepeat(NpRepeat.one);
    np.sleepAtEndOfTrack();
    expect(fake.calls.last, 'loop false');
    np.cancelSleep();
    expect(fake.calls.last, 'loop true');
  });

  test('a long sound goes on where it was left; marks are kept', () async {
    final (_, v) = await newVault();
    np.vault = v;
    final a = _a('lecture');
    await np.playTracks([NpTrack(a, path: '/l.mp3')], 0);
    fake.long(const Duration(minutes: 40));
    fake.at(const Duration(minutes: 12));
    await tick();
    expect(await np.addMark(), isTrue);
    expect(await np.addMark(), isFalse, reason: 'one moment, one mark');
    await np.pause();
    expect(
      v.media.resume['lecture'],
      const Duration(minutes: 12).inMilliseconds,
    );
    expect(v.media.marks['lecture'], [
      const Duration(minutes: 12).inMilliseconds,
    ]);

    await np.stop();
    await np.playTracks([NpTrack(a, path: '/l.mp3')], 0);
    expect(np.resumedFrom, const Duration(minutes: 12));
    expect(fake.seeks.last, const Duration(minutes: 12));
    // Heard to the end: from the start next time.
    fake.end();
    await tick();
    expect(v.media.resume.containsKey('lecture'), isFalse);
  });

  test('shuffle plays each once, then stops; back is what was heard', () async {
    np.setShuffle(true);
    await np.playTracks(three(), 0);
    fake.end();
    await tick();
    final second = np.current!.id;
    fake.end();
    await tick();
    expect(fake.played.toSet(), hasLength(3));
    fake.end();
    await tick();
    expect(np.playing, isFalse);
    expect(fake.played, hasLength(3));
    np.position = Duration.zero;
    await np.previous();
    expect(np.current!.id, second);
  });

  test('«Играть следующими» is next in a shuffle too', () async {
    np.setShuffle(true);
    await np.playTracks([
      for (var i = 0; i < 30; i++) NpTrack(_a('$i'), path: '/$i.mp3'),
    ], 0);
    np.playNext([NpTrack(_a('n'), path: '/n.mp3')]);
    fake.end();
    await tick();
    expect(np.current!.id, 'n');
  });

  test('a file that does not play is passed by', () async {
    fake.bad.add('/2.mp3');
    await np.playTracks(three(), 0);
    fake.end();
    await tick();
    await tick();
    expect(np.current!.id, '3');
    expect(np.playing, isTrue);
  });

  test('two quick «next»: the last one asked for plays', () async {
    final slow = Completer<String>();
    np.opener = (a) async => a.id == '2' ? slow.future : '/${a.id}.mp3';
    await np.playTracks([
      for (final id in ['1', '2', '3']) NpTrack(_a(id)),
    ], 0);
    final a = np.next();
    final b = np.next();
    slow.complete('/2.mp3');
    await Future.wait([a, b]);
    expect(np.current!.id, '3');
    expect(fake.played, ['/1.mp3', '/3.mp3']);
  });

  test('after a lock its files are made anew', () async {
    np.opener = (a) async => '/new_${a.id}.mp3';
    await np.playTracks(three(), 0);
    np.lockUp();
    np.opener = (a) async => '/new_${a.id}.mp3';
    await np.next();
    expect(fake.played.last, '/new_2.mp3');
  });

  test('a deleted sound leaves the queue, a playing one stops', () async {
    await np.playTracks(three(), 1);
    np.keepOnly({'2', '3'});
    expect(np.current!.id, '2');
    expect(np.queueLength, 2);
    np.keepOnly({'3'});
    expect(np.started, isFalse);
  });

  test('another app took the sound: shown paused, then goes on', () async {
    await np.playTracks(three(), 0);
    fake.long(const Duration(minutes: 1));
    fake.at(const Duration(seconds: 5));
    fake.at(const Duration(seconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    fake.at(const Duration(seconds: 5));
    await tick();
    expect(np.playing, isFalse);
    fake.at(const Duration(seconds: 6));
    await tick();
    expect(np.playing, isTrue);
  });

  test('a song of a list starts from its beginning', () async {
    final (_, v) = await newVault();
    np.vault = v;
    await np.playTracks(three(), 0);
    fake.long(const Duration(minutes: 4));
    fake.at(const Duration(minutes: 2));
    await tick();
    await np.next();
    expect(v.media.resume, isEmpty);
  });
}
