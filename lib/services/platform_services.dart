import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder, Uint8List;

import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import 'net_gate.dart';
import '../data/boxes.dart';
import '../data/models.dart';
import 'light_translator.dart';
import 'smart_translator.dart';
import 'web_page.dart';
import '../core/image_size.dart';
import '../core/moving.dart';
import '../data/odd_pictures.dart' show isOddBytes, isOddPicture;

/// A notification to show at [at] (and again per [repeat]).
class ScheduledNote {
  final int id;
  final DateTime at;
  final Repeat repeat;
  final String title;
  final String body;

  /// Id of the note to open when the notification is tapped.
  final String payload;
  const ScheduledNote({
    required this.id,
    required this.at,
    required this.title,
    required this.body,
    required this.payload,
    this.repeat = Repeat.none,
  });
}

/// Everything that talks to the phone. Kept behind an interface so the UI
/// can be tested without a device.
/// What another app shared into Notty ("Поделиться → Notty").
/// Where [PlatformServices.saveToDevice] put a file.
class SavedFile {
  final String place;
  final String uri;
  final String mime;
  final String name;
  const SavedFile({
    required this.place,
    required this.uri,
    required this.mime,
    required this.name,
  });
}

class SaveError implements Exception {
  final String message;
  const SaveError(this.message);
  @override
  String toString() => message;
}

class SharedData {
  final String text;
  final String subject;
  final List<SharedFile> files;

  /// Opened with Notty («Открыть с помощью»), not sent to be kept.
  final bool view;
  const SharedData({
    this.text = '',
    this.subject = '',
    this.files = const [],
    this.view = false,
  });

  bool get isEmpty => text.trim().isEmpty && files.isEmpty;

  /// Whether the files have their own place to wait in: then they are not
  /// moved, and each goes by [taken] when it is safe in the notebook.
  bool get stays => false;
  Future<void> taken(File f) async {}

  /// Nothing was taken after all.
  Future<void> giveUp() => discard();

