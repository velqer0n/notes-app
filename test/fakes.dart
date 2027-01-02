import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/ui/media_add.dart';
import 'package:notty/ui/widgets/toasts.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:notty/app_state.dart';
import 'package:notty/services/extra_part.dart';
import 'package:notty/services/read_aloud.dart';
import 'package:notty/main.dart';
import 'package:notty/services/background_work.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/smart_translator.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/navigation.dart' show resetCreateMenu;
import 'package:notty/ui/shikimori_import.dart' show resetShikiPictures;
import 'package:notty/ui/theme.dart' show NColors;

import 'helpers.dart';

/// A small solid-colour picture (BMP, which Flutter can decode).
Future<File> writeImage(
  String path,
  int rgb, {
  int width = 48,
  int height = 64,
}) async {
  final row = (width * 3 + 3) & ~3;
  final size = 54 + row * height;
  final b = ByteData(size);
  b.setUint8(0, 0x42);
  b.setUint8(1, 0x4D);
  b.setUint32(2, size, Endian.little);
  b.setUint32(10, 54, Endian.little);
  b.setUint32(14, 40, Endian.little);
  b.setInt32(18, width, Endian.little);
  b.setInt32(22, height, Endian.little);
  b.setUint16(26, 1, Endian.little);
  b.setUint16(28, 24, Endian.little);
  b.setUint32(34, row * height, Endian.little);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      // A soft vertical gradient so screenshots look like pictures.
      final k = 0.6 + 0.4 * y / height;
      final o = 54 + y * row + x * 3;
      b.setUint8(o, ((rgb & 0xFF) * k).round());
      b.setUint8(o + 1, (((rgb >> 8) & 0xFF) * k).round());
      b.setUint8(o + 2, (((rgb >> 16) & 0xFF) * k).round());
    }
  }
  final f = File(path);
  await f.writeAsBytes(b.buffer.asUint8List());
  return f;
}

/// Says each line back with the ways it went.
class FakeLight implements LightTranslator {
  final asked = <(List<String>, List<String>)>[];
  Object? fails;
  @override
  Future<List<String>> translate(dir, ways, texts) async {
    asked.add((ways, texts));
    if (fails != null) throw fails!;
    return [for (final t in texts) '${ways.last}: $t'];
  }

  @override
  Future<void> close() async {}
}

/// Answers with the same numbers; [silent] lines are left out.
class FakeSmart implements SmartTranslator {
  final asked = <String>[];
  final told = <String>[];
  Set<String> silent = {};
  @override
  Future<String> answer(
    File file,
    String prompt, {
    String? system,
    bool plain = false,
    int most = 900,
  }) async {
    asked.add(prompt);
    if (plain) {
      return [
        for (final l in prompt.trim().split('\n').skip(1))
          if (!silent.any(l.contains)) 'яндекс $l',
      ].join('\n');
    }
    if (system != null) {
      told.add(system);
      final l = prompt.split('[CURRENT_SOURCE]\n').last;
      return silent.any(l.contains) ? '' : 'живо $l';
    }
    return [
      for (final l in prompt.split('\n\n').last.split('\n'))
        if (!silent.any(l.contains)) l.replaceFirst('. ', '. умно '),
    ].join('\n');
  }

  @override
  Future<void> close() async {}
}

class FakeServices extends PlatformServices {
  bool? charger;
  final awake = <bool>[];
  @override
  Future<bool?> charging() async => charger;
  @override
  Future<void> stayAwake(bool on) async => awake.add(on);
  FakeSmart? smart;
  @override
  SmartTranslator? get smartTranslator => smart;
  FakeLight? light;
  @override
  LightTranslator? get lightTranslator => light;

  final Directory root;
  FakeServices(this.root);

  bool bioAvailable = false;
  bool bioSucceeds = true;
  List<int>? bioKey;
  final copied = <(String, Duration?)>[];
  final opened = <String>[];
  bool secure = false;

