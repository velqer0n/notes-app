import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/core/crypto.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/gallery_home.dart';
import 'package:notty/ui/widgets/now_playing.dart';
import 'package:notty/ui/widgets/phone_buttons.dart';
import 'package:notty/ui/widgets/quiet_builder.dart';
import 'package:notty/ui/widgets/watch_day.dart';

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

Future<(Vault, Node, List<String>)> _open(WidgetTester tester) async {
  await NowPlaying.instance.reset();
  NowPlaying.makePlayer = _Silent.new;
  addTearDown(NowPlaying.instance.reset);
  // The width of an ordinary phone: a bar that does not fit throws.
  tester.view
    ..physicalSize = const Size(1080, 2400)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final (app, _) = await startApp(tester);
  await setupVault(tester);
  final v = app.vault;
  final n = (await tester.runAsync(() async {
    final n = await v.createNode(NodeType.note, null, title: 'OST');
    final dir = await tempDir();
    for (final (i, name) in ['One.mp3', 'Two.mp3', 'Three.mp3'].indexed) {
      final f = File('${dir.path}/$name')..writeAsBytesSync([1, 2, i]);
      await v.addFileAttachment(n, f, kind: AttachmentKind.audio, name: name);
    }
    return n;
  }))!;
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
  return (v, n, [for (final a in v.get(n.id)!.attachments) a.id]);
}

