import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/app_scope.dart';
import 'package:notty/app_state.dart';
import 'package:notty/ui/phone_gallery.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fakes.dart';

class GalleryServices extends FakeServices {
  GalleryServices(super.root);
  String access = 'none';
  String after = 'all';
  int settings = 0;
  List<File>? app;

  /// So many calls get no answer.
  int late = 0;
  final taken = <String>[];
  List<PhoneMedia> media = [
    for (var i = 0; i < 40; i++)
      PhoneMedia(
        id: i,
        date: DateTime(2026, 12, 26).subtract(Duration(hours: i)),
        name: 'f$i',
        video: i % 10 == 3,
        length: Duration(seconds: i % 10 == 3 ? 65 : 0),
        albumId: 'a${i % 8}',
        album: i % 8 == 0 ? 'Camera' : 'Папка ${i % 8}',
        favorite: i == 5,
      ),
  ];

  @override
  Future<String> galleryAccess() async => access;
  @override
  Future<String> askGallery() async => access = after;
  @override
  Future<void> openGallerySettings() async => settings++;
  @override
  Future<List<PhoneMedia>?> galleryItems({
    required bool images,
    required bool videos,
  }) async => [
    for (final m in media)
      if (m.video ? videos : images) m,
  ];
  @override
  Future<Uint8List?> galleryThumb(PhoneMedia m, {int side = 320}) async => null;
  @override
  Future<File?> galleryCopy(PhoneMedia m) async {
    taken.add(m.name);
    return File(m.name);
  }

  @override
  Future<List<File>?> pickInGalleryApp({
    required bool images,
    required bool videos,
    required bool many,
    bool direct = false,
  }) async => late-- > 0 ? null : app;
}