  @override
  Future<Directory> appDir() async => root;
  @override
  Future<Directory> tempDir() async =>
      Directory('${root.path}/tmp')..createSync(recursive: true);
  @override
  Future<bool> biometricsAvailable() async => bioAvailable;
  @override
  Future<bool> authenticate(String reason) async => bioSucceeds;
  @override
  Future<void> storeBiometricKey(List<int> key) async => bioKey = List.of(key);
  @override
  Future<List<int>?> readBiometricKey() async => bioKey;
  @override
  Future<void> clearBiometricKey() async => bioKey = null;

  List<int>? sessionKey;
  @override
  Future<void> storeSessionKey(List<int> key) async =>
      sessionKey = List.of(key);
  @override
  Future<List<int>?> readSessionKey() async => sessionKey;
  @override
  Future<void> clearSessionKey() async => sessionKey = null;
  @override
  Future<File?> pickImage({required bool camera, bool compress = true}) async {
    pickCompress.add(compress);
    return images.isEmpty ? null : images.removeAt(0);
  }

  /// The compress flag of each pick, in order.
  final pickCompress = <bool>[];

  @override
  Future<List<File>> pickImages({bool compress = true}) async {
    pickCompress.add(compress);
    final all = List.of(images.take(pickMany));
    images.removeRange(0, all.length);
    return all;
  }

  /// When the phone's gallery is opened.
  void Function()? onPick;
  @override
  Future<List<File>> pickMedia({
    void Function()? onCopy,
    bool albums = false,
  }) async {
    onPick?.call();
    final all = List.of(images.take(pickMany));
    images.removeRange(0, all.length);
    return all;
  }

  File? video;
  @override
  Future<File?> takeVideo() async => video;

  /// The clipboard: a copied picture.
  File? clipImage;
  @override
  Future<String?> clipKind() async => clipImage == null ? null : 'image';
  @override
  Future<File?> pasteImage() async => clipImage;

  final sharedFiles = <File>[];
  @override
  Future<void> shareFiles(List<File> files) async => sharedFiles.addAll(files);

  /// The phone's own folders, and whether they may be read.
  bool phoneOpen = false;
  @override
  Future<bool> canReadPhone() async => phoneOpen;
  @override
  Future<void> askReadPhone() async => phoneOpen = true;
  @override
  Directory get phoneRoot => Directory('${root.path}/phone');

  /// What [videoSmall] makes; null: it cannot.
  List<int>? smallVideo;
  final smallSides = <int>[];
  @override
  Future<String> videoSmall(
    String path,
    File out, {
    required int side,
    required int bits,
    bool sound = true,
    Duration from = Duration.zero,
    Duration to = Duration.zero,
  }) async {
    smallSides.add(side);
    if (smallVideo == null) return 'error';
    await out.writeAsBytes(smallVideo!);
    return 'ok';
  }

  /// How many images one multi-pick returns.
  int pickMany = 1;

  /// Files the next image picks return, in order.
  final images = <File>[];
  @override
  Future<void> discardPicked(File f) async {}

  /// What "text from photo" finds; null = recognition fails.
  String? ocrText = 'Распознанный текст';
  final ocrFiles = <String>[];

  /// The sheets the scanner gives; null: the phone has none.
  List<File>? sheets;
  @override
  Future<List<File>> scanSheets() async =>
      sheets ?? (throw UnsupportedError('scanner'));
  @override
  Future<String> recognizeText(File image) async {
    ocrFiles.add(image.path);
    if (ocrText == null) throw Exception('не вышло');
    return ocrText!;
  }

  /// Cuts asked for: from and to.
  final cuts = <(Duration, Duration)>[];
  @override
  Future<String> videoCut(
    String path,
    File out,
    Duration from,
    Duration to,
  ) async {
    cuts.add((from, to));
    await out.writeAsBytes([9, 9, 9]);
    return 'ok';
  }

  @override
  Future<String> videoAudio(String path, File out) async {
    await out.writeAsBytes([7, 7]);
    return 'ok';
  }

