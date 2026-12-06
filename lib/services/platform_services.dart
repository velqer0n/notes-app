import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:local_auth/local_auth.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Everything that talks to the phone. Kept behind an interface so the UI
/// can be tested without a device.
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

  Future<bool> biometricsAvailable();
  Future<bool> authenticate(String reason);
  Future<void> storeBiometricKey(List<int> key);
  Future<List<int>?> readBiometricKey();
  Future<void> clearBiometricKey();

  Future<File?> pickImage({required bool camera, bool compress = true});

  /// Deletes a picker's temporary copy after it was encrypted into the vault,
  /// so no unencrypted duplicate stays on the phone. Never touches originals.
  Future<void> discardPicked(File f);
  Future<List<File>> pickFiles();
  Future<File?> pickBackup();

  Future<bool> startRecording(String path);
  Future<String?> stopRecording();
  Future<void> cancelRecording();

  Future<void> setSecureScreen(bool on);
  Future<void> shareFile(File f, {String? text});
  Future<void> shareText(String text);
  Future<bool> openUrl(String url);
  Future<String?> openFile(File f);
  Future<void> copy(String text, {Duration? clearAfter});
}

class RealPlatformServices extends PlatformServices {
  static const _window = MethodChannel('notty/window');
  final _auth = LocalAuthentication();
  final _secure = const FlutterSecureStorage();
  final _picker = ImagePicker();
  final _recorder = AudioRecorder();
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
      return await whileBusy(() => _auth.authenticate(
            localizedReason: reason,
            biometricOnly: true,
          ));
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

  @override
  Future<File?> pickImage({required bool camera, bool compress = true}) =>
      whileBusy(() async {
        // Phone photos are 3–10 MB; 2048 px at 85% is ~300–600 KB and still sharp.
        final x = await _picker.pickImage(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          maxWidth: compress ? 2048 : null,
          maxHeight: compress ? 2048 : null,
          imageQuality: compress ? 85 : null,
        );
        return x == null ? null : File(x.path);
      });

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

  @override
  Future<File?> pickBackup() => whileBusy(() async {
        final r = await FilePicker.pickFiles();
        final path = r.isEmpty ? null : r.first.path;
        return path == null ? null : File(path);
      });

  @override
  Future<bool> startRecording(String path) async {
    if (!await whileBusy(_recorder.hasPermission)) return false;
    await _recorder.start(const RecordConfig(encoder: AudioEncoder.aacLc), path: path);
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
        () => SharePlus.instance.share(ShareParams(files: [XFile(f.path)], text: text)),
      );

  @override
  Future<void> shareText(String text) =>
      whileBusy(() => SharePlus.instance.share(ShareParams(text: text)));

  @override
  Future<bool> openUrl(String url) => whileBusy(() async {
        try {
          return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        } catch (_) {
          return false;
        }
      });

  @override
  Future<String?> openFile(File f) => whileBusy(() async {
        final r = await OpenFilex.open(f.path);
        return r.type == ResultType.done ? null : r.message;
      });

  @override
  Future<void> copy(String text, {Duration? clearAfter}) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (clearAfter != null) {
      Future.delayed(clearAfter, () async {
        final cur = await Clipboard.getData(Clipboard.kTextPlain);
        if (cur?.text == text) await Clipboard.setData(const ClipboardData(text: ''));
      });
    }
  }
}