void main() {
  late GalleryServices s;
  late Future<List<File>> got;

  Future<void> open(
    WidgetTester t, {
    bool videos = true,
    bool many = true,
  }) async {
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      AppScope(
        app: AppState(s),
        child: MaterialApp(navigatorKey: nav, home: const Scaffold()),
      ),
    );
    got = pickFromPhoneGallery(
      nav.currentState!,
      images: true,
      videos: videos,
      many: many,
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
  }

  setUp(() => s = GalleryServices(Directory.systemTemp));

  test('every folder is an album, the favourites and videos first', () {
    final a = albumsOf(s.media);
    expect(a.take(3).map((x) => x.name), ['Избранное', 'Видео', 'Камера']);
    expect(a, hasLength(10));
    expect(a[2].items, hasLength(5));
  });

  testWidgets('files come in the order they were ticked, from any album', (
    t,
  ) async {
    await open(t);
    await t.tap(find.byKey(const Key('phoneItem_2')));
    await t.tap(find.byKey(const Key('phoneItem_0')));
    await t.pump();
    await t.tap(find.byKey(const Key('phoneTabAlbums')));
    await t.pumpAndSettle();
    expect(find.text('Камера'), findsOneWidget);
    // f2 and f0 are of different folders.
    expect(find.text('5 · выбрано 1'), findsNWidgets(2));
    await t.tap(find.byKey(const Key('phoneAlbum_2')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('phoneItem_1')));
    await t.pump();
    // Back is out of the album, not out of the gallery.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Добавить 3 файла'), findsOneWidget);
    await t.tap(find.byKey(const Key('phoneTabAll')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('phoneTake')));
    await t.pumpAndSettle();
    expect((await got).map((f) => f.path), ['f2', 'f0', 'f8']);
  });

  testWidgets('a video is played before it is taken', (t) async {
    final video = VideoPlayerPlatform.instance = FakeVideo();
    final dir = Directory.systemTemp.createTempSync('notty_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/a.mp4')..writeAsBytesSync([1, 2, 3]);
    s.media = [
      PhoneMedia(
        id: 1,
        date: DateTime(2026),
        name: 'a.mp4',
        video: true,
        length: const Duration(seconds: 65),
        path: f.path,
      ),
      PhoneMedia(id: 2, date: DateTime(2025), name: 'b.jpg'),
    ];
    await open(t);
    await t.tap(find.byKey(const Key('phonePlay_0')));
    await t.pumpAndSettle();
    expect(find.text('1 из 2'), findsOneWidget);
    expect(video.plays, 0, reason: 'only when asked');
    await t.tap(find.byKey(const Key('phoneVideo')));
    await pumpIo(t);
    await t.pump(const Duration(milliseconds: 300));
    expect(video.plays, 1);
    expect(find.text('5:00'), findsOneWidget);
    await t.tap(find.byKey(const Key('phoneVideo')));
    await t.pump(const Duration(milliseconds: 300));
    expect(video.pauses, greaterThan(0));
    // Ticked right there, nothing copied for the look.
    expect(s.taken, isEmpty);
    await t.tap(find.byKey(const Key('lookTick')));
    await t.pump();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.text('Добавить 1 файл'), findsOneWidget);
  });

  testWidgets('a held finger slid on ticks all it goes over', (t) async {
    await open(t);
    final g = await t.startGesture(
      t.getCenter(find.byKey(const Key('phoneItem_1'))),
    );
    await t.pump(const Duration(milliseconds: 700));
    await g.moveTo(t.getCenter(find.byKey(const Key('phoneItem_9'))));
    await t.pump();
    expect(find.text('Выбрано 9'), findsOneWidget);
    await g.moveTo(t.getCenter(find.byKey(const Key('phoneItem_3'))));
    await t.pump();
    await g.up();
    await t.pump();
    expect(find.text('Выбрано 3'), findsOneWidget);
  });

  testWidgets('looked at whole: turned with a finger and ticked there', (
    t,
  ) async {
    await open(t);
    await t.tap(find.byKey(const Key('phoneLook_0')));
    await t.pumpAndSettle();
    expect(find.text('1 из 40'), findsOneWidget);
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1500);
    await t.pumpAndSettle();
    expect(find.text('2 из 40'), findsOneWidget);
    await t.tap(find.byKey(const Key('lookTick')));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('phoneTake')));
    await t.pumpAndSettle();
    expect((await got).single.path, 'f1');
  });

  testWidgets('one photo is taken by a tap; no videos where none fit', (
    t,
  ) async {
    await open(t, videos: false, many: false);
    // f3 is a video.
    await t.tap(find.byKey(const Key('phoneItem_3')));
    await t.pumpAndSettle();
    expect((await got).single.path, 'f4');
  });

  testWidgets('no access: asked, and the settings when it is not given', (
    t,
  ) async {
    s.after = 'some';
    await open(t);
    expect(find.byKey(const Key('phoneSome')), findsOneWidget);
    expect(find.byKey(const Key('phoneItem_0')), findsOneWidget);
    await t.tap(find.byKey(const Key('phoneSome')));
    await t.pumpAndSettle();
    expect(s.settings, 1);
    s.access = 'all';
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('phoneSome')), findsNothing);
  });

  testWidgets('the gallery app of the phone opens at once', (t) async {
    s.app = [File('x')];
    await open(t);
    expect(find.byType(PhoneGalleryScreen), findsNothing);
    expect((await got).single.path, 'x');
  });

  testWidgets('left without a choice, no second window comes', (t) async {
    s.app = [];
    await open(t);
    expect(find.byType(PhoneGalleryScreen), findsNothing);
    expect(await got, isEmpty);
  });

  testWidgets('silent at the first call, it is asked once more', (t) async {
    s.late = 1;
    s.app = [File('x')];
    await open(t);
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(find.byType(PhoneGalleryScreen), findsNothing);
    expect((await got).single.path, 'x');
  });

  testWidgets('the own window has the way to the gallery app', (t) async {
    await open(t);
    s.app = [File('x')];
    await t.tap(find.byKey(const Key('phoneApp')));
    await t.pumpAndSettle();
    expect((await got).single.path, 'x');
    expect(s.taken, isEmpty);
  });
}