  /// Sounds in tests are bare samples: 48 kHz, 16 bits, two channels.
  @override
  Future<({int rate, int channels})?> soundDecode(String path, File out) async {
    if (await File(path).length() < 1000) return null;
    await File(path).copy(out.path);
    return (rate: 48000, channels: 2);
  }

  /// Videos in tests are the samples of their sound with «VID1» in front.
  static bool isVideo(Uint8List b) =>
      b.length > 1000 && String.fromCharCodes(b.take(4)) == 'VID1';

  /// What [videoInfo] says of a file, by the end of its name.
  final infos = <String, VideoInfo>{};
  @override
  Future<VideoInfo?> videoInfo(String path) async {
    for (final MapEntry(:key, :value) in infos.entries) {
      if (path.endsWith(key)) return value;
    }
    final b = await File(path).readAsBytes();
    if (onFrame == null && !isVideo(b)) return null;
    return VideoInfo(
      width: 640,
      height: 360,
      us: (b.length ~/ 4) * 1000000 ~/ 48000,
      fps: 30,
      bits: 2000000,
      sound: true,
    );
  }

  /// The picture of every frame, when it matters.
  File? frame;
  final framesTaken = <Duration>[];

  /// Says instead whether a frame can be taken of the file at a path.
  bool Function(String path)? onFrame;
  @override
  Future<bool> videoFrame(
    String path,
    Duration at,
    File out, {
    int side = 0,
  }) async {
    if (onFrame case final f?) {
      if (!f(path)) return false;
    } else if (!isVideo(await File(path).readAsBytes())) {
      return false;
    }
    framesTaken.add(at);
    final f = frame;
    f == null
        ? await writeImage(
            out.path,
            0x203040 + at.inMilliseconds ~/ 10,
            width: 64,
            height: 36,
          )
        : await f.copy(out.path);
    return true;
  }

  @override
  Future<void> videoStrip(
    String path,
    List<int> ms, {
    required int height,
    required Directory dir,
  }) async {
    for (final m in ms) {
      await videoFrame(
        path,
        Duration(milliseconds: m),
        File('${dir.path}/$m.jpg'),
      );
    }
  }

  /// What was asked to be made, last one last.
  final made = <Map<String, Object?>>[];
  String makes = 'ok';
  @override
  Future<String> videoMake(Map<String, Object?> spec, File out) async {
    made.add(spec);
    if (makes != 'ok') return makes;
    var us = 0.0;
    for (final c in spec['clips'] as List) {
      for (final s in (c as Map)['speeds'] as List) {
        us += ((s as List)[0] as int) / (s[1] as double);
      }
    }
    final b = Uint8List((us * 48000 / 1000000).round() * 4);
    b.setAll(0, 'VID1'.codeUnits);
    await out.writeAsBytes(b);
    return 'ok';
  }

  final turned = <(int, int)>[];
  @override
  Future<String> videoReverse(
    String path,
    File out, {
    required int from,
    required int to,
    int side = 0,
    required int bits,
  }) async {
    turned.add((from, to));
    await File(path).copy(out.path);
    return 'ok';
  }

  @override
  Future<bool> soundEncode(
    File pcm,
    File out, {
    required int rate,
    int bits = 192000,
    int channels = 2,
  }) async {
    await pcm.copy(out.path);
    return true;
  }

  final ringtones = <String, int>{};
  @override
  Future<bool> saveRingtone(File f, String name) async {
    ringtones[name] = await f.length();
    return true;
  }

  int? pcmHeard;
  @override
  Future<bool> pcmStart(int rate) async {
    pcmHeard = 0;
    return true;
  }

