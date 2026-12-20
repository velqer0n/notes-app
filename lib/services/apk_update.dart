/// Getting the new APK with as little downloaded as can be: a patch to the
/// installed one (a few MB), else the gzip copy (about half), else the APK
/// itself. Each way ends with the SHA-256 the release lists, so a wrong
/// patch or a broken file only means the next way, never a bad install
/// (and Android checks the signature on top).
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/bspatch.dart';
import '../data/updates.dart';
import 'platform_services.dart';

/// How it came: shown in the bar and the journal.
enum ApkWay { patch, gzip, full }

/// Downloads [r]'s APK into [done]. [build]: the installed version, for the
/// patch from it. Null when the file did not come whole.
Future<(File, ApkWay)?> fetchApk(
  PlatformServices s,
  Release r,
  File done, {
  required int build,
  bool Function()? cancelled,
  void Function(int got, int all, ApkWay way)? onProgress,
  void Function()? onChecking,
  void Function(String)? log,
}) async {
  ApkEntry? entry;
  try {
    entry = ApkEntry.parse(await s.fetchJson(r.manifestUrl), r.apkName);
  } catch (_) {
    // An older release, or no answer: the APK as before.
  }
  final part = File('${done.path}.part');
  Future<void> clean() async {
    for (final f in [
      part,
      File('${part.path}.part'),
      File('${done.path}.gz'),
    ]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  // Already here whole from an earlier tap.
  if (await done.exists()) {
    final ok = entry != null
        ? await _shaOf(done.path) == entry.sha256
        : r.size > 0 && await done.length() == r.size;
    if (ok) return (done, ApkWay.full);
    await done.delete();
  }
  await clean();

  Future<File?> finish(ApkWay way) async {
    final e = entry;
    if (e != null && await _shaOf(part.path) != e.sha256) {
      log?.call('Обновление: ${_name(way)} не сошлось с контрольной суммой');
      await clean();
      return null;
    }
    return part.rename(done.path);
  }

  // 1. A patch to the installed APK.
  final patch = entry?.patches[build];
  if (entry != null && patch != null) {
    final old = await s.installedApk();
    if (old != null &&
        await File(old).exists() &&
        await File(old).length() == patch.oldSize) {
      final pf = File('${done.path}.patch');
      try {
        await s.download(
          r.fileUrl(patch.name),
          pf,
          cancelled: cancelled,
          onProgress: (g, a) => onProgress?.call(g, a, ApkWay.patch),
        );
        if (cancelled?.call() ?? false) throw const _Stopped();
        onChecking?.call();
        final made = await Isolate.run(
          _patchJob(old, pf.path, part.path, patch.oldSha256),
        );
        if (made) {
          final f = await finish(ApkWay.patch);
          if (f != null) return (f, ApkWay.patch);
        } else {
          log?.call('Обновление: установленная версия не та — качаю целиком');
        }
      } on _Stopped {
        rethrow;
      } catch (e) {
        if (cancelled?.call() ?? false) rethrow;
        log?.call('Обновление: заплатка не подошла ($e) — качаю целиком');
      } finally {
        if (await pf.exists()) await pf.delete();
      }
      await clean();
    }
  }

  // 2. The gzip copy.
  final gz = entry?.gz;
  if (gz != null) {
    final gf = File('${done.path}.gz');
    try {
      await s.download(
        r.fileUrl(gz.$1),
        gf,
        cancelled: cancelled,
        onProgress: (g, a) => onProgress?.call(g, a, ApkWay.gzip),
      );
      if (cancelled?.call() ?? false) throw const _Stopped();
      onChecking?.call();
      await gf.openRead().transform(gzip.decoder).pipe(part.openWrite());
      final f = await finish(ApkWay.gzip);
      if (f != null) return (f, ApkWay.gzip);
    } on _Stopped {
      rethrow;
    } catch (e) {
      if (cancelled?.call() ?? false) rethrow;
      log?.call('Обновление: сжатая копия не скачалась ($e) — качаю APK');
    } finally {
      if (await gf.exists()) await gf.delete();
    }
    await clean();
  }

  // 3. The APK itself.
  var total = 0;
  await s.download(
    r.apkUrl,
    part,
    cancelled: cancelled,
    onProgress: (g, a) {
      if (a > 0) total = a;
      onProgress?.call(g, a, ApkWay.full);
    },
  );
  onChecking?.call();
  final want = entry?.size ?? (total > 0 ? total : r.size);
  final got = await part.exists() ? await part.length() : 0;
  if (got == 0 || (want > 0 && got != want)) {
    await clean();
    return null;
  }
  final f = await finish(ApkWay.full);
  return f == null ? null : (f, ApkWay.full);
}

String _name(ApkWay w) => switch (w) {
  ApkWay.patch => 'собранная из заплатки',
  ApkWay.gzip => 'сжатая копия',
  ApkWay.full => 'скачанная',
};

class _Stopped implements Exception {
  const _Stopped();
}

Future<String> _shaOf(String path) =>
    Isolate.run(() => sha256Hex(File(path).readAsBytesSync()));

/// The isolate's work, made here: a closure made inside [fetchApk] would
/// carry its whole scope (futures, callbacks) and cannot be sent.
bool Function() _patchJob(String old, String patch, String out, String sha) =>
    () => _applyPatch(old, patch, out, sha);

/// In an isolate: the installed APK at [oldPath] (checked against
/// [oldSha]) and the patch at [patchPath] make the new one at [outPath].
/// False when the installed APK is not the one the patch is for.
bool _applyPatch(
  String oldPath,
  String patchPath,
  String outPath,
  String oldSha,
) {
  final old = File(oldPath).readAsBytesSync();
  if (sha256Hex(old) != oldSha) return false;
  final out = bspatch(
    old,
    Uint8List.fromList(File(patchPath).readAsBytesSync()),
  );
  File(outPath).writeAsBytesSync(out, flush: true);
  return true;
}
