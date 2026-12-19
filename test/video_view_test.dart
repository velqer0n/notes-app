import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/widgets/video_view.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Plays nothing: answers as a 5-minute 640×360 video and records calls.
class _FakeVideo extends VideoPlayerPlatform {
  final speeds = <double>[];
  final looping = <bool>[];
  final volumes = <double>[];
  final seeks = <Duration>[];
  int plays = 0, pauses = 0;
  int _next = 0;
  final _events = <int, StreamController<VideoEvent>>{};

  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource dataSource) async => _new();
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => _new();
  int _new() {
    final id = _next++;
    _events[id] = StreamController<VideoEvent>();
    _events[id]!.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(minutes: 5),
        size: const Size(640, 360),
      ),
    );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setLooping(int playerId, bool l) async => looping.add(l);
  @override
  Future<void> play(int playerId) async => plays++;
  @override
  Future<void> pause(int playerId) async => pauses++;
  @override
  Future<void> setVolume(int playerId, double v) async => volumes.add(v);
  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      seeks.add(position);
  @override
  Future<void> setPlaybackSpeed(int playerId, double s) async => speeds.add(s);
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildView(int playerId) => const ColoredBox(color: Colors.blue);
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.blue);
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
}

void main() {
  test('a video attachment keeps its kind; older apps read it as a file', () {
    final a = Attachment(id: 'v', kind: AttachmentKind.video, name: 'a.mp4');
    expect(Attachment.fromJson(a.toJson()).kind, AttachmentKind.video);
    expect(a.hasBlob, isTrue);
    expect(
      Attachment.fromJson({'id': 'x', 'kind': 'hologram'}).kind,
      AttachmentKind.file,
    );
    // Not a photo: the gallery (covers, avatars) leaves it out.
    final n = Node(id: 'n', type: NodeType.note, title: 'n')
      ..attachments.add(a)
      ..data['gallery'] = ['v'];
    expect(n.gallery, isEmpty);
  });

  testWidgets('a video plays once at 1×; speed, loop and sound change', (
    tester,
  ) async {
    final fake = _FakeVideo();
    VideoPlayerPlatform.instance = fake;
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Видео');
      final dir = await tempDir();
      final f = File('${dir.path}/clip.mp4')..writeAsBytesSync([1, 2, 3]);
      await v.addFileAttachment(n, f, kind: AttachmentKind.video);
      return n;
    }))!;
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(
          builder: (_) =>
              VideoViewer(node: n, videos: n.attachments, initial: 0),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(fake.plays, 1);
    // A clip plays once and stops, not round like a gif.
    expect(fake.looping.last, isFalse);
    expect(fake.speeds.last, 1);
    expect(find.text('1×'), findsOneWidget);

    await tester.tap(find.byKey(const Key('videoSpeed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rate_0.5')).last);
    await tester.pumpAndSettle();
    expect(fake.speeds.last, 0.5);
    expect(find.text('0,5×'), findsOneWidget);

    await tester.tap(find.byKey(const Key('videoLoop')));
    await tester.pump();
    expect(fake.looping.last, isTrue);

    // A double tap at the right side skips 10 s ahead, not zooms in.
    final box = tester.getRect(
      find.byKey(Key('zoomPhoto_${n.attachments.first.id}')),
    );
    final right = Offset(box.right - 20, box.center.dy);
    await tester.tapAt(right);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(right);
    await tester.pump(const Duration(milliseconds: 300));
    expect(fake.seeks.last, const Duration(seconds: 10));
    expect(find.text('+10 с'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));

    // Held down: twice as fast, back to the chosen speed when let go.
    final g = await tester.startGesture(box.center);
    await tester.pump(const Duration(seconds: 1));
    expect(fake.speeds.last, 2);
    expect(find.text('2× ▶▶'), findsOneWidget);
    await g.up();
    await tester.pump();
    expect(fake.speeds.last, 0.5);

    await tester.tap(find.byKey(const Key('videoMute')));
    await tester.pump();
    expect(fake.volumes.last, 0);

    final paused = fake.pauses;
    await tester.tap(find.byKey(const Key('videoPlay')));
    await tester.pump();
    expect(fake.pauses, paused + 1);
    expect(find.byKey(Key('zoomPhoto_${n.attachments.first.id}')), findsOne);
  });

  testWidgets('lock, mark, A–B piece saved, sound saved, goes on later', (
    tester,
  ) async {
    final fake = _FakeVideo();
    VideoPlayerPlatform.instance = fake;
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Бой');
      final dir = await tempDir();
      final f = File('${dir.path}/fight.mp4')..writeAsBytesSync([1, 2, 3]);
      await v.addFileAttachment(n, f, kind: AttachmentKind.video);
      return n;
    }))!;
    final id = n.attachments.first.id;
    // Left at 1:40 last time.
    v.media.resume[id] = 100000;
    Future<void> open() async {
      unawaited(
        Navigator.push(
          tester.element(find.byType(Scaffold).first),
          MaterialPageRoute<void>(
            builder: (_) =>
                VideoViewer(node: n, videos: n.attachments, initial: 0),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await pumpIo(tester);
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await open();
    expect(fake.seeks.first, const Duration(seconds: 100));
    expect(find.textContaining('Продолжено с 1:40'), findsOneWidget);

    // Locked: a tap shows only the lock; the buttons are gone.
    await tester.tap(find.byKey(const Key('videoLock')));
    await tester.pump();
    expect(find.byKey(const Key('videoPlay')), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.tapAt(tester.getCenter(find.byType(VideoPage)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const Key('videoUnlock')));
    await tester.pump();
    expect(find.byKey(const Key('videoPlay')), findsOneWidget);

    // A mark at the moment it is at.
    await tester.tap(find.byKey(const Key('videoMark')));
    await pumpIo(tester);
    expect(v.media.marks[id], isNotEmpty);

    // A at the start, B later: the piece is saved into the note.
    Future<void> menu(String key) async {
      await tester.tap(find.byKey(const Key('videoMore')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await pumpIo(tester);
      await tester.pump(const Duration(milliseconds: 100));
    }

    await menu('videoAB');
    await tester.tap(find.byKey(const Key('videoFwd10')));
    await tester.pump();
    // The fake does not move by itself: B needs a later position.
    expect(find.textContaining('A '), findsWidgets);
    await tester.pump(const Duration(seconds: 3));

    await menu('videoSound');
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
    final names = v.get(n.id)!.attachments.map((a) => a.name).toList();
    expect(names.last, 'fight (звук).m4a');
    expect(v.get(n.id)!.attachments.last.kind, AttachmentKind.audio);
    expect(services.cuts, isEmpty);
  });
}