  @override
  Future<void> pcmWrite(Uint8List data) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    pcmHeard = pcmHeard! + data.length ~/ 4;
  }

  @override
  Future<int> pcmHead() async => pcmHeard ?? 0;

  double? brightnessSet = -1;
  @override
  Future<void> setBrightness(double? value) async => brightnessSet = value;

  bool screenKeptOn = false;
  @override
  Future<void> keepScreenOn(bool on) async => screenKeptOn = on;
  bool liesUnderCutout = false;
  @override
  Future<void> underCutout(bool on) async => liesUnderCutout = on;

  /// What the next "pick files" returns.
  List<File> pickedFiles = [];
  @override
  Future<List<File>> pickFiles() async => pickedFiles;
  @override
  Future<List<PickedFile>> pickPacks() async => pickedFiles.isEmpty
      ? super.pickPacks()
      : [for (final f in pickedFiles) PickedFile(f, () async {})];
  @override
  Future<List<PickedFile>> pickBig() async => [
    for (final f in pickedFiles) PickedFile(f, () async {}),
  ];
  @override
  Future<File?> pickBackup() async => backupFile;

  /// What the next "pick a file" returns.
  File? backupFile;

  /// Free space reported (null: unknown).
  int? free;
  @override
  Future<int?> freeSpace() async => free;

  /// Files handed to "share", in order.
  final shared = <File>[];
  @override
  Future<bool> startRecording(String path) async {
    if (recorded == null) return false;
    await File(path).writeAsBytes(recorded!);
    _recordedAt = path;
    return true;
  }

  /// What the microphone hears; null: it is not allowed.
  Uint8List? recorded;
  String? _recordedAt;
  @override
  Future<String?> stopRecording() async => _recordedAt;
  @override
  Future<void> cancelRecording() async {}
  @override
  Future<void> setSecureScreen(bool on) async => secure = on;
  @override
  Future<void> shareFile(File f, {String? text}) async => shared.add(f);

  /// Files "saved to the phone": name → bytes.
  final saved = <String, List<int>>{};

  /// The date each saved file was given.
  final savedAt = <String, DateTime?>{};

  @override
  Future<SavedFile> saveToDevice(
    File f,
    String name, {
    required bool image,
    DateTime? at,
  }) async {
    savedAt[name] = at;
    if (failSave != null) throw SaveError(failSave!);
    saved[name] = await f.readAsBytes();
    return SavedFile(
      place: image ? 'Галерея, альбом «Notty»' : 'Загрузки › Notty',
      uri: 'content://media/$name',
      mime: image ? 'image/jpeg' : 'application/octet-stream',
      name: name,
    );
  }

  ApkInfo? apk;
  final apps = <String>[];
  @override
  Future<ApkInfo?> apkInfo(File f) async => apk;

  /// What was given to be installed in parts, as names and sizes.
  final installed = <List<int>>[];
  @override
  Future<String> installParts(List<File> apks) async {
    installed.add([for (final f in apks) f.lengthSync()]);
    return 'ok';
  }

  @override
  Future<bool> openApp(String id) async {
    apps.add(id);
    return true;
  }

  /// A phone that opens the vault's files itself on the way out.
  bool opensSealed = false;
  final savedSealed = <String>[];

  @override
  Future<SavedFile?> saveSealed(
    File sealed,
    List<int> key,
    String name, {
    DateTime? at,
  }) async {
    if (!opensSealed) return null;
    savedAt[name] = at;
    savedSealed.add(name);
    return SavedFile(
      place: 'Загрузки › Notty',
      uri: 'content://media/$name',
      mime: 'application/octet-stream',
      name: name,
    );
  }

  /// Pretends to compress: a tiny picture named .webp.
  /// Files whose name contains "small" are left as they are.
  /// Pieces of photos asked for; a real phone alone can make them.
  final photoCuts = <(Rect, int, bool)>[];
  @override
  Future<File?> cutPhoto(
    Uint8List photo, {
    Rect crop = const Rect.fromLTWH(0, 0, 1, 1),
    int turns = 0,
    bool flip = false,
  }) async {
    photoCuts.add((crop, turns, flip));
    return null;
  }

  @override
  Future<File> compressImage(
    File f, {
    int maxSide = 2048,
    int quality = 80,
  }) async {
    // The editor saves nearly without loss: kept as it is, to be looked at.
    if (quality > 90) return f;
    if (f.path.contains('small')) return f;
    final base = f.uri.pathSegments.last.split('.').first;
    final dir = await Directory(
      '${root.path}/compressed_${DateTime.now().microsecondsSinceEpoch}',
    ).create(recursive: true);
    final out = File('${dir.path}/$base.webp');
    // A real (tiny) picture, so it still shows; another one for another
    // photo, or they would be taken for the same.
    final color = Object.hashAll(await f.readAsBytes()) & 0xFFFFFF;
    await writeImage(out.path, color, width: 8, height: 8);
    compressed.add(base);
    return out;
  }

  final compressed = <String>[];

  String? failSave;
  final openedSaved = <String>[];
  @override
  Future<bool> openSaved(SavedFile f) async {
    openedSaved.add(f.name);
    return true;
  }

  @override
  Future<void> shareText(String text) async {}
  @override
  Future<bool> openUrl(String url) async {
    opened.add(url);
    return true;
  }

  final calendar =
      <({String title, DateTime start, bool allDay, bool weekly})>[];

  @override
  Future<bool> addCalendarEvent({
    required String title,
    required DateTime start,
    bool allDay = false,
    bool weekly = false,
    String description = '',
  }) async {
    calendar.add((title: title, start: start, allDay: allDay, weekly: weekly));
    return true;
  }

  @override
  Future<void> copy(String text, {Duration? clearAfter}) async =>
      copied.add((text, clearAfter));

  List<ScheduledNote> scheduled = [];
  bool notificationsAllowed = true;
  void Function(String)? onNotificationTap;
  String? launchPayload;

  @override
  Future<String?> initNotifications(void Function(String payload) onTap) async {
    onNotificationTap = onTap;
    return launchPayload;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    permissionAsks++;
    return notificationsAllowed;
  }

  int permissionAsks = 0;

  @override
  Future<void> replaceNotifications(List<ScheduledNote> items) async =>
      scheduled = List.of(items);

  @override
  Future<Directory> backupDir() async =>
      Directory('${root.path}/backups')..createSync(recursive: true);

  /// What "the internet" answers: url → JSON, or an error to throw.
  final Map<String, Object?> web = {};
  Object? webError;
  final downloads = <String>[];

  /// Files by URL, downloaded as they are; and URLs that fail.
  final files = <String, List<int>>{};
  final failing = <String>{};

  /// The installed APK (for update patches).
  String? apkPath;

  @override
  Future<String?> installedApk() async => apkPath;

  /// Where each address was last downloaded to.
  final downloadTargets = <String, String>{};

  /// GraphQL answers by request body; bodies sent are kept.
  final posted = <Object>[];
  Object? Function(Object body)? graphql;

  @override
  Future<Object?> postJson(String url, Object body) async {
    if (webError != null) throw webError!;
    posted.add(body);
    return graphql?.call(body);
  }

  /// No 2-second tail in tests (it would be a pending timer).
  @override
  Future<T> whileBusy<T>(Future<T> Function() f) async {
    busy++;
    try {
      return await f();
    } finally {
      busy--;
    }
  }

  /// Addresses that fail while the rest answers.
  final failUrls = <String>{};

  @override
  Future<Object?> fetchJson(String url) async {
    if (webError != null || failUrls.contains(url)) {
      throw webError ?? Exception('offline');
    }
    return web[url];
  }

  /// Text pages by URL (the release feed).
  final texts = <String, String>{};

  @override
  Future<String> fetchText(String url) async {
    final t = texts[url];
    if (t == null) throw const SocketException('offline');
    return t;
  }

  /// Pages by URL; a number is the answer the site refuses with.
  final pages = <String, Object>{};
  @override
  Future<(Uint8List, String)> fetchPage(String url) async =>
      switch (pages[url]) {
        final int code => throw HttpException('HTTP $code'),
        final String s => (
          Uint8List.fromList(utf8.encode(s)),
          'text/html; charset=utf-8',
        ),
        _ => throw const SocketException('offline'),
      };

  String clipboard = '';
  @override
  Future<String> pasteText() async => clipboard;
  DateTime? clipboardAt;
  @override
  Future<DateTime?> copiedAt() async => clipboardAt;

  /// Thrown by the next downloads, while set.
  Object? downloadError;

  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    downloads.add(url);
    downloadTargets[url] = target.path;
    if (downloadError != null) throw downloadError!;
    if (files[url] case final bytes?) {
      onProgress?.call(bytes.length, bytes.length);
      await target.writeAsBytes(bytes);
      return;
    }
    if (failing.contains(url)) throw const SocketException('cut');
    onProgress?.call(50, 100);
    onProgress?.call(100, 100);
    await target.writeAsBytes(List.filled(downloadBytes, 1));
  }

  @override
  Future<String?> openFile(File f) async {
    if (openError case final e?) throw e;
    openedFiles.add(f.path);
    return null;
  }

  /// The installer (or another app) cannot be opened.
  Object? openError;
  final openedFiles = <String>[];

  /// What the shade showed: «start …», «show …», «hide», «done …».
  final shade = <String>[];

  @override
  Future<void> showWork(
    String title,
    String text, {
    int? percent,
    bool start = false,
  }) async => shade.add('${start ? 'start' : 'show'} $title: $text');

  @override
  Future<void> hideWork() async => shade.add('hide');

  @override
  Future<void> notifyDone(String title, String text) async =>
      shade.add('done $title');

  /// How much a download writes (it says 100): less = a cut download.
  int downloadBytes = 100;
}