  /// Removes the unencrypted copies made for the import.
  Future<void> discard() async {
    for (final f in files) {
      try {
        final file = File(f.path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}

class SharedFile {
  final String path;
  final String name;
  final String mime;
  const SharedFile(this.path, this.name, this.mime);
  bool get isImage => mime.startsWith('image/');
  bool get isAudio => mime.startsWith('audio/');
  bool get isVideo => mime.startsWith('video/');
}

/// What a video file is, as seen (turned the way it is shown).
class VideoInfo {
  final int width, height, us, bits;
  final double fps;
  final bool sound;
  const VideoInfo({
    required this.width,
    required this.height,
    required this.us,
    this.fps = 30,
    this.bits = 0,
    this.sound = true,
  });
}

/// What an app's file (.apk) says of itself, and what of it is on the phone.
class ApkInfo {
  final String id, label, version;
  final int code, minSdk, sdk;

  /// The version on the phone; null: it is not there.
  final String? installed;
  final int? installedCode;

  /// Signed by the same hand as the one on the phone.
  final bool sameSign;

  /// Made for this phone's processor.
  final bool fits;
  final Uint8List? icon;

  /// What it may ask for, in the phone's own words.
  final List<String> asks;
  const ApkInfo({
    required this.id,
    required this.label,
    this.version = '',
    this.code = 0,
    this.minSdk = 0,
    this.sdk = 99,
    this.installed,
    this.installedCode,
    this.sameSign = true,
    this.fits = true,
    this.icon,
    this.asks = const [],
  });
}

/// A photo or a video lying in the phone.
class PhoneMedia {
  final int id;
  final bool video;
  final String name;
  final int size;

  /// How long a video is.
  final Duration length;
  final DateTime date;
  final String albumId;
  final String album;
  final bool favorite;

  /// Where it lies, when the phone says so.
  final String path;
  const PhoneMedia({
    required this.id,
    required this.date,
    this.video = false,
    this.name = '',
    this.size = 0,
    this.length = Duration.zero,
    this.albumId = '',
    this.album = '',
    this.favorite = false,
    this.path = '',
  });

  String get key => '${video ? 'v' : 'i'}$id';
}

/// Shows the phone's photos and gives copies of the chosen; empty: given up.
typedef GalleryPicker = Future<List<File>> Function({
  required bool images,
  required bool videos,
  required bool many,
  bool direct,
  bool albums,
  void Function()? onCopy,
});

/// Rows [top]..[top]+[rows] of [picture], [height] of them once written.
typedef RowsPart = ({Uint8List picture, int top, int rows, int height});

abstract class PlatformServices {
  /// Pickers and other apps put us into background; while this is > 0
  /// auto-lock is suspended.
  int busy = 0;

  Future<T> whileBusy<T>(Future<T> Function() f) async {
    busy++;
    try {
      return await f();
    } finally {
      // Resume events arrive slightly after the picker returns.
      Future.delayed(const Duration(seconds: 2), () => busy--);
    }
  }

  Future<Directory> appDir();
  Future<Directory> tempDir();

  /// POST a JSON body, JSON back (Shikimori's GraphQL). Null where the
  /// platform has no network.
  Future<Object?> postJson(String url, Object body) async => null;

  /// A site inside the app; null where there is no browser.
  WebPage? openWeb() => null;

  /// The light translator; null where it can't work.
  LightTranslator? get lightTranslator => null;

  /// The smart one; null on a phone it can't run on.
  SmartTranslator? get smartTranslator => null;

  /// A file of a site, asked for as the page it was seen on would.
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async => throw const SocketException('нет сети');

  /// The same, a big one right into [target].
  Future<WebSaved> saveWeb(
    String url,
    File target, {
    String agent = '',
    String referer = '',
    void Function(int got, int total)? onProgress,
    bool Function()? stopped,
  }) async => throw const SocketException('нет сети');

  /// Its size before it is asked for, 0 = not known.
  Future<int> sizeWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) async => 0;

  Future<bool> biometricsAvailable();
  Future<bool> authenticate(String reason);
  Future<void> storeBiometricKey(List<int> key);
  Future<List<int>?> readBiometricKey();
  Future<void> clearBiometricKey();

  /// The vault key kept in Android's keystore while auto-lock is "Никогда",
  /// so the app opens without a password even after Android closed it.
  Future<void> storeSessionKey(List<int> key);
  Future<List<int>?> readSessionKey();
  Future<void> clearSessionKey();

  Future<File?> pickImage({required bool camera, bool compress = true});

  /// Deletes a picker's temporary copy after it was encrypted into the vault,
  /// so no unencrypted duplicate stays on the phone. Never touches originals.
  /// Several photos from the gallery at once.
  Future<List<File>> pickImages({bool compress = true});

  /// A smaller copy of a picture (WebP, at most 2048 px), or [f] itself when
  /// that would save nothing.
  Future<File> compressImage(
    File f, {
    int maxSide = 2048,
    int quality = 80,
  }) async => f;
  Future<void> discardPicked(File f);

  /// What of the phone's photos may be seen: 'all', 'some' (those the user
  /// allowed one by one) or 'none'; [askGallery] asks and says anew.
  Future<String> galleryAccess() async => 'none';
  Future<String> askGallery() async => 'none';

  /// The phone's screen where the access is changed.
  Future<void> openGallerySettings() async {}

  /// All photos and videos of the phone, the newest first; null: no way.
  Future<List<PhoneMedia>?> galleryItems({
    required bool images,
    required bool videos,
  }) async => null;
  Future<Uint8List?> galleryThumb(PhoneMedia m, {int side = 320}) async => null;

  /// A copy to take into the notebook; null when it cannot be read.
  Future<File?> galleryCopy(PhoneMedia m) async => null;

  /// Photos chosen in the phone's own gallery app; null when there is none.
  /// [direct]: files that can be read where they lie are not copied.
  Future<List<File>?> pickInGalleryApp({
    required bool images,
    required bool videos,
    required bool many,
    bool direct = false,
  }) async => null;

  /// Sheets of paper shot one after another, cut out of the picture and
  /// straightened. Empty: given up; throws where there is no such scanner.
  Future<List<File>> scanSheets() async => throw UnsupportedError('scanner');

  /// Text in a picture (Russian and English), recognised on the phone.
  Future<String> recognizeText(File image);
  Future<List<File>> pickFiles();

  /// Photos and videos together from the phone's gallery, as they are.
  /// [onCopy]: chosen, and being copied now (long for big videos).
  /// [albums]: in the app's own window, where whole albums can be taken.
  Future<List<File>> pickMedia({
    void Function()? onCopy,
    bool albums = false,
  }) => pickFiles();

  /// A video taken with the camera.
  Future<File?> takeVideo() async => null;

  /// What lies in the clipboard: 'image', 'text' or null. Reads nothing
  /// (Android tells the user of reading).
  Future<String?> clipKind() async => null;

  /// The copied picture as a file; null when there is none.
  Future<File?> pasteImage() async => null;

  /// The video at [path] (its stretch [from]..[to], when [to] is given) made
  /// again with its shorter side [side]: 'ok',
  /// 'stopped' or what went wrong.
  Future<String> videoSmall(
    String path,
    File out, {
    required int side,
    required int bits,
    bool sound = true,
    Duration from = Duration.zero,
    Duration to = Duration.zero,
  }) async => 'error';
  Future<double> videoSmallProgress() async => 0;
  Future<void> videoSmallStop() async {}
  Future<File?> pickBackup();

  /// A pack (.notty) to take in: read where it lies when it can be, as
  /// a pack of gigabytes copied first took minutes, and Android could
  /// close the app meanwhile and lose the pick. [PickedFile.release]
  /// when done with it.
  Future<PickedFile?> pickPack() async {
    final f = await pickBackup();
    return f == null ? null : PickedFile(f, () => discardPicked(f));
  }

  /// The parts of one pack may be picked together.
  Future<List<PickedFile>> pickPacks() async => [?await pickPack()];

  /// Any big files, several at once, read where they lie like [pickPack].
  Future<List<PickedFile>> pickBig() async => [
    for (final f in await pickFiles()) PickedFile(f, () => discardPicked(f)),
  ];

  /// Whether the folders of the phone may be read (Android: «Доступ ко всем
  /// файлам»), and the phone's own screen where it is allowed.
  Future<bool> canReadPhone() async => false;
  Future<void> askReadPhone() async {}

  /// Where the phone keeps its files (Загрузки, Изображения… are in it).
  Directory get phoneRoot => Directory('/storage/emulated/0');

  /// A piece of a very tall picture, not made smaller: rows from [top] on,
  /// [height] of them, as RGBA; null when the phone cannot.
  Future<({Uint8List rgba, int width, int height})?> imagePart(
    Uint8List picture,
    int top,
    int height,
  ) async => null;

  /// Writes one tall JPEG of [parts] lying one under another into [out];
  /// false when the phone cannot.
  Future<bool> joinRows(
    List<RowsPart> parts, {
    required int width,
    required File out,
    int quality = 95,
  }) async => false;

  /// Whether [url]'s site can be found at all: tells «no internet» at once.
  Future<bool> reaches(String url) async => true;

  /// Free bytes where the vault is kept; null when not known.
  Future<int?> freeSpace() async => null;

  /// Whether the phone is on the charger; null: nobody says.
  Future<bool?> charging() async => null;

  /// Keeps the processor going with the screen off, ten minutes at most
  /// unless asked again.
  Future<void> stayAwake(bool on) async {}

  /// Copies the file picker kept in the cache (earlier picks).
  Future<void> clearPickerCache() async {}

  Future<bool> startRecording(String path);
  Future<String?> stopRecording();
  Future<void> cancelRecording();

  Future<void> setSecureScreen(bool on);
  Future<void> shareFile(File f, {String? text});
  Future<void> shareFiles(List<File> files) async {
    for (final f in files) {
      await shareFile(f);
    }
  }

  /// Whether [f] is a file of the user's own in the phone, not a copy made
  /// for us.
  Future<bool> isOriginal(File f) async =>
      f.path.startsWith('${phoneRoot.path}/') ||
      (f.path.startsWith('/storage/') && !f.path.contains('/Android/data/'));

  /// The same, telling whether an app was chosen to take them.
  Future<bool> handOver(List<File> files) async {
    await shareFiles(files);
    return true;
  }

  /// Called when something is shared while the app is running.
  void Function()? onSharedArrived;

  /// Takes what was shared into the app (once), null if nothing.
  Future<SharedData?> takeShared() async => null;

  /// Why the gallery of the phone did not open, in the phone's words.
  Future<String> galleryWhy() async => '';

  /// What lies in the archive at [path]; null = the phone cannot look.
  Future<List<BoxEntry>?> boxList(String path, String password) async => null;

  /// Takes the files with numbers [which] out into [dir], called by them.
  Future<void> boxTake(
    String path,
    String password,
    String dir,
    List<int> which,
  ) => throw const BoxException('Такой архив здесь не открыть');

  /// Copies [f] into the phone's public Pictures/Notty ([image]) or
  /// Download/Notty folder as [name]. Returns where it went, null on error.
  /// Copies [f] into the phone's public Pictures/Notty or Download/Notty.
  /// Throws [SaveError] with the reason when the phone refuses. [at]: the
  /// date it gets there, today's when null.
  Future<SavedFile> saveToDevice(
    File f,
    String name, {
    required bool image,
    DateTime? at,
  });

  /// The same for a file of the vault, no picture, opened on the way: no
  /// room is needed for a copy between. Null: the phone cannot.
  Future<SavedFile?> saveSealed(
    File sealed,
    List<int> key,
    String name, {
    DateTime? at,
  }) async => null;

  /// Opens a file saved by [saveToDevice] in the phone's own viewer.
  Future<bool> openSaved(SavedFile f) async => false;
  Future<void> shareText(String text);
  Future<bool> openUrl(String url);

  /// Opens the phone's calendar with a new event filled in (the person
  /// saves it there). [weekly] repeats it every week. False if no
  /// calendar app took it.
  Future<bool> addCalendarEvent({
    required String title,
    required DateTime start,
    bool allDay = false,
    bool weekly = false,
    String description = '',
  }) async => false;
  Future<String?> openFile(File f);
  Future<void> copy(String text, {Duration? clearAfter});

  /// Sets up notifications. Returns the payload if the app was started by
  /// tapping one; later taps call [onTap].
  Future<String?> initNotifications(void Function(String payload) onTap);
  Future<bool> requestNotificationPermission();

  /// Replaces every scheduled notification with [items].
  Future<void> replaceNotifications(List<ScheduledNote> items);

  /// The shade's line while background work runs ([BackgroundWork]); on
  /// Android it keeps the app from being frozen meanwhile. [percent]: a
  /// progress bar, null for a running one. [start]: the first call.
  Future<void> showWork(
    String title,
    String text, {
    int? percent,
    bool start = false,
  }) async {}
  Future<void> hideWork() async {}

  /// A one-off notification (an update ready to install); tapping it opens
  /// the app.
  Future<void> notifyDone(String title, String text) async {}

  /// Told of every picture or file download: how it went (the journal).
  void Function(String line)? netLog;

  /// Where automatic backups go: Documents/Notty when the phone allows it.
  Future<Directory> backupDir();

  /// GET a JSON document (app updates, Shikimori autofill).
  Future<Object?> fetchJson(String url);

  /// The Accept header [url]'s site wants: Kitsu answers 406 to plain
  /// "application/json".
  static String jsonAccept(String url) => url.contains('api.github.com')
      ? 'application/vnd.github+json'
      : url.contains('kitsu.app')
      ? 'application/vnd.api+json'
      : 'application/json';

  /// GET a text page (the release feed when GitHub's API is out of reach).
  Future<String> fetchText(String url) async =>
      throw UnsupportedError('fetchText');

  /// GET a page or a file as it is, with its Content-Type.
  Future<(Uint8List, String)> fetchPage(String url) async =>
      throw UnsupportedError('fetchPage');

  /// What is copied, '' when it is no text.
  Future<String> pasteText() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';

  /// When the words lying in the clipboard were copied; null when the phone
  /// does not say. Asking this reads nothing (Android tells of reading).
  Future<DateTime?> copiedAt() async => null;

  /// The frame of the video at [path] at [at], written to [out] as JPEG;
  /// false when the phone cannot take it.
  /// [side]: no longer than this either way, 0 — as it is.
  Future<bool> videoFrame(
    String path,
    Duration at,
    File out, {
    int side = 0,
  }) async => false;

  /// Sets a picture as the phone's wallpaper: [which] 1 home screen,
  /// 2 lock screen, 3 both.
  Future<bool> setWallpaper(File picture, int which) async => false;

  /// What the app's file [f] is; null: it cannot be read.
  Future<ApkInfo?> apkInfo(File f) async => null;

  /// The processors this phone knows, its own first.
  Future<List<String>> abis() async => const ['arm64-v8a', 'armeabi-v7a'];

  /// Installs an app given in parts: 'ok', 'allow' (Notty must be let install
  /// apps first: that screen is open), 'no' (the user said no) or what is
  /// wrong, in Android's words.
  Future<String> installParts(List<File> apks) async => 'no';

  /// Lays the data of the game [id] where it looks for it.
  Future<bool> gameData(String id, List<File> files) async => false;

  /// Opens the installed app [id]; false: it has no screen.
  Future<bool> openApp(String id) async => false;

  /// Where the installed APK lies (Android), null when not known: update
  /// patches are made against it.
  Future<String?> installedApk() async => null;

  /// Where to cut a video so that no part is bigger than [limit]:
  /// microseconds and bytes. Null: cannot be cut so.
  Future<List<({int from, int to, int bytes})>?> videoPartsPlan(
    String path,
    int limit,
  ) async => null;

  /// One part of [videoPartsPlan] into [out] (.mp4), nothing made anew:
  /// 'ok', 'stopped' or what went wrong.
  Future<String> videoPart(
    String path,
    File out,
    int from,
    int to, {
    required bool last,
  }) async => 'error';

  /// Parts as one video again: 'ok', 'differ' (not of one film), 'stopped'
  /// or what went wrong.
  Future<String> videoJoin(List<String> paths, File out) async => 'error';

  /// Bytes the three above have gone through.
  Future<int> videoPartsDone() async => 0;
  Future<void> videoPartsStop() async {}

  /// The sound track of a video into [out] (.m4a), as it is: 'ok',
  /// 'none' (a silent video) or 'error'.
  Future<String> videoAudio(String path, File out) async => 'error';

  /// The piece [crop] (0…1 of the sides) of a photo turned by [turns]
  /// quarters clockwise and then mirrored by [flip], every pixel as it was,
  /// in the full size: a file to be given to [discardPicked], or null.
  Future<File?> cutPhoto(
    Uint8List photo, {
    Rect crop = const Rect.fromLTWH(0, 0, 1, 1),
    int turns = 0,
    bool flip = false,
  }) async => null;

  /// A piece of a video into [out] (.mp4), picture and sound as they are;
  /// it starts at the key frame before [from]: 'ok' or 'error'.
  Future<String> videoCut(
    String path,
    File out,
    Duration from,
    Duration to,
  ) async => 'error';

  /// The sound of a file unpacked into 16-bit samples; null when it has
  /// none or cannot be read. Throws on a full disk.
  Future<({int rate, int channels})?> soundDecode(
    String path,
    File out,
  ) async => null;

  /// 16-bit samples of two channels (or one) packed into an .m4a.
  Future<bool> soundEncode(
    File pcm,
    File out, {
    required int rate,
    int bits = 192000,
    int channels = 2,
  }) async => false;

  /// Gives up the unpacking or packing going on.
  Future<void> soundStop() async {}

  /// What a video is; null when there is no picture in it.
  Future<VideoInfo?> videoInfo(String path) async => null;

  /// Small frames of a video at [ms], as `<ms>.jpg` in [dir].
  Future<void> videoStrip(
    String path,
    List<int> ms, {
    required int height,
    required Directory dir,
  }) async {}

  /// Makes the file of an edit in the video editor (what [spec] holds:
  /// `video_make.dart`): 'ok', 'stopped' or what went wrong.
  Future<String> videoMake(Map<String, Object?> spec, File out) async =>
      'error';

  /// A stretch of a video, microseconds, turned backwards; [side] is the
  /// shorter side when it has to be smaller, else 0.
  Future<String> videoReverse(
    String path,
    File out, {
    required int from,
    required int to,
    int side = 0,
    required int bits,
  }) async => 'error';

  /// How far the making or turning is, 0…1.
  Future<double> videoProgress() async => 0;
  Future<void> videoStop() async {}

  /// Plays samples as they are made: [pcmWrite] waits for room.
  Future<bool> pcmStart(int rate) async => false;
  Future<void> pcmWrite(Uint8List data) async {}

  /// How many samples were heard since [pcmStart].
  Future<int> pcmHead() async => 0;
  Future<void> pcmStop() async {}

  /// Puts a sound among the phone's ringtones.
  Future<bool> saveRingtone(File f, String name) async => false;

  /// This app's screen brightness 0..1; null gives it back to the phone.
  Future<void> setBrightness(double? value) async {}
  Future<double> brightness() async => 0.5;

  /// The screen stays lit while [on] (reading a story).
  Future<void> keepScreenOn(bool on) async {}

  /// How full the battery is, in percent; null = not known.
  Future<int?> battery() async => null;

  /// While on, the volume buttons are not of the sound: [onVolume] hears
  /// them (true = up).
  Future<void> volumeKeys(bool on) async {}
  void Function(bool up)? onVolume;

  /// Lets the window lie under the camera's cutout even with the phone's bars
  /// hidden: else hiding them makes it smaller, and what is read jumps.
  Future<void> underCutout(bool on) async {}

  /// A small window over other apps (picture in picture): false when the
  /// phone has none.
  Future<bool> enterPip(int width, int height) async => false;

  /// Whether connections to [url]'s site were being cut lately (a small
  /// copy of a picture is then the better ask).
  bool lineCuts(String url) => false;

  /// Targets whose half-downloaded file stays when given up: the next try
  /// (into the same target) goes on from there.
  final goOn = <String>{};

  /// Downloads [url] into [target], reporting bytes received / total.
  /// A cut download is continued where it stopped, on its own a few times
  /// and on the next call. While [cancelled] says so it gives up at once
  /// and keeps nothing (but see [goOn]).
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  });
}

class RealPlatformServices extends PlatformServices {
  static const _window = MethodChannel('notty/window');