Future<void> _tap(WidgetTester tester, Key k) async {
  await tester.tap(find.byKey(k));
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

/// Lets the words at the bottom go.
Future<void> _quiet(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  testWidgets('favourite sounds have their list in «Звуки»', (tester) async {
    final (v, _, ids) = await _open(tester);
    await tester.longPress(find.byKey(Key('soundTile_${ids[0]}')));
    await tester.pumpAndSettle();
    await _tap(tester, Key('soundTile_${ids[1]}'));
    await _tap(tester, const Key('soundsPickFavorite'));
    expect(v.media.favorites, {ids[0], ids[1]});
    expect(find.byKey(Key('soundFav_${ids[0]}')), findsOneWidget);
    expect(find.byKey(Key('soundFav_${ids[2]}')), findsNothing);

    await _tap(tester, const Key('playlistFavorites'));
    expect(find.byKey(Key('soundTile_${ids[0]}')), findsOneWidget);
    expect(find.byKey(Key('soundTile_${ids[2]}')), findsNothing);

    // One more by search, one out and back.
    await _tap(tester, const Key('playlistAdd'));
    await tester.enterText(find.byKey(const Key('soundPickSearch')), 'thr');
    await tester.pumpAndSettle();
    expect(find.byKey(Key('soundPick_${ids[0]}')), findsNothing);
    await _tap(tester, Key('soundPick_${ids[2]}'));
    await _tap(tester, const Key('soundPickDone'));
    expect(v.media.favorites, {...ids});

    await _tap(tester, Key('soundMenu_${ids[0]}'));
    await _tap(tester, const Key('playlistItemOut'));
    expect(v.media.favorites, {ids[1], ids[2]});
    await tester.tap(find.text('ОТМЕНИТЬ').last);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.media.favorites, {...ids});
    await _quiet(tester);
  });

  testWidgets('a playlist: filled when made, added to, taken out of', (
    tester,
  ) async {
    final (v, n, ids) = await _open(tester);
    await _tap(tester, const Key('playlistNew'));
    await tester.enterText(find.byType(TextField).last, 'Бой');
    await tester.pump();
    await _tap(tester, const Key('promptOk'));
    // The choice of sounds opens by itself.
    await _tap(tester, Key('soundPick_${ids[1]}'));
    await _tap(tester, const Key('soundPickDone'));
    final pl = v.media.albums.single;
    expect(pl.items.map((r) => r.att), [ids[1]]);

    await _tap(tester, const Key('playlistAddMore'));
    // What is in already is shown, but not offered.
    expect(find.textContaining('уже здесь'), findsOneWidget);
    await _tap(tester, const Key('soundPickAll'));
    await _tap(tester, const Key('soundPickDone'));
    expect(pl.items.map((r) => r.att).toSet(), {...ids});

    await tester.longPress(find.byKey(Key('soundTile_${ids[1]}')));
    await tester.pumpAndSettle();
    await _tap(tester, Key('soundTile_${ids[0]}'));
    await _tap(tester, const Key('soundsPickOut'));
    expect(pl.items.map((r) => r.att), [ids[2]]);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    // From the list, into the playlist that is there; not twice.
    for (var i = 0; i < 2; i++) {
      await _tap(tester, Key('soundMenu_${ids[0]}'));
      await _tap(tester, const Key('soundPlaylist'));
      await _tap(tester, Key('albumPick_${pl.id}'));
    }
    expect(pl.items, [MediaRef(n.id, ids[2]), MediaRef(n.id, ids[0])]);
    expect(v.media.albums, hasLength(1));

    // The queue too goes into the one that is there.
    await _tap(tester, const Key('soundsPlayAll'));
    await _tap(tester, const Key('nowPlayingOpen'));
    await _tap(tester, const Key('audioQueue'));
    await _tap(tester, const Key('queueSave'));
    await _tap(tester, Key('albumPick_${pl.id}'));
    expect(pl.items.map((r) => r.att).toSet(), {...ids});
    expect(v.media.albums, hasLength(1));
    await _quiet(tester);
  });

  testWidgets('a technique: its translation is a second name', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(
      () => v.createNode(
        NodeType.note,
        null,
        title: 'Банкай: Тенса Зангецу',
        template: 'technique',
      ),
    ))!;
    unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    if (find.byKey(const Key('techMeaning')).evaluate().isEmpty) {
      await _tap(tester, const Key('viewToggle'));
    }
    await _tap(tester, const Key('techMeaning'));
    await tester.enterText(find.byType(TextField).last, 'Небесная цепь');
    await tester.pump();
    await _tap(tester, const Key('promptOk'));
    expect(find.text('Небесная цепь'), findsOneWidget);
    await _quiet(tester);
    expect(v.get(n.id)!.data['meaning'], 'Небесная цепь');
    expect(v.get(n.id)!.searchText, contains('Небесная цепь'));
  });

  testWidgets('a screen under another one is not built on every save', (
    tester,
  ) async {
    final said = ValueNotifier(0);
    var under = 0;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: QuietBuilder(
          listenable: said,
          builder: (_, _) {
            under++;
            return Text('${said.value}');
          },
        ),
      ),
    );
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await tester.pumpAndSettle();
    final before = under;
    for (var i = 0; i < 5; i++) {
      said.value++;
      await tester.pump();
    }
    expect(under, before);
    // Seen again: up to date at once.
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);
  });

  testWidgets('a note ends above the buttons of the phone, with no gap', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(bottom: 144)
      ..viewPadding = const FakeViewPadding(bottom: 144);
    addTearDown(tester.view.reset);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final n = (await tester.runAsync(() async {
      final n = await v.createNode(NodeType.note, null, title: 'Техника');
      final dir = await tempDir();
      for (final (name, k) in [
        ('a.mp4', AttachmentKind.video),
        ('b.mp4', AttachmentKind.video),
        ('c.mp3', AttachmentKind.audio),
      ]) {
        final f = File('${dir.path}/$name')
          ..writeAsBytesSync([name.codeUnitAt(0)]);
        await v.addFileAttachment(n, f, kind: k, name: name);
      }
      return v.get(n.id)!;
    }))!;
    unawaited(openNode(tester.element(find.byType(Scaffold).first), n));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final view = tester.view;
    expect(
      tester.getRect(find.byType(Scaffold).last).bottom,
      closeTo((view.physicalSize.height - 144) / view.devicePixelRatio, 0.1),
    );
    final grid = find.byKey(const Key('videoGrid'));
    await tester.scrollUntilVisible(
      grid,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // Two videos in a row: the grid is as high as they are.
    final box = tester.getRect(grid);
    expect(box.height, closeTo((box.width - 4) / 2 * 9 / 16, 2));
    expect(find.byType(AbovePhoneButtons), findsOneWidget);
    await _quiet(tester);
  });

  test(
    'files go through the phone, and by themselves when it cannot',
    () async {
      final dir = await tempDir();
      final c = await Cipher.fromBytes(randomBytes(32));
      final plain = File('${dir.path}/p')
        ..writeAsBytesSync(randomBytes(Cipher.chunkSize + 9));
      final sealed = File('${dir.path}/s'), back = File('${dir.path}/b');
      final phone = _NoPhone();
      Cipher.files = phone;
      addTearDown(() => Cipher.files = null);
      await c.encryptFile(plain, sealed);
      await c.decryptFile(sealed, back);
      expect(back.readAsBytesSync(), plain.readAsBytesSync());
      expect(await c.sameAs(plain, sealed), isTrue);
      back.writeAsBytesSync([...plain.readAsBytesSync(), 1]);
      expect(await c.sameAs(back, sealed), isFalse);
      expect(await c.decryptChunkAt(sealed, 1), hasLength(9));
      expect(phone.asked, 5);
    },
  );

  testWidgets('a sheet is seen whole above the bar of the player', (
    tester,
  ) async {
    final (_, _, ids) = await _open(tester);
    await _tap(tester, Key('soundTile_${ids[0]}'));
    tester.view.physicalSize = const Size(1080, 1500);
    await tester.pumpAndSettle();
    final bar = find.byKey(const Key('nowPlayingBar'));
    expect(bar, findsOneWidget);
    unawaited(askWatchDay(tester.element(find.byType(Scaffold).last)));
    await tester.pumpAndSettle();
    // A strip above stays, to close it by a tap.
    expect(
      tester.getRect(find.byType(BottomSheet)).top,
      greaterThanOrEqualTo(56),
    );
    final last = find.text('Давно, не помню');
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(last).bottom,
      lessThanOrEqualTo(tester.getRect(bar).top),
    );
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await _quiet(tester);
  });

  test('every sheet may be as high as the screen', () {
    // By default a sheet stops at nine sixteenths and cuts off the rest.
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final s = f.readAsStringSync();
      for (final m in 'showModalBottomSheet'.allMatches(s)) {
        final head = s.substring(m.start, (m.start + 400).clamp(0, s.length));
        expect(head, contains('isScrollControlled: true'), reason: f.path);
      }
    }
  });
}

/// A phone that can do nothing.
class _NoPhone implements FileCrypt {
  int asked = 0;
  @override
  Future<int?> seal(
    File source,
    File target,
    List<int> key, {
    bool Function(int done, int all)? onPart,
  }) async {
    asked++;
    return null;
  }

  @override
  Future<bool> open(File source, File target, List<int> key) async {
    asked++;
    return false;
  }

  @override
  Future<Uint8List?> bytes(File source, List<int> key) async {
    asked++;
    return null;
  }

  @override
  Future<Uint8List?> chunk(File source, int index, List<int> key) async {
    asked++;
    return null;
  }

  @override
  Future<bool?> same(File plain, File sealed, List<int> key) async {
    asked++;
    return null;
  }

  @override
  Future<List<Uint8List?>?> many(List<String> paths, List<int> key) async {
    asked++;
    return null;
  }
}