/// Lets real file IO and crypto finish while the widget test clock is fake.
Future<void> pumpIo(WidgetTester tester, {int rounds = 60}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
}

/// Keeps letting IO run until [finder] shows up (slow CI machines need
/// more rounds than a laptop). Fails after ~10 s.
Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 200; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await pumpIo(tester, rounds: 10);
  }
  expect(finder, findsWidgets);
}

/// Locks the app and unlocks it again with [pw], waiting for each screen.
Future<void> relock(
  WidgetTester tester,
  AppState app, {
  String pw = 'master',
}) async {
  unawaited(app.lock());
  await pumpUntil(tester, find.byKey(const Key('masterPw')));
  await tester.enterText(find.byKey(const Key('masterPw')), pw);
  await tester.tap(find.byKey(const Key('unlockBtn')));
  for (var i = 0; i < 200 && !app.isUnlocked; i++) {
    await pumpIo(tester, rounds: 10);
  }
  await pumpIo(tester);
  await tester.pumpAndSettle();
  expect(app.isUnlocked, isTrue);
}

/// Starts the real app with a fresh empty vault directory.
Future<(AppState, FakeServices)> startApp(
  WidgetTester tester, {
  Directory? dir,
  FakeServices Function(Directory root)? make,
}) async {
  await initializeDateFormatting('ru');
  resetCreateMenu();
  Toasts.instance.clear();
  BackgroundWork.instance.reset();
  ReadAloud.keep = Duration.zero;
  resetShikiPictures();
  NColors.light = false;
  // As if got already; test/parts_test.dart asks for them.
  ExtraPart.text.files = const [];
  ExtraPart.cut.files = const [];
  final root = dir ?? (await tester.runAsync(tempDir))!;
  final services = make?.call(root) ?? FakeServices(root);
  final app = AppState(
    services,
    iterations: testIterations,
    autoBackupAllowed: false,
  );
  await tester.runAsync(() => app.init());
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(NottyApp(app: app));
  await tester.pump();
  return (app, services);
}