  /// 'starting' and 'drawn', for MainActivity.
  static Future<void> startIs(String how) async {
    try {
      await _window.invokeMethod<void>('startIs', how);
    } catch (_) {}
  }

  Future<void> restart() async {
    try {
      await _window.invokeMethod<void>('restart');
    } catch (_) {}
  }

  @override
  WebPage? openWeb() => Platform.isAndroid ? AndroidWebPage() : null;

  @override
  late final LightTranslator? lightTranslator = Platform.isAndroid
      ? PageLightTranslator()
      : null;

  @override
  late final SmartTranslator? smartTranslator = smartRuns
      ? LlamaTranslator()
      : null;

  @override
  Future<WebAnswer> fetchWeb(
    String url, {
    String agent = '',
    String referer = '',
  }) => fetchAsBrowser(
    url,
    agent: agent,
    referer: referer,
    cookies: browserCookies,
  );

  @override
  Future<WebSaved> saveWeb(
    String url,
    File target, {
    String agent = '',
    String referer = '',
    void Function(int got, int total)? onProgress,
    bool Function()? stopped,
  }) => saveAsBrowser(
    url,
    target,
    agent: agent,
    referer: referer,
    cookies: browserCookies,
    onProgress: onProgress,
    stopped: stopped,
  );

  @override
  Future<int> sizeWeb(String url, {String agent = '', String referer = ''}) =>
      sizeAsBrowser(
        url,
        agent: agent,
        referer: referer,
        cookies: browserCookies,
      );

  @override
  Future<DateTime?> copiedAt() async {
    try {
      final ms = await _window.invokeMethod<int>('copiedAt');
      return ms == null || ms <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      return null;
    }
  }

  final _auth = LocalAuthentication();
  final _secure = const FlutterSecureStorage();
  final _picker = ImagePicker();
  late final _recorder = AudioRecorder(); // made on the first recording
  static const _bioKey = 'notty_biometric_key';

  @override
  Future<Directory> appDir() => getApplicationDocumentsDirectory();

  @override
  Future<Directory> tempDir() async {
    final d = Directory('${(await getTemporaryDirectory()).path}/notty_tmp');
    await d.create(recursive: true);
    return d;
  }

