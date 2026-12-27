import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/lyrics.dart';
import 'package:notty/ui/widgets/audio_player.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/now_playing.dart';

import 'fakes.dart';
import 'helpers.dart';

class _Silent implements SoundPlayer {
  final played = <String>[];
  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _done = StreamController<void>.broadcast();
  @override
  Future<void> play(String path) async => played.add(path);
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setRate(double r) async {}
  @override
  Future<void> setLoop(bool on) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> dispose() async {}
  @override
  Stream<Duration> get position => _pos.stream;
  @override
  Stream<Duration> get duration => _dur.stream;
  @override
  Stream<void> get completed => _done.stream;
}

void main() {
  testWidgets('«Звуки»: play all, the big player, sleep, queue to playlist', (
    tester,
  ) async {
    final np = NowPlaying.instance;
    await np.reset();
    final fake = _Silent();
    NowPlaying.makePlayer = () => fake;
    addTearDown(np.reset);
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.resetPhysicalSize);

    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Блич OST');
      final dir = await tempDir();
      for (final name in ['Number One.mp3', 'Invasion.mp3', 'Бой (звук).m4a']) {
        final f = File('${dir.path}/$name')..writeAsBytesSync([1, 2, 3]);
        await v.addFileAttachment(n, f, kind: AttachmentKind.audio, name: name);
      }
      return n;
    }))!;
    final ids = [for (final a in v.get(n.id)!.attachments) a.id];

    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute<void>(builder: (_) => const GalleryHome()),
      ),
    );
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('galleryTabSounds')));
    await tester.pumpAndSettle();
    for (final id in ids) {
      expect(find.byKey(Key('soundTile_$id')), findsOneWidget);
    }
    // A sound taken out of a video has its own ready playlist.
    expect(find.byKey(const Key('playlistVideo')), findsOneWidget);

    await tester.tap(find.byKey(const Key('soundsPlayAll')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(np.current?.id, ids[0]);
    expect(np.queueLength, 3);
    // Only the one playing is made into a file.
    expect(fake.played, hasLength(1));

    // The bar opens the big player.
    await tester.tap(find.byKey(const Key('nowPlayingOpen')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audioTitle')), findsOneWidget);
    // The note it is in, as with a photo.
    await tester.tap(find.byKey(const Key('audioNotes')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('mediaNoteAdd')), findsOneWidget);
    Navigator.pop(tester.element(find.byKey(const Key('mediaNoteAdd'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Number One'), findsWidgets);
    expect(find.text('1 из 3'), findsOneWidget);
    // No bar under the big player.
    expect(find.byKey(const Key('nowPlayingBar')), findsNothing);
    // Another screen over the player: the bar says what plays.
    final over = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('поверх')),
    );
    unawaited(
      Navigator.push(tester.element(find.byKey(const Key('audioTitle'))), over),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nowPlayingBar')), findsOneWidget);
    Navigator.pop(tester.element(find.text('поверх')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nowPlayingBar')), findsNothing);

    await tester.tap(find.byKey(const Key('audioNext')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(np.current?.id, ids[1]);
    expect(fake.played, hasLength(2));

    await tester.tap(find.byKey(const Key('audioRepeat')));
    await tester.pump();
    expect(np.repeat, NpRepeat.all);

    await tester.tap(find.byKey(const Key('audioSleep')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sleep_30')));
    await tester.pumpAndSettle();
    expect(np.sleepOn, isTrue);
    expect(find.byKey(const Key('audioStatus')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audioSleep')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sleep_off')));
    await tester.pumpAndSettle();
    expect(np.sleepOn, isFalse);

    // The queue, kept as a playlist in its own order.
    await tester.tap(find.byKey(const Key('audioQueue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('queueRemove_2')));
    await tester.pumpAndSettle();
    expect(np.queueLength, 2);
    await tester.tap(find.byKey(const Key('queueSave')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('albumNew')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Для боя');
    await tester.pump();
    await tester.tap(find.byKey(const Key('promptOk')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final pl = v.media.albums.single;
    expect(pl.isPlaylist, isTrue);
    expect(pl.items.map((r) => r.att), [ids[0], ids[1]]);

    // Back in «Звуки»: the playlist is there; pick a sound to play next.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('playlistCard_Для боя')), findsOneWidget);
    await tester.longPress(find.byKey(Key('soundTile_${ids[2]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('soundsPickNext')));
    await tester.pumpAndSettle();
    expect(np.queue[np.queueIndex + 1].attachment.id, ids[2]);

    // A ready playlist follows the notes: what is deleted leaves it, the
    // queue too.
    await tester.ensureVisible(find.byKey(const Key('playlistVideo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('playlistVideo')));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('soundTile_${ids[2]}')), findsOneWidget);
    await io(tester, () => v.trashAttachment(v.get(n.id)!, ids[2]));
    await tester.pumpAndSettle();
    expect(find.byKey(Key('soundTile_${ids[2]}')), findsNothing);
    expect(np.queue.any((t) => t.attachment.id == ids[2]), isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // Ordered with the sort of the gallery; albums are searched.
    await tester.tap(find.byKey(const Key('galleryMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gallerySort_note')));
    await tester.pumpAndSettle();
    expect(find.text('Блич OST'), findsWidgets);
    await tester.tap(find.byKey(const Key('galleryTabAlbums')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('galleryMenu')), findsNothing);
    expect(find.byKey(const Key('albumSimilar')), findsOneWidget);
    await tester.tap(find.byTooltip('Поиск'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('gallerySearch')), 'нет');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не нашлось'), findsOneWidget);

    for (var i = 0; i < 5; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('a sound gets its text: paste, times by ear, line by line', (
    tester,
  ) async {
    final np = NowPlaying.instance;
    await np.reset();
    final fake = _Silent();
    NowPlaying.makePlayer = () => fake;
    addTearDown(np.reset);
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.resetPhysicalSize);

    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Банкай');
      final dir = await tempDir();
      final f = File('${dir.path}/b.mp3')..writeAsBytesSync([1, 2, 3]);
      await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.audio,
        name: 'Сэндзюмару.mp3',
      );
      return n;
    }))!;
    final a = v.get(n.id)!.attachments.single;
    unawaited(np.playTracks([NpTrack(a, from: 'Банкай', noteId: n.id)], 0));
    await pumpIo(tester);
    unawaited(openAudioPlayer(tester.element(find.byType(Scaffold).first)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audioAddText')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('lyricsField')),
      'Банкай\nКинсёку Сайгё Сэндзюмару',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('lyricsSyncStart')));
    await pumpUntil(tester, find.byKey(const Key('lyricsSyncTap')));
    await tester.pumpAndSettle();

    // By ear: tap as each line starts.
    fake._pos.add(const Duration(seconds: 2));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lyricsSyncTap')));
    await tester.pump();
    fake._pos.add(const Duration(seconds: 6));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lyricsSyncTap')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final text = (await tester.runAsync(() => v.readLyrics(v.get(n.id)!, a)))!;
    expect(text, '[00:02.00] Банкай\n[00:06.00] Кинсёку Сайгё Сэндзюмару');

    // Back in the player: the line said now, and subtitles off and on.
    await pumpIo(tester);
    await tester.pumpAndSettle();
    fake._pos.add(const Duration(seconds: 3));
    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('audioLyricNow'))).data,
      'Банкай',
    );
    fake._pos.add(const Duration(seconds: 7));
    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('audioLyricNow'))).data,
      'Кинсёку Сайгё Сэндзюмару',
    );
    await tester.tap(find.byKey(const Key('audioCc')));
    await tester.pump();
    expect(find.byKey(const Key('audioLyricNow')), findsNothing);
    await tester.tap(find.byKey(const Key('audioCc')));
    await tester.pump();

    // The whole text: a tap on a line goes there.
    await tester.tap(find.byKey(const Key('audioLyrics')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lyricsLine_0')));
    await tester.pump();
    expect(np.position, const Duration(seconds: 2));

    // The .lrc file is not a separate file in the note.
    expect(lyricsFiles(v.get(n.id)!), hasLength(1));
    for (var i = 0; i < 5; i++) {
      await pumpIo(tester);
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