/// Until everything chosen for a note is saved (or failed).
Future<void> waitAdded(WidgetTester tester) async {
  // What was tapped may not have joined the line yet.
  await pumpIo(tester);
  bool busy() =>
      MediaAdder.instance.jobs.any((j) => j.state != AddState.failed);
  for (var i = 0; i < 300 && busy(); i++) {
    await pumpIo(tester, rounds: 5);
  }
  expect(busy(), isFalse, reason: 'adding did not end');
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

/// Pumps until all background work (Shikimori, update) has ended.
Future<void> waitWork(WidgetTester tester) async {
  for (var i = 0; i < 300 && !BackgroundWork.instance.idle; i++) {
    await pumpIo(tester, rounds: 10);
  }
  expect(BackgroundWork.instance.idle, isTrue, reason: 'work did not end');
  // The pictures that came are read (real IO) before the screen settles.
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

Future<void> setupVault(WidgetTester tester, {String pw = 'master'}) async {
  await tester.enterText(find.byKey(const Key('masterPw')), pw);
  await tester.enterText(find.byKey(const Key('masterPw2')), pw);
  await tester.tap(find.byKey(const Key('unlockBtn')));
  await pumpIo(tester);
  // Making the key is slow on a busy machine: wait for the lock screen to go.
  for (
    var i = 0;
    i < 200 && find.byKey(const Key('masterPw')).evaluate().isNotEmpty;
    i++
  ) {
    await pumpIo(tester);
  }
}

/// Runs [f] started from the test zone and pumps until it completes.
Future<T> io<T>(WidgetTester tester, Future<T> Function() f) async {
  T? result;
  Object? error;
  var done = false;
  f().then(
    (v) {
      result = v;
      done = true;
    },
    onError: (Object e) {
      error = e;
      done = true;
    },
  );
  for (var i = 0; i < 4000 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
  if (error != null) throw error!;
  if (!done) throw StateError('io() did not finish');
  return result as T;
}

/// Gives the open note a score: inline stars, or a title's score sheet.
Future<void> rateNote(WidgetTester tester, int v) async {
  final inline = find.byKey(Key('rate_$v'));
  if (inline.evaluate().isNotEmpty) {
    await tester.ensureVisible(inline);
    await tester.pumpAndSettle();
    await tester.tap(inline);
    await tester.pump();
    return;
  }
  final score = find.byKey(const Key('charScore')).evaluate().isNotEmpty
      ? find.byKey(const Key('charScore'))
      : find.byKey(const Key('titleScore'));
  await tester.ensureVisible(score);
  await tester.pumpAndSettle();
  await tester.tap(score);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('sheetRate_$v')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('sheetRateOk')));
  await tester.pumpAndSettle();
}

/// Opens a tab of a character's screen: about, rels, path, photos.
Future<void> charTab(WidgetTester tester, String id) async {
  final tab = find.byKey(Key('charTab_$id'));
  final list = find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .first;
  if (tab.evaluate().isEmpty) {
    // The tabs are under the header: scroll up to them, or down if the
    // screen was not scrolled yet.
    try {
      await tester.scrollUntilVisible(
        tab,
        -300,
        scrollable: list,
        maxScrolls: 20,
      );
    } catch (_) {
      await tester.scrollUntilVisible(tab, 300, scrollable: list);
    }
  }
  await tester.ensureVisible(tab);
  await tester.pumpAndSettle();
  await tester.tap(tab);
  // Photos load (decrypt) a little while: let them, then settle.
  for (var i = 0; i < 20; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}

/// Plays nothing: answers as a 5-minute 640×360 video and records calls.
class FakeVideo extends VideoPlayerPlatform {
  /// What is seen instead of a video.
  static Widget look = const ColoredBox(color: Colors.blue);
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
  Widget buildView(int playerId) => look;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => look;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
}

/// A line of a menu by its key, under «Ещё» if it is not seen at once.
Future<void> tapInMenu(WidgetTester tester, String key) async {
  final line = find.byKey(Key(key));
  if (line.evaluate().isEmpty) {
    final more = key.startsWith('action_') ? 'actionMore' : 'menuMore';
    await tester.ensureVisible(find.byKey(Key(more)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(more)));
    await pumpIo(tester);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(line);
  await tester.pumpAndSettle();
  await tester.tap(line);
}