  @override
  Future<bool> biometricsAvailable() async {
    try {
      return await _auth.isDeviceSupported() &&
          (await _auth.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await whileBusy(
        () => _auth.authenticate(localizedReason: reason, biometricOnly: true),
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> storeBiometricKey(List<int> key) =>
      _secure.write(key: _bioKey, value: base64Encode(key));

  @override
  Future<List<int>?> readBiometricKey() async {
    try {
      final v = await _secure.read(key: _bioKey);
      return v == null ? null : base64Decode(v);
    } catch (_) {
      return null; // keystore reset (e.g. fingerprints changed)
    }
  }

  @override
  Future<void> clearBiometricKey() => _secure.delete(key: _bioKey);

  static const _sessionKey = 'notty_session_key';

  @override
  Future<void> storeSessionKey(List<int> key) =>
      _secure.write(key: _sessionKey, value: base64Encode(key));

  @override
  Future<List<int>?> readSessionKey() async {
    try {
      final v = await _secure.read(key: _sessionKey);
      return v == null ? null : base64Decode(v);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearSessionKey() async {
    try {
      await _secure.delete(key: _sessionKey);
    } catch (_) {}
  }

  @override
  Future<File?> pickImage({required bool camera, bool compress = true}) async {
    if (camera) return _shoot(compress);
    final f = (await _fromGallery(many: false)).firstOrNull;
    return f == null || !compress ? f : _compressPicked(f);
  }

  Future<File?> _shoot(bool compress) => whileBusy(() async {
    final x = await _picker.pickImage(source: ImageSource.camera);
    if (x == null) return null;
    return compress ? _compressPicked(File(x.path)) : File(x.path);
  });

  /// The app's own chooser (lib/ui/phone_gallery.dart), set where there is a
  /// screen to show it on.
  GalleryPicker? galleryPicker;

  // Not [whileBusy]: this is the app itself, and it locks as always.
  Future<List<File>> _fromGallery({
    bool videos = false,
    bool many = true,
    bool direct = false,
    bool albums = false,
    void Function()? onCopy,
  }) async =>
      await galleryPicker?.call(
        images: true,
        videos: videos,
        many: many,
        direct: direct,
        albums: albums,
        onCopy: onCopy,
      ) ??
      const [];

  @override
  Future<String> galleryAccess() async =>
      await _call<String>('galleryAccess') ?? 'none';
  @override
  Future<String> askGallery() =>
      whileBusy(() async => await _call<String>('galleryAsk') ?? 'none');
  @override
  Future<void> openGallerySettings() =>
      whileBusy(() => _call<bool>('gallerySettings'));

  @override
  Future<List<PhoneMedia>?> galleryItems({
    required bool images,
    required bool videos,
  }) async {
    final list = await _call<List<Object?>>('galleryItems', {
      'images': images,
      'videos': videos,
    });
    return list == null
        ? null
        : [
            for (final x in list)
              if (x case [
                final int id,
                final bool video,
                final String name,
                final int size,
                final int length,
                final int date,
                final String albumId,
                final String album,
                final bool favorite,
                final String path,
              ])
                PhoneMedia(
                  id: id,
                  video: video,
                  name: name,
                  size: size,
                  length: Duration(milliseconds: length),
                  date: DateTime.fromMillisecondsSinceEpoch(date),
                  albumId: albumId,
                  album: album,
                  favorite: favorite,
                  path: path,
                ),
          ];
  }

  @override
  Future<Uint8List?> galleryThumb(PhoneMedia m, {int side = 320}) =>
      _call<Uint8List>('galleryThumb', {
        'id': m.id,
        'video': m.video,
        'side': side,
      });

  @override
  Future<File?> galleryCopy(PhoneMedia m) async {
    final path = await _call<String>('galleryCopy', {
      'id': m.id,
      'video': m.video,
      'name': m.name,
    });
    return path == null ? null : File(path);
  }

  @override
  Future<List<File>?> pickInGalleryApp({
    required bool images,
    required bool videos,
    required bool many,
    bool direct = false,
  }) => whileBusy(() async {
    final list = await _call<List<Object?>>('galleryApp', {
      'images': images,
      'videos': videos,
      'many': many,
      'direct': direct,
    });
    return list == null ? null : [for (final p in list) File('$p')];
  });

  @override
  Future<List<File>> pickImages({bool compress = true}) async => [
    for (final f in await _fromGallery())
      compress ? await _compressPicked(f) : f,
  ];

  /// Compresses a picked copy and drops that copy when a smaller one is made.
  Future<File> _compressPicked(File f) async {
    final c = await compressImage(f);
    if (c.path != f.path) await discardPicked(f);
    return c;
  }

  @override
  Future<File> compressImage(
    File f, {
    int maxSide = 2048,
    int quality = 80,
  }) async {
    try {
      // Android finds a small shot in a raw of a camera and would keep only
      // that: the file itself is what such are kept for.
      final h = await f.open();
      try {
        if (isOddPicture(f.path) || isOddBytes(await h.read(4096))) return f;
        // One that moves would stand still.
        await h.setPosition(0);
        if (isMoving(await h.read(1 << 20))) return f;
      } finally {
        await h.close();
      }
      final r = await _window.invokeMethod<String>('compressImage', {
        'path': f.path,
        'maxSide': maxSide,
        'quality': quality,
      });
      return r == null ? f : File(r);
    } catch (_) {
      return f;
    }
  }

  @override
  Future<List<File>> scanSheets() => whileBusy(() async {
    // Google's own part: it sends Google how it worked.
    if (NetGate.instance.closed) throw const OfflineException();
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(pageLimit: 50, isGalleryImport: true),
    );
    try {
      final r = await scanner.scanDocument();
      return [for (final p in r.images ?? const <String>[]) File(p)];
    } on PlatformException catch (e) {
      if (e.message == 'Operation cancelled') return [];
      rethrow;
    } finally {
      await scanner.close();
    }
  });

  @override
  Future<String> recognizeText(File image) async => TesseractOcr.extractText(
    image.path,
    config: OCRConfig(
      language: 'rus+eng',
      engine: OCREngine.tesseract,
      // The folder that holds «tessdata» (ExtraPart.text).
      tessDataPath: '${(await appDir()).path}/parts',
      options: const {TesseractConfig.preserveInterwordSpaces: '1'},
    ),
  );

  @override
  Future<void> discardPicked(File f) async {
    try {
      final cache = (await getTemporaryDirectory()).resolveSymbolicLinksSync();
      final path = f.resolveSymbolicLinksSync();
      if (path.startsWith(cache) && await f.exists()) await f.delete();
    } catch (_) {}
  }

  @override
  Future<List<File>> pickFiles() => whileBusy(() async {
    final r = await FilePicker.pickFiles();
    return r.where((f) => f.path != null).map((f) => File(f.path!)).toList();
  });

  static const _inPlace = FilePickerAndroidOptions(
    safOptions: AndroidSAFOptions(copyToCache: false),
  );

  @override
  Future<PickedFile?> pickPack() => whileBusy(() async {
    final f = await FilePicker.pickFile(androidOptions: _inPlace);
    return f == null ? null : _whereItLies(f, 0);
  });

  @override
  Future<List<PickedFile>> pickPacks() => pickBig();

  @override
  Future<List<PickedFile>> pickBig() => whileBusy(() async {
    final out = <PickedFile>[];
    for (final (i, f) in (await FilePicker.pickFiles(
      androidOptions: _inPlace,
    )).indexed) {
      if (await _whereItLies(f, i) case final x?) out.add(x);
    }
    return out;
  });

  Future<PickedFile?> _whereItLies(PlatformFile f, int no) async {
    if (f.path case final path?) {
      return PickedFile(
        File(path),
        () => discardPicked(File(path)),
        name: f.name,
      );
    }
    final uri = '${f.uri}';
    if (uri.isEmpty) return null;
    try {
      final m = await _window.invokeMapMethod<String, Object?>('openUri', {
        'uri': uri,
      });
      if (m != null) {
        final file = File('${m['path']}');
        final fd = m['fd'];
        Future<void> close() =>
            _window.invokeMethod('closeFd', {'fd': fd}).catchError((_) {});
        // A zip is read from its end: the file has to allow seeking.
        try {
          final raf = await file.open();
          final len = await raf.length();
          if (len > 4) {
            await raf.setPosition(len - 4);
            await raf.read(4);
          }
          await raf.close();
          return PickedFile(file, close, name: f.name);
        } catch (_) {
          await close();
        }
      }
      // Not readable in place (a cloud provider): copied, then deleted.
      final out = File('${(await tempDir()).path}/picked_$no.tmp');
      final ok =
          await _window.invokeMethod<bool>('copyUri', {
            'uri': uri,
            'out': out.path,
          }) ??
          false;
      if (!ok) return null;
      return PickedFile(out, () async {
        if (await out.exists()) await out.delete();
      }, name: f.name);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> canReadPhone() async =>
      await _call<bool>('canReadPhone') ?? false;
  @override
  Future<void> askReadPhone() => whileBusy(() => _call<bool>('askReadPhone'));

  @override
  Future<({Uint8List rgba, int width, int height})?> imagePart(
    Uint8List picture,
    int top,
    int height,
  ) async {
    // The phone cuts pieces as they lie in the file: one to be turned is
    // drawn whole.
    if (jpegTurn(picture) > 1) return null;
    try {
      final m = await _window.invokeMapMethod<String, Object?>('imagePart', {
        'data': picture,
        'top': top,
        'height': height,
      });
      if (m == null) return null;
      return (
        rgba: m['rgba'] as Uint8List,
        width: m['width'] as int,
        height: m['height'] as int,
      );
    } catch (_) {
      return null;
    }
  }

  /// For [avifSpoiled].
  static Future<bool> isSpoiledAvif(Uint8List b) async {
    try {
      return await _window.invokeMethod<bool>('avifSpoiled', b) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// For [avifDecoder].
  static Future<Uint8List?> readAvif(Uint8List b) async {
    try {
      return await _window.invokeMethod<Uint8List>('avif', b);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> joinRows(
    List<RowsPart> parts, {
    required int width,
    required File out,
    int quality = 95,
  }) async {
    if (parts.any((p) => jpegTurn(p.picture) > 1)) return false;
    try {
      return await _window.invokeMethod<bool>('joinRows', {
            'parts': [
              for (final p in parts)
                {
                  'data': p.picture,
                  'top': p.top,
                  'rows': p.rows,
                  'height': p.height,
                },
            ],
            'width': width,
            'height': parts.fold(0, (a, p) => a + p.height),
            'out': out.path,
            'quality': quality,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<File?> cutPhoto(
    Uint8List photo, {
    Rect crop = const Rect.fromLTWH(0, 0, 1, 1),
    int turns = 0,
    bool flip = false,
  }) async {
    try {
      final p = await _window.invokeMethod<String>('cutPhoto', {
        'data': photo,
        'crop': [crop.left, crop.top, crop.right, crop.bottom],
        'turns': turns,
        'flip': flip,
      });
      return p == null ? null : File(p);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> reaches(String url) async {
    if (NetGate.instance.closed) return false;
    try {
      final l = await InternetAddress.lookup(Uri.parse(url).host)
          .timeout(const Duration(seconds: 6));
      return l.isNotEmpty;
    } on TimeoutException {
      return true; // slow is not none
    } on SocketException {
      return false;
    }
  }

  @override
  Future<bool?> charging() async {
    try {
      return await _window.invokeMethod<bool>('charging');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> stayAwake(bool on) async {
    try {
      await _window.invokeMethod<void>('stayAwake', on);
    } catch (_) {}
  }

  @override
  Future<int?> freeSpace() async {
    try {
      return await _window.invokeMethod<int>('freeSpace');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearPickerCache() async {
    try {
      await _window.invokeMethod('clearPickerCache');
    } catch (_) {}
  }

  @override
  Future<File?> pickBackup() => whileBusy(() async {
    final r = await FilePicker.pickFiles();
    final path = r.isEmpty ? null : r.first.path;
    return path == null ? null : File(path);
  });

  @override
  Future<bool> startRecording(String path) async {
    if (!await whileBusy(_recorder.hasPermission)) return false;
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    return true;
  }

  @override
  Future<String?> stopRecording() => _recorder.stop();

  @override
  Future<void> cancelRecording() => _recorder.cancel();

  @override
  Future<void> setSecureScreen(bool on) async {
    try {
      await _window.invokeMethod('setSecure', on);
    } catch (_) {}
  }

  @override
  Future<void> shareFile(File f, {String? text}) => whileBusy(
    () => SharePlus.instance.share(
      ShareParams(files: [XFile(f.path)], text: text),
    ),
  );

  @override
  Future<void> shareFiles(List<File> files) => whileBusy(
    () => SharePlus.instance.share(
      ShareParams(files: [for (final f in files) XFile(f.path)]),
    ),
  );

  @override
  Future<bool> handOver(List<File> files) => whileBusy(() async {
    final r = await SharePlus.instance.share(
      ShareParams(files: [for (final f in files) XFile(f.path)]),
    );
    return r.status != ShareResultStatus.dismissed;
  });

  @override
  Future<List<File>> pickMedia({
    void Function()? onCopy,
    bool albums = false,
  }) =>
      _fromGallery(videos: true, direct: true, albums: albums, onCopy: onCopy);

  @override
  Future<File?> takeVideo() => whileBusy(() async {
    final x = await _picker.pickVideo(source: ImageSource.camera);
    return x == null ? null : File(x.path);
  });

  @override
  Future<String?> clipKind() => _call<String>('clipKind');

  @override
  Future<String> pasteText() async {
    for (var i = 0; i < 2; i++) {
      final s = await _call<String>('clipText') ?? await super.pasteText();
      if (s.trim().isNotEmpty) return s;
      // Given only to the window that is in front: it may not be yet.
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return '';
  }

  @override
  Future<File?> pasteImage() async {
    final path = await _call<String>('clipImage');
    return path == null ? null : File(path);
  }

  @override
  Future<String> videoSmall(
    String path,
    File out, {
    required int side,
    required int bits,
    bool sound = true,
    Duration from = Duration.zero,
    Duration to = Duration.zero,
  }) async =>
      await _call<String>('videoSmall', {
        'from': from.inMicroseconds,
        'to': to.inMicroseconds,
        'path': path,
        'out': out.path,
        'side': side,
        'bits': bits,
        'sound': sound,
      }) ??
      'error';
  @override
  Future<double> videoSmallProgress() async =>
      (await _call<int>('videoSmallProgress') ?? 0) / 100;
  @override
  Future<void> videoSmallStop() => _call<bool>('videoSmallStop');

  RealPlatformServices() {
    _window.setMethodCallHandler((call) async {
      if (call.method == 'sharedArrived') onSharedArrived?.call();
      if (call.method == 'volume') onVolume?.call(call.arguments == true);
      return null;
    });
  }

  @override
  Future<String> galleryWhy() async => await _call<String>('galleryWhy') ?? '';

  @override
  Future<List<BoxEntry>?> boxList(String path, String password) async {
    final l = await _box<List<Object?>>('boxList', {
      'path': path,
      'password': password,
    });
    return [
      for (final (i, e) in (l ?? const []).indexed)
        if (e is Map)
          BoxEntry(
            i,
            _boxName(e['name'] as String?, e['raw'] as Uint8List?),
            (e['size'] as num?)?.toInt() ?? 0,
            dir: e['dir'] == true,
            locked: e['locked'] == true,
          ),
    ];
  }

  /// The letters as they lie, unless the archive only gives them turned.
  static String _boxName(String? said, Uint8List? raw) {
    final name = raw == null || said != null && raw.contains(0x3F)
        ? said ?? ''
        : boxName(raw);
    return name.replaceAll('\\', '/');
  }

  Future<T?> _box<T>(String method, Map<String, Object> args) async {
    try {
      return await _window.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'locked' => const BoxException('Нужен пароль', locked: true),
        'sealed' => const BoxException(
          'Архив rar или 7z под паролем: такие здесь не открыть',
        ),
        'space' => const BoxException('На телефоне не хватает места'),
        _ => const BoxException('Архив повреждён или такого вида не бывает'),
      };
    }
  }

  @override
  Future<void> boxTake(
    String path,
    String password,
    String dir,
    List<int> which,
  ) => whileBusy(
    () => _box<bool>('boxTake', {
      'path': path,
      'password': password,
      'dir': dir,
      'which': which,
    }),
  );

  @override
  Future<SharedData?> takeShared() async {
    try {
      final m = await _window.invokeMapMethod<String, Object?>('takeShared');
      if (m == null) return null;
      final d = SharedData(
        text: (m['text'] as String?) ?? '',
        subject: (m['subject'] as String?) ?? '',
        view: m['view'] == true,
        files: [
          for (final f in (m['files'] as List?) ?? const [])
            if (f is Map)
              SharedFile(
                '${f['path']}',
                '${f['name']}',
                '${f['mime'] ?? 'application/octet-stream'}',
              ),
        ],
      );
      return d.isEmpty ? null : d;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SavedFile> saveToDevice(
    File f,
    String name, {
    required bool image,
    DateTime? at,
  }) => _save(f, name, image, at: at);

  @override
  Future<SavedFile?> saveSealed(
    File sealed,
    List<int> key,
    String name, {
    DateTime? at,
  }) => _save(sealed, name, false, key: Uint8List.fromList(key), at: at);

  Future<SavedFile> _save(
    File f,
    String name,
    bool image, {
    Uint8List? key,
    DateTime? at,
  }) => whileBusy(() async {
    try {
      final r = await _window.invokeMethod<String>('saveToPublic', {
        'path': f.path,
        'name': name,
        'mime': _mimeOf(name),
        'image': image,
        'key': ?key,
        'at': ?at?.millisecondsSinceEpoch,
      });
      final parts = (r ?? '').split('\n');
      return SavedFile(
        place: parts[0],
        uri: parts.length > 1 ? parts[1] : '',
        mime: parts.length > 2 ? parts[2] : _mimeOf(name),
        name: parts.length > 3 ? parts[3] : name,
      );
    } on PlatformException catch (e) {
      throw SaveError(e.message ?? e.code);
    } on MissingPluginException {
      throw const SaveError('нужна новая версия приложения');
    }
  });

  @override
  Future<ApkInfo?> apkInfo(File f) async {
    final r = await _call<Map>('apkInfo', {'path': f.path});
    if (r == null) return null;
    return ApkInfo(
      id: r['id'] as String,
      label: r['label'] as String,
      version: r['version'] as String,
      code: r['code'] as int,
      minSdk: r['minSdk'] as int,
      sdk: r['sdk'] as int,
      installed: r['installed'] as String?,
      installedCode: r['installedCode'] as int?,
      sameSign: r['sameSign'] as bool,
      fits: r['fits'] as bool,
      icon: r['icon'] as Uint8List?,
      asks: (r['asks'] as List).cast<String>(),
    );
  }

  @override
  Future<List<String>> abis() async =>
      (await _call<List>('abis'))?.cast<String>() ?? await super.abis();

  @override
  Future<String> installParts(List<File> apks) => whileBusy(
    () async =>
        await _call<String>('installParts', {
          'paths': [for (final f in apks) f.path],
        }) ??
        'не удалось',
  );

  @override
  Future<bool> gameData(String id, List<File> files) async =>
      await _call<bool>('gameData', {
        'id': id,
        'paths': [for (final f in files) f.path],
      }) ??
      false;

  @override
  Future<bool> openApp(String id) async =>
      await _call<bool>('openApp', {'id': id}) ?? false;

  @override
  Future<String?> installedApk() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _window.invokeMethod<String>('apkPath');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> setWallpaper(File picture, int which) async {
    try {
      return await _window.invokeMethod<bool>('setWallpaper', {
            'path': picture.path,
            'which': which,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<({int from, int to, int bytes})>?> videoPartsPlan(
    String path,
    int limit,
  ) async {
    final m = await _call<Map<Object?, Object?>>('videoPartsPlan', {
      'path': path,
      'limit': limit,
    });
    final l = m?['parts'] as List?;
    if (l == null) return null;
    int n(Object? x, String k) => ((x! as Map)[k] as num).toInt();
    return [
      for (final x in l)
        (from: n(x, 'from'), to: n(x, 'to'), bytes: n(x, 'bytes')),
    ];
  }

  @override
  Future<String> videoPart(
    String path,
    File out,
    int from,
    int to, {
    required bool last,
  }) async =>
      await _call<String>('videoPart', {
        'path': path,
        'out': out.path,
        'from': from,
        'to': to,
        'last': last,
      }) ??
      'error';

  @override
  Future<String> videoJoin(List<String> paths, File out) async =>
      await _call<String>('videoJoin', {'paths': paths, 'out': out.path}) ??
      'error';

  @override
  Future<int> videoPartsDone() async =>
      (await _call<num>('videoPartsDone') ?? 0).toInt();

  @override
  Future<void> videoPartsStop() => _call<bool>('videoPartsStop');

  @override
  Future<String> videoCut(
    String path,
    File out,
    Duration from,
    Duration to,
  ) async {
    try {
      return await _window.invokeMethod<String>('videoCut', {
            'path': path,
            'out': out.path,
            'fromMs': from.inMilliseconds,
            'toMs': to.inMilliseconds,
          }) ??
          'error';
    } catch (_) {
      return 'error';
    }
  }

  @override
  Future<void> setBrightness(double? value) async {
    try {
      await _window.invokeMethod<bool>('setBrightness', {'value': value});
    } catch (_) {}
  }

  @override
  Future<void> keepScreenOn(bool on) async {
    try {
      await _window.invokeMethod<bool>('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  @override
  Future<int?> battery() async {
    try {
      return await _window.invokeMethod<int>('battery');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> volumeKeys(bool on) async {
    try {
      await _window.invokeMethod<bool>('volumeKeys', {'on': on});
    } catch (_) {}
  }

  @override
  Future<void> underCutout(bool on) async {
    try {
      await _window.invokeMethod<bool>('underCutout', {'on': on});
    } catch (_) {}
  }

  @override
  Future<double> brightness() async {
    try {
      return await _window.invokeMethod<double>('getBrightness') ?? 0.5;
    } catch (_) {
      return 0.5;
    }
  }

  @override
  Future<bool> enterPip(int width, int height) async {
    try {
      return await _window.invokeMethod<bool>('enterPip', {
            'w': width,
            'h': height,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _window.invokeMethod<T>(method, args);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<({int rate, int channels})?> soundDecode(String path, File out) async {
    final r = await _call<Map>('soundDecode', {'path': path, 'out': out.path});
    if (r == null) return null;
    if (r['full'] == true) throw FileSystemException('No space left', out.path);
    return (rate: r['rate'] as int, channels: r['channels'] as int);
  }

  @override
  Future<bool> soundEncode(
    File pcm,
    File out, {
    required int rate,
    int bits = 192000,
    int channels = 2,
  }) async =>
      await _call<bool>('soundEncode', {
        'path': pcm.path,
        'out': out.path,
        'rate': rate,
        'bits': bits,
        'channels': channels,
      }) ??
      false;

  @override
  Future<void> soundStop() => _call<bool>('soundStop');

  @override
  Future<VideoInfo?> videoInfo(String path) async {
    final r = await _call<Map>('videoInfo', {'path': path});
    if (r == null) return null;
    return VideoInfo(
      width: r['w'] as int,
      height: r['h'] as int,
      us: r['us'] as int,
      fps: (r['fps'] as num).toDouble(),
      bits: r['bits'] as int,
      sound: r['sound'] as bool,
    );
  }

  @override
  Future<void> videoStrip(
    String path,
    List<int> ms, {
    required int height,
    required Directory dir,
  }) => _call<bool>('videoStrip', {
    'path': path,
    'ms': ms,
    'height': height,
    'dir': dir.path,
  });

  @override
  Future<String> videoMake(Map<String, Object?> spec, File out) async =>
      await _call<String>('videoMake', {'spec': spec, 'out': out.path}) ??
      'error';

  @override
  Future<String> videoReverse(
    String path,
    File out, {
    required int from,
    required int to,
    int side = 0,
    required int bits,
  }) async =>
      await _call<String>('videoReverse', {
        'path': path,
        'out': out.path,
        'from': from,
        'to': to,
        'side': side,
        'bits': bits,
      }) ??
      'error';

  @override
  Future<double> videoProgress() async =>
      (await _call<int>('videoProgress') ?? 0) / 100;
  @override
  Future<void> videoStop() => _call<bool>('videoStop');
  @override
  Future<bool> pcmStart(int rate) async =>
      await _call<bool>('pcmStart', {'rate': rate}) ?? false;
  @override
  Future<void> pcmWrite(Uint8List data) =>
      _call<bool>('pcmWrite', {'data': data});
  @override
  Future<int> pcmHead() async => await _call<int>('pcmHead') ?? 0;
  @override
  Future<void> pcmStop() => _call<bool>('pcmStop');
  @override
  Future<bool> saveRingtone(File f, String name) async =>
      await _call<bool>('ringtone', {'path': f.path, 'name': name}) ?? false;

  @override
  Future<String> videoAudio(String path, File out) async {
    try {
      return await _window.invokeMethod<String>('videoAudio', {
            'path': path,
            'out': out.path,
          }) ??
          'error';
    } catch (_) {
      return 'error';
    }
  }

  @override
  Future<bool> videoFrame(
    String path,
    Duration at,
    File out, {
    int side = 0,
  }) async {
    try {
      return await _window.invokeMethod<bool>('videoFrame', {
            'path': path,
            'ms': at.inMilliseconds,
            'out': out.path,
            'side': side,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openSaved(SavedFile f) async {
    try {
      return await _window.invokeMethod<bool>('openSaved', {
            'uri': f.uri,
            'mime': f.mime,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> shareText(String text) =>
      whileBusy(() => SharePlus.instance.share(ShareParams(text: text)));

  @override
  Future<bool> addCalendarEvent({
    required String title,
    required DateTime start,
    bool allDay = false,
    bool weekly = false,
    String description = '',
  }) async {
    try {
      return await _window.invokeMethod<bool>('addCalendarEvent', {
            'title': title,
            'start': start.millisecondsSinceEpoch,
            'allDay': allDay,
            'weekly': weekly,
            'description': description,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openUrl(String url) => whileBusy(() async {
    try {
      return await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  });

  @override
  Future<String?> openFile(File f) => whileBusy(() async {
    try {
      return await _window.invokeMethod<String>('openFile', {'path': f.path});
    } catch (e) {
      return '$e';
    }
  });

  final _notes = FlutterLocalNotificationsPlugin();
  bool _notesReady = false;

  AndroidFlutterLocalNotificationsPlugin? get _android => _notes
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<String?> initNotifications(void Function(String payload) onTap) async {
    try {
      tzdata.initializeTimeZones();
      try {
        final zone = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(zone.identifier));
      } catch (_) {
        // Unknown zone name: fall back to UTC offsets (still correct now).
      }
      await _notes.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notification'),
        ),
        onDidReceiveNotificationResponse: (r) {
          if (r.payload != null) onTap(r.payload!);
        },
      );
      _notesReady = true;
      final launch = await _notes.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        return launch!.notificationResponse?.payload;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    try {
      return await whileBusy(
        () async => await _android?.requestNotificationsPermission() ?? true,
      );
    } catch (_) {
      return false;
    }
  }

  static const _workId = 7001;
  static const _doneId = 7002;

  AndroidNotificationDetails _workDetails(int? percent) =>
      AndroidNotificationDetails(
        'work',
        'Фоновые загрузки',
        channelDescription:
            'Пока идёт загрузка из Shikimori или скачивание обновления',
        importance: Importance.low,
        priority: Priority.low,
        icon: 'ic_notification',
        ongoing: true,
        onlyAlertOnce: true,
        showWhen: false,
        showProgress: true,
        maxProgress: 100,
        progress: percent ?? 0,
        indeterminate: percent == null,
        visibility: NotificationVisibility.private,
        category: AndroidNotificationCategory.progress,
      );

  @override
  Future<void> showWork(
    String title,
    String text, {
    int? percent,
    bool start = false,
  }) async {
    if (!_notesReady) return;
    final details = _workDetails(percent);
    try {
      if (start) {
        // A foreground service: Android does not freeze the app while it
        // runs, even with another app on screen.
        await _android?.startForegroundService(
          id: _workId,
          title: title,
          body: text,
          notificationDetails: details,
          startType: AndroidServiceStartType.startNotSticky,
          foregroundServiceTypes: {
            AndroidServiceForegroundType.foregroundServiceTypeDataSync,
          },
        );
        return;
      }
    } catch (_) {
      // Not allowed now: the line in the shade at least.
    }
    try {
      await _notes.show(
        id: _workId,
        title: title,
        body: text,
        notificationDetails: NotificationDetails(android: details),
      );
    } catch (_) {}
  }

  @override
  Future<void> hideWork() async {
    if (!_notesReady) return;
    try {
      await _android?.stopForegroundService();
    } catch (_) {}
    try {
      await _notes.cancel(id: _workId);
    } catch (_) {}
  }

  @override
  Future<void> notifyDone(String title, String text) async {
    if (!_notesReady) return;
    try {
      await _notes.show(
        id: _doneId,
        title: title,
        body: text,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'work_done',
            'Загрузка готова',
            channelDescription: 'Обновление скачано и ждёт установки',
            importance: Importance.high,
            priority: Priority.high,
            icon: 'ic_notification',
          ),
        ),
      );
    } catch (_) {}
  }

  @override
  Future<void> replaceNotifications(List<ScheduledNote> items) async {
    if (!_notesReady) return;
    try {
      // Only the scheduled ones: the line of a running download and «update
      // ready» stay.
      for (final r in await _notes.pendingNotificationRequests()) {
        await _notes.cancel(id: r.id);
      }
      final exact = await _android?.canScheduleExactNotifications() ?? false;
      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'reminders',
          'Напоминания',
          channelDescription: 'Напоминания из заметок и дни рождения',
          importance: Importance.high,
          priority: Priority.high,
          icon: 'ic_notification',
          // On the lock screen only "Notty: содержимое скрыто" is shown.
          visibility: NotificationVisibility.private,
          category: AndroidNotificationCategory.reminder,
        ),
      );
      for (final n in items) {
        try {
          await _notes.zonedSchedule(
            id: n.id,
            title: n.title,
            body: n.body,
            payload: n.payload,
            scheduledDate: tz.TZDateTime.from(n.at, tz.local),
            notificationDetails: details,
            androidScheduleMode: exact
                ? AndroidScheduleMode.exactAllowWhileIdle
                : AndroidScheduleMode.inexactAllowWhileIdle,
            matchDateTimeComponents: switch (n.repeat) {
              Repeat.none => null,
              Repeat.day => DateTimeComponents.time,
              Repeat.week => DateTimeComponents.dayOfWeekAndTime,
              Repeat.month => DateTimeComponents.dayOfMonthAndTime,
              Repeat.year => DateTimeComponents.dateAndTime,
            },
          );
        } catch (_) {
          // One that cannot be (its minute has just passed) stops no other.
        }
      }
    } catch (_) {}
  }

  static const _agent = 'Notty-app';

  /// The whole answer as text. A slow line is waited for as long as bytes
  /// keep coming; one that goes quiet for 10 s is given up (a provider
  /// that stalls answers never sends the rest: waiting longer only costs).
  static Future<String> _readAll(HttpClientResponse res) => res
      .timeout(const Duration(seconds: 10))
      .transform(utf8.decoder)
      .join()
      .timeout(const Duration(minutes: 3));

  /// Hosts whose connections went quiet halfway, with the piece size that
  /// comes whole: their files are fetched in such pieces, a new connection
  /// each. Only for a while ([_pieceFor] after the last stall), and at once
  /// no more when a file comes quickly and whole: the line is fine again (a
  /// VPN turned on), and pieces or small pictures on it only cost quality
  /// and time.
  static final _pieceHosts = <String, int>{};
  static final _stalledAt = <String, DateTime>{};

  /// The smallest piece that stalled lately: pieces grow while they come
  /// whole, up to just under it.
  static final _ceil = <String, (int, DateTime)>{};

  /// A provider stalls connections to sites behind Cloudflare in Russia at
  /// about 16 KB, counted with the connection's own start (the site's
  /// certificates, some 4–5 KB) and the answer's headers: a 12 KB piece did
  /// not fit and every one of them stalled. A piece that still stalls
  /// halves the size for that host, down to [_minPiece].
  static const _piece = 8 * 1024;
  static const _minPiece = 2 * 1024;
  static const _maxPiece = 512 * 1024;
  static const _pieceFor = Duration(seconds: 30);

  /// A piece comes in half a second or not at all: a connection that went
  /// dead is left soon and the piece asked for again. (Ten seconds each,
  /// one dead connection cost a picture all the time it had.)
  static const _pieceStart = Duration(seconds: 6);
  static const _pieceQuiet = Duration(seconds: 3);

  /// How long a stalled size holds pieces under it; after that they try
  /// bigger again (the line may be fine).
  @visibleForTesting
  static Duration ceilFor = const Duration(seconds: 20);

  static bool _cutting(String host) {
    final at = _stalledAt[host];
    if (at == null) return false;
    if (DateTime.now().difference(at) < _pieceFor) return true;
    _stalledAt.remove(host);
    _pieceHosts.remove(host);
    return false;
  }

  static void _stalled(String host, int piece) {
    _stalledAt[host] = DateTime.now();
    final c = _ceil[host];
    if (c == null || piece < c.$1 || _old(c.$2, ceilFor)) {
      _ceil[host] = (piece, DateTime.now());
    }
  }

  static bool _old(DateTime at, Duration d) =>
      DateTime.now().difference(at) >= d;

  /// The next piece after one came whole: twice as big, as long as it stays
  /// under the size that stalled lately.
  static int _grown(String host, int piece) {
    final next = piece * 2;
    if (next > _maxPiece) return piece;
    final c = _ceil[host];
    if (c != null && !_old(c.$2, ceilFor) && next >= c.$1) return piece;
    return next;
  }

  @override
  bool lineCuts(String url) => _cutting(Uri.parse(url).host);

  @override
  Future<Object?> postJson(String url, Object body) async {
    final client = HttpClient()..userAgent = _agent;
    try {
      final req = await client
          .postUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      req.headers.contentType = ContentType.json;
      req.headers.set('Accept', 'application/json');
      req.write(jsonEncode(body));
      final res = await req.close().timeout(const Duration(seconds: 15));
      final text = await _readAll(res);
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      return jsonDecode(text);
    } finally {
      client.close();
    }
  }

  @override
  Future<Object?> fetchJson(String url) async {
    final client = HttpClient()..userAgent = _agent;
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      req.headers.set('Accept', PlatformServices.jsonAccept(url));
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await _readAll(res);
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      return jsonDecode(body);
    } finally {
      client.close();
    }
  }

  @override
  Future<String> fetchText(String url) async {
    final client = HttpClient()..userAgent = _agent;
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await _readAll(res);
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      return body;
    } finally {
      client.close();
    }
  }

  @override
  Future<(Uint8List, String)> fetchPage(String url) async {
    final client = HttpClient()..userAgent = _agent;
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      req.headers.set('Accept', 'text/html,application/xhtml+xml,*/*;q=0.8');
      req.headers.set('Accept-Language', 'ru,en;q=0.7');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final out = BytesBuilder(copy: false);
      await for (final b in res.timeout(const Duration(seconds: 20))) {
        out.add(b);
        if (out.length > 60 << 20) throw const HttpException('60+ МБ');
      }
      return (out.takeBytes(), '${res.headers.contentType ?? ''}');
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> download(
    String url,
    File target, {
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final stop = cancelled ?? () => false;
    final st = _DlStats();
    final clock = Stopwatch()..start();
    try {
      await _download(url, target, onProgress, stop, st);
      final kb = (await target.length()) ~/ 1024;
      // More than the line let through when it was cut (16 KB), on one
      // connection, quickly and without a stall: it is fine now. Small
      // pieces coming quickly prove nothing: that is what they are for.
      final whole = st.pieces == 0 ? kb >= 20 : st.biggest >= 32 * 1024;
      if (st.stalls == 0 && whole && clock.elapsed.inSeconds < 4) {
        final host = Uri.parse(url).host;
        if (_stalledAt.remove(host) != null) {
          netLog?.call('$host: связь снова в порядке — большие картинки');
        }
        _pieceHosts.remove(host);
        _ceil.remove(host);
      }
      netLog?.call(
        '${_short(url)}: $kb КБ за ${_secs(clock)}'
        '${st.pieces > 0 ? ', кусков ${st.pieces}' : ''}'
        '${st.stalls > 0 ? ', обрывов ${st.stalls}' : ''}',
      );
    } catch (e) {
      netLog?.call(
        '${_short(url)}: ${e is _Cancelled ? 'брошено' : 'не скачалось ($e)'}'
        ' за ${_secs(clock)}'
        '${st.pieces > 0 ? ', кусков ${st.pieces}' : ''}'
        '${st.stalls > 0 ? ', обрывов ${st.stalls}' : ''}',
      );
      rethrow;
    }
  }

  static String _short(String url) {
    final u = Uri.parse(url);
    final name = u.pathSegments.isEmpty ? '' : u.pathSegments.last;
    return '${u.host}/…/${name.length > 24 ? '${name.substring(0, 24)}…' : name}';
  }

  static String _secs(Stopwatch w) =>
      '${(w.elapsedMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} с';

  Future<void> _download(
    String url,
    File target,
    void Function(int received, int total)? onProgress,
    bool Function() stop,
    _DlStats st,
  ) async {
    // What came is kept in ".part": a cut connection goes on from there.
    // Some providers cut every connection to a site after a few kilobytes
    // (Shikimori's pictures behind Cloudflare in Russia): as long as each
    // try brings more, it goes on at once; only tries that bring nothing
    // count, and wait a little.
    final part = File('${target.path}.part');
    Object? last;
    var empty = 0;
    for (var tries = 0; tries < 200 && empty < 4; tries++) {
      if (stop()) break;
      final before = await part.exists() ? await part.length() : 0;
      final host = Uri.parse(url).host;
      try {
        if (_cutting(host)) {
          await _downloadPieces(url, part, onProgress, stop, st);
        } else {
          await _downloadOnce(url, part, onProgress, stop);
        }
        if (stop()) break;
        await part.rename(target.path);
        return;
      } on OfflineException {
        rethrow;
      } on _Refused {
        rethrow;
      } on _Cancelled {
        break;
      } on _NoRanges {
        // The site does not give pieces: back to whole answers.
        _pieceHosts.remove(host);
        _stalledAt.remove(host);
      } on TimeoutException catch (e) {
        // Went quiet halfway: the line is cut after some kilobytes.
        last = e;
        st.stalls++;
        _pieceHosts[host] ??= _piece;
        _stalledAt[host] = DateTime.now();
      } catch (e) {
        last = e;
      }
      final after = await part.exists() ? await part.length() : 0;
      if (after > before) {
        empty = 0;
      } else {
        empty++;
        for (var i = 0; i < 10 * empty && !stop(); i++) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
    }
    if (stop()) {
      if (!goOn.contains(target.path) && await part.exists()) {
        await part.delete();
      }
      throw const _Cancelled();
    }
    throw last ?? const HttpException('Загрузка прервалась');
  }

  /// [url] into [part] a piece at a time, each on a new connection, going
  /// on from what [part] already holds.
  Future<void> _downloadPieces(
    String url,
    File part,
    void Function(int received, int total)? onProgress,
    bool Function() stop,
    _DlStats st,
  ) async {
    final host = Uri.parse(url).host;
    var total = -1;
    var have = await part.exists() ? await part.length() : 0;
    var fails = 0;
    while (total < 0 || have < total) {
      if (stop()) throw const _Cancelled();
      final piece = _pieceHosts[host] ?? _piece;
      final client = HttpClient()
        ..userAgent = _agent
        ..connectionTimeout = _pieceStart;
      try {
        final req = await client.getUrl(Uri.parse(url)).timeout(_pieceStart);
        req.headers.set('Range', 'bytes=$have-${have + piece - 1}');
        final res = await req.close().timeout(_pieceStart);
        if (res.statusCode == 416 && have > 0) {
          await res.drain<void>();
          return;
        }
        if (res.statusCode == 404) {
          await res.drain<void>();
          throw _Refused('HTTP 404');
        }
        if (res.statusCode != 206) {
          await res.drain<void>();
          throw _NoRanges();
        }
        final range = res.headers.value('content-range') ?? '';
        total = int.tryParse(range.split('/').last) ?? -1;
        final bytes = <int>[];
        await for (final c in res.timeout(_pieceQuiet)) {
          if (stop()) throw const _Cancelled();
          bytes.addAll(c);
        }
        await part.writeAsBytes(bytes, mode: FileMode.append, flush: true);
        have += bytes.length;
        fails = 0;
        st.pieces++;
        if (bytes.length > st.biggest) st.biggest = bytes.length;
        _pieceHosts[host] = _grown(host, piece);
        onProgress?.call(have, total);
        if (total < 0) return; // the site did not say how much: take it
      } on OfflineException {
        rethrow;
      } on _Refused {
        rethrow;
      } on _Cancelled {
        rethrow;
      } on _NoRanges {
        rethrow;
      } on TimeoutException {
        // Even this piece stalled: smaller ones from now on.
        st.stalls++;
        _stalled(host, piece);
        if (piece > _minPiece) _pieceHosts[host] = piece ~/ 2;
        if (++fails >= 5) rethrow;
      } catch (_) {
        // A piece cut short is fetched again; what came of it is dropped.
        if (++fails >= 5) rethrow;
        await Future.delayed(Duration(seconds: fails));
      } finally {
        client.close(force: true);
      }
    }
  }

  Future<void> _downloadOnce(
    String url,
    File part,
    void Function(int received, int total)? onProgress,
    bool Function() stop,
  ) async {
    final client = HttpClient()
      ..userAgent = _agent
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final have = await part.exists() ? await part.length() : 0;
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 30));
      if (have > 0) req.headers.set('Range', 'bytes=$have-');
      final res = await req.close().timeout(const Duration(seconds: 30));
      final IOSink sink;
      int got, total;
      if (res.statusCode == 206 && have > 0) {
        got = have;
        total = res.contentLength < 0 ? -1 : have + res.contentLength;
        sink = part.openWrite(mode: FileMode.append);
      } else if (res.statusCode == 200) {
        got = 0;
        total = res.contentLength;
        sink = part.openWrite();
      } else if (res.statusCode == 416 && have > 0) {
        // Everything was already here.
        await res.drain<void>();
        return;
      } else {
        await res.drain<void>();
        if (res.statusCode == 404) throw _Refused('HTTP 404');
        throw HttpException('HTTP ${res.statusCode}');
      }
      onProgress?.call(got, total);
      try {
        // A cut connection often just goes quiet: noticed after a few
        // seconds, then the rest comes in pieces (a good line is rarely
        // silent that long in the middle of a file).
        await for (final chunk in res.timeout(const Duration(seconds: 6))) {
          if (stop()) throw const _Cancelled();
          sink.add(chunk);
          got += chunk.length;
          onProgress?.call(got, total);
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) {
        throw const HttpException('Загрузка прервалась');
      }
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<Directory> backupDir() async {
    // A public folder survives uninstalling the app; fall back to the app's
    // own external folder when the phone does not allow writing there.
    final public = Directory('/storage/emulated/0/Documents/Notty');
    try {
      await public.create(recursive: true);
      final probe = File('${public.path}/.probe');
      await probe.writeAsString('ok');
      await probe.delete();
      return public;
    } catch (_) {}
    final ext = await getExternalStorageDirectory();
    final d = Directory(
      '${(ext ?? await getApplicationDocumentsDirectory()).path}/backups',
    );
    await d.create(recursive: true);
    return d;
  }

  @override
  Future<void> copy(String text, {Duration? clearAfter}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (clearAfter != null) {
      Future.delayed(clearAfter, () async {
        final cur = await Clipboard.getData(Clipboard.kTextPlain);
        if (cur?.text == text) {
          await Clipboard.setData(const ClipboardData(text: ''));
        }
      });
    }
  }
}

/// MIME type by file extension, for saving into public folders.
String _mimeOf(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'jpg' || 'jpeg' || 'jfif' || 'jpe' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'bmp' => 'image/bmp',
    'heic' => 'image/heic',
    'heif' => 'image/heif',
    'avif' => 'image/avif',
    'tif' || 'tiff' => 'image/tiff',
    'svg' => 'image/svg+xml',
    'jxl' => 'image/jxl',
    'psd' => 'image/vnd.adobe.photoshop',
    'dng' => 'image/x-adobe-dng',
    'mp4' => 'video/mp4',
    'm4a' || 'aac' => 'audio/mp4',
    'mp3' => 'audio/mpeg',
    'ogg' => 'audio/ogg',
    'pdf' => 'application/pdf',
    'epub' => 'application/epub+zip',
    'txt' => 'text/plain',
    'zip' => 'application/zip',
    'p12' || 'pfx' => 'application/x-pkcs12',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    _ => 'application/octet-stream',
  };
}

/// The server says no (no such file): asking again will not help.
/// A site that answered a request for a piece with the whole file.
class _NoRanges implements Exception {}

class _DlStats {
  int pieces = 0;
  int stalls = 0;

  /// The biggest piece that came whole.
  int biggest = 0;
}

/// The caller no longer wants the file.
class _Cancelled implements Exception {
  const _Cancelled();
}

class _Refused extends HttpException {
  const _Refused(super.message);
}

/// A picked file and how to let it go (a descriptor closed, a copy
/// deleted).
class PickedFile {
  final File file;
  final Future<void> Function() release;

  /// As it is called where it lies: [file] may be a bare descriptor.
  final String name;
  PickedFile(this.file, this.release, {String? name})
    : name = name ?? file.uri.pathSegments.last;
}
