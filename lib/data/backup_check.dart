import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

import '../core/crypto.dart';
import 'copy_parts.dart';
import 'models.dart';
import 'vault.dart' show Vault;
import 'vault_store.dart';

/// What [checkBackup] found in a copy.
class BackupReport {
  /// Notes and folders that open.
  int notes = 0;
  int badNotes = 0;

  /// Photos, sounds, videos and files that open.
  int files = 0;

  /// Names of those that do not.
  final List<String> badFiles = [];

  /// Names of those the notes have and the copy does not.
  final List<String> lost = [];

  /// The parts left out of the copy on purpose, and how many files of them
  /// the notes have.
  final Map<CopyPart, int> without = {};

  bool get ok => badNotes == 0 && badFiles.isEmpty && lost.isEmpty;
}

/// Whether [password] opens the copy: only its key is looked at. A copy
/// broken in another way passes, the restoring says what is wrong with it.
Future<bool> backupOpens(File backup, String password) async {
  final input = InputFileStream(backup.path);
  try {
    final e = ZipDecoder()
        .decodeStream(input)
        .files
        .firstWhere((e) => e.name == 'meta.json');
    await VaultStore.unwrap(
      jsonDecode(utf8.decode(e.readBytes()!)) as Map<String, dynamic>,
      password,
    );
    return true;
  } on WrongPasswordException {
    return false;
  } catch (_) {
    return true;
  } finally {
    await input.close();
  }
}

/// Opens every note of the copy [backup] and, when [deep], every file in it
/// to the last byte: nothing is unpacked to the disk and nothing changes.
/// Needs its data [key] or its [password]; with another one it throws
/// [WrongPasswordException]. [onPart] hears how much is done (0…1), its
/// false stops the work.
Future<BackupReport> checkBackup(
  File backup, {
  List<int>? key,
  String? password,
  bool deep = true,
  bool Function(double part)? onPart,
}) async {
  final input = InputFileStream(backup.path);
  try {
    final Archive zip;
    try {
      zip = ZipDecoder().decodeStream(input);
    } catch (_) {
      throw const CorruptDataException(
        'файл не читается: это не копия Notty или она записана не до конца',
      );
    }
    final all = {for (final e in zip.files) e.name: e};
    Uint8List? bytes(String name) => all[name]?.readBytes();
    final Map<String, dynamic> meta;
    try {
      meta =
          jsonDecode(utf8.decode(bytes('meta.json')!)) as Map<String, dynamic>;
    } catch (_) {
      throw const CorruptDataException('это не резервная копия Notty');
    }
    final c = await Cipher.fromBytes(
      password == null ? key! : await VaultStore.unwrap(meta, password),
    );
    final r = BackupReport();
    if (bytes(VaultStore.copyInfo) case final b?) {
      Set<CopyPart> skipped;
      try {
        skipped = CopyPart.fromJson(
          (jsonDecode(utf8.decode(b)) as Map)['without'] ??
              const ['videos', 'chapters'],
        );
      } catch (_) {
        skipped = const {};
      }
      for (final p in skipped) {
        r.without[p] = 0;
      }
    }

    final total = all.values.fold<int>(0, (a, e) => a + e.size);
    var done = 0;
    void went(int n) {
      done += n;
      if (onPart != null && !onPart(total == 0 ? 1 : done / total)) {
        throw const FileStoppedException();
      }
    }

    final nodes = <Node>[];
    for (final e in all.values.where((e) => e.name.startsWith('nodes/'))) {
      if (e.name.endsWith('.top')) continue;
      try {
        final j = jsonDecode(await c.decryptString(e.readBytes()!)) as Map;
        Object? top;
        try {
          if (bytes(e.name.replaceFirst('.bin', '.top')) case final b?) {
            top = jsonDecode(await c.decryptString(b));
          }
        } catch (_) {
          // Spoiled: the note opens as it was before, like in the app.
        }
        nodes.add(
          Node.fromJson(VaultStore.joinTop(j.cast<String, dynamic>(), top)),
        );
        r.notes++;
      } catch (_) {
        r.badNotes++;
      }
      went(e.size);
    }
    // Not one opens: it is another notebook's copy, not a broken one.
    if (r.notes == 0 && r.badNotes > 0 && password == null) {
      throw const WrongPasswordException();
    }
    var media = const <String, dynamic>{};
    try {
      if (bytes('media.bin') case final b?) {
        media = (jsonDecode(await c.decryptString(b)) as Map)
            .cast<String, dynamic>();
      }
    } catch (_) {
      r.badFiles.add('альбомы и избранное');
    }

    final names = blobsOf(nodes, media);
    final parts = copyPartsOf(nodes, media);
    for (final MapEntry(key: id, value: a) in names.entries) {
      if (all.containsKey('files/$id.bin')) continue;
      if (r.without[parts[id]] case final n?) {
        r.without[parts[id]!] = n + 1;
      } else {
        r.lost.add(a.name);
      }
    }
    if (!deep) return r;
    for (final e in all.values.where((e) => e.name.startsWith('files/'))) {
      final id = e.name.substring(6, e.name.length - 4);
      final s = e.rawContent!.getStream();
      try {
        await c
            .decryptChunks((n) async => s.readBytes(n).toUint8List(), s.length)
            .forEach((_) {});
        r.files++;
      } catch (_) {
        r.badFiles.add(names[id]?.name ?? 'файл без заметки');
      }
      went(e.size);
    }
    return r;
  } finally {
    await input.close();
  }
}

const _shut = 'в закрытой папке';
const _aged = 'из скрытого по возрасту';

/// Opens every photo, sound, video and file that [v] keeps to the last byte.
/// [BackupReport.lost]: not on the phone any more; [BackupReport.badFiles]:
/// spoiled. Each is named with the note it lies in.
Future<BackupReport> checkFiles(
  Vault v, {
  bool Function(double part)? onPart,
}) async {
  await v.flush();
  final r = BackupReport()..badNotes = v.broken.length;
  final where = <String, String>{};
  for (final n in v.all) {
    r.notes++;
    // The name of what lies behind a password is not told.
    final name = v.isHidden(n) || v.isBehindLock(n)
        ? _shut
        : v.isAgeOut(n)
        ? _aged
        : '«${n.displayTitle}»';
    for (final a in n.attachments) {
      if (!a.hasBlob) continue;
      where[a.id] ??= name;
      if (a.orig case final o?) where[o] ??= name;
    }
  }
  final files = blobsOf(v.all, v.media.toJson());
  final sizes = <String, int>{};
  for (final id in files.keys) {
    final f = v.store.attachmentFile(id);
    sizes[id] = await f.exists() ? await f.length() : -1;
  }
  final total = sizes.values.fold<int>(0, (a, s) => a + (s < 0 ? 0 : s));
  var done = 0;
  for (final MapEntry(key: id, value: a) in files.entries) {
    final place = where[id];
    final name = place == _shut || place == _aged
        ? 'файл $place'
        : '${a.name} — ${place ?? 'в корзине'}';
    if (sizes[id]! < 0) {
      r.lost.add(name);
      continue;
    }
    try {
      await for (final part in v.cipher.decryptFileChunks(
        v.store.attachmentFile(id),
      )) {
        done += part.length;
        if (onPart != null && !onPart(total == 0 ? 1 : done / total)) {
          throw const FileStoppedException();
        }
      }
      r.files++;
    } on FileStoppedException {
      rethrow;
    } catch (_) {
      r.badFiles.add(name);
    }
  }
  return r;
}
