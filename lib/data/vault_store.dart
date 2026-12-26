import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import 'models.dart';

/// On-disk layout of a vault directory:
///
/// ```
/// meta.json            kdf params + data key encrypted with the master password
/// settings.json        non-secret app settings
/// nodes/<id>.bin       one encrypted JSON document per folder/note
/// files/<id>.bin       encrypted attachments (chunked)
/// history/<id>.bin     encrypted earlier versions of a note
/// ```
class VaultStore {
  static const formatVersion = 1;
  static const defaultIterations = 210000;

  final Directory root;
  VaultStore(this.root);

  File get _metaFile => File(p.join(root.path, 'meta.json'));
  File get settingsFile => File(p.join(root.path, 'settings.json'));
  Directory get nodesDir => Directory(p.join(root.path, 'nodes'));
  Directory get filesDir => Directory(p.join(root.path, 'files'));
  Directory get historyDir => Directory(p.join(root.path, 'history'));

  Future<bool> exists() => _metaFile.exists();

  Future<Map<String, dynamic>> _readMeta() async {
    final j =
        jsonDecode(await _metaFile.readAsString()) as Map<String, dynamic>;
    if ((j['format'] as int?) != formatVersion) {
      throw const CorruptDataException('неизвестная версия хранилища');
    }
    return j;
  }

  /// Creates a new empty vault and returns its raw data key.
  Future<List<int>> create(
    String password, {
    int iterations = defaultIterations,
  }) async {
    if (await exists()) throw StateError('Хранилище уже существует');
    await nodesDir.create(recursive: true);
    await filesDir.create(recursive: true);
    final dataKey = randomBytes(32);
    await _writeMeta(password, dataKey, iterations);
    return dataKey;
  }

  Future<void> _writeMeta(
    String password,
    List<int> dataKey,
    int iterations,
  ) async {
    final salt = randomBytes(16);
    final kek = await Cipher.fromBytes(
      await Cipher.deriveKey(password, salt, iterations),
    );
    final wrapped = await kek.encrypt(dataKey);
    final meta = {
      'format': formatVersion,
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': iterations,
      'salt': base64Encode(salt),
      'wrappedKey': base64Encode(wrapped),
    };
    await writeAtomic(_metaFile, utf8.encode(jsonEncode(meta)));
  }

  /// Returns the raw data key, or throws [WrongPasswordException].
  Future<List<int>> unlock(String password) async =>
      unwrap(await _readMeta(), password);

  /// The data key out of [meta] (the contents of meta.json).
  static Future<List<int>> unwrap(
    Map<String, dynamic> meta,
    String password,
  ) async {
    final salt = base64Decode(meta['salt'] as String);
    final kek = await Cipher.fromBytes(
      await Cipher.deriveKey(password, salt, meta['iterations'] as int),
    );
    return kek.decrypt(base64Decode(meta['wrappedKey'] as String));
  }

  /// Re-wraps the same data key, so no note has to be re-encrypted.
  Future<void> changePassword(String oldPassword, String newPassword) async {
    final key = await unlock(oldPassword);
    final meta = await _readMeta();
    await _writeMeta(newPassword, key, meta['iterations'] as int);
  }

  // ---------------- nodes ----------------

  File nodeFile(String id) => _nodeFile(id);
  File _nodeFile(String id) => File(p.join(nodesDir.path, '$id.bin'));

  Future<void> writeNode(Cipher c, Node n) async {
    final enc = await c.encryptString(jsonEncode(n.toJson()));
    await writeAtomic(_nodeFile(n.id), enc);
  }

  Future<void> deleteNode(String id) async {
    final f = _nodeFile(id);
    if (await f.exists()) await f.delete();
  }

  /// Loads every node. Unreadable files are reported, not fatal, so one
  /// damaged note never locks the user out of everything else.
  Future<({List<Node> nodes, List<String> broken})> readAll(Cipher c) async {
    final nodes = <Node>[];
    final broken = <String>[];
    if (!await nodesDir.exists()) return (nodes: nodes, broken: broken);
    final files = [
      await for (final e in nodesDir.list())
        if (e is File && e.path.endsWith('.bin')) e,
    ];
    // Many at once: one by one, a big vault (a whole universe pack) waited
    // on each file and each decryption in turn, which made opening slow.
    Future<void> one(File e) async {
      try {
        final json = await c.decryptString(await e.readAsBytes());
        nodes.add(Node.fromJson(jsonDecode(json) as Map<String, dynamic>));
      } catch (_) {
        broken.add(p.basename(e.path));
      }
    }

    for (var i = 0; i < files.length; i += 32) {
      await Future.wait(files.skip(i).take(32).map(one));
    }
    return (nodes: nodes, broken: broken);
  }

  // ---------------- attachments ----------------

  File attachmentFile(String id) => File(p.join(filesDir.path, '$id.bin'));

  Future<int> importAttachment(
    Cipher c,
    File source,
    String id, {
    bool Function(int done, int all)? onPart,
  }) async {
    await filesDir.create(recursive: true);
    return c.encryptFile(source, attachmentFile(id), onPart: onPart);
  }

  Future<void> deleteAttachment(String id) async {
    for (final f in [attachmentFile(id), stillFile(id)]) {
      if (await f.exists()) await f.delete();
    }
  }

  // ---------------- previews of videos ----------------

  /// Made again when missing, so no backup carries them.
  Directory get stillsDir => Directory(p.join(root.path, 'stills'));
  File stillFile(String id) => File(p.join(stillsDir.path, '$id.bin'));

  // ---------------- history ----------------

  File historyFile(String id) => _historyFile(id);
  File _historyFile(String id) => File(p.join(historyDir.path, '$id.bin'));

  Future<List<Map<String, dynamic>>> readHistory(Cipher c, String id) async {
    final f = _historyFile(id);
    if (!await f.exists()) return [];
    try {
      final j = jsonDecode(await c.decryptString(await f.readAsBytes()));
      return ((j as Map)['versions'] as List)
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// The change of the note (by its date) already shown to the reader;
  /// lies beside the versions and goes with the next one written.
  Future<int> readSeen(Cipher c, String id) async {
    final f = _historyFile(id);
    if (!await f.exists()) return 0;
    try {
      final j = jsonDecode(await c.decryptString(await f.readAsBytes()));
      return ((j as Map)['seen'] as int?) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> writeHistory(
    Cipher c,
    String id,
    List<Map<String, dynamic>> versions, {
    int seen = 0,
  }) async {
    if (versions.isEmpty) return deleteHistory(id);
    final enc = await c.encryptString(
      jsonEncode({'versions': versions, if (seen > 0) 'seen': seen}),
    );
    await writeAtomic(_historyFile(id), enc);
  }

  Future<void> deleteHistory(String id) async {
    final f = _historyFile(id);
    if (await f.exists()) await f.delete();
  }

  // ---------------- own templates ----------------

  File get templatesFile => File(p.join(root.path, 'templates.bin'));

  Future<List<dynamic>> readTemplates(Cipher c) async {
    try {
      if (await templatesFile.exists()) {
        final s = await c.decryptString(await templatesFile.readAsBytes());
        return (jsonDecode(s) as List?) ?? const [];
      }
    } catch (_) {}
    return const [];
  }

  Future<void> writeTemplates(Cipher c, List<Map<String, dynamic>> t) async =>
      writeAtomic(templatesFile, await c.encryptString(jsonEncode(t)));

  // ---------------- signatures ----------------

  File get signsFile => File(p.join(root.path, 'signs.bin'));

  /// Not read is not the same as none: a write after that would lose them.
  Future<List<dynamic>> readSigns(Cipher c) async {
    if (!await signsFile.exists()) return const [];
    return jsonDecode(await c.decryptString(await signsFile.readAsBytes()))
        as List;
  }

  Future<void> writeSigns(Cipher c, List<Map<String, dynamic>> l) async =>
      writeAtomic(signsFile, await c.encryptString(jsonEncode(l)));

  // ---------------- albums, favourites, media trash ----------------

  File get mediaFile => File(p.join(root.path, 'media.bin'));

  Future<Map<String, dynamic>> readMedia(Cipher c) async {
    try {
      if (await mediaFile.exists()) {
        final s = await c.decryptString(await mediaFile.readAsBytes());
        return (jsonDecode(s) as Map?)?.cast<String, dynamic>() ?? {};
      }
    } catch (_) {}
    return {};
  }

  Future<void> writeMedia(Cipher c, Map<String, dynamic> m) async =>
      writeAtomic(mediaFile, await c.encryptString(jsonEncode(m)));

  // ---------------- settings ----------------

  Future<Map<String, dynamic>> readSettings() async {
    try {
      if (await settingsFile.exists()) {
        return jsonDecode(await settingsFile.readAsString())
            as Map<String, dynamic>;
      }
    } catch (_) {}
    return {};
  }

  Future<void> writeSettings(Map<String, dynamic> s) =>
      writeAtomic(settingsFile, utf8.encode(jsonEncode(s)));

  // ---------------- backup ----------------

  /// In a copy made without videos: says so, `{"noVideo": true}`.
  static const copyInfo = 'copy.json';

  /// How much a copy takes, but for attachments [without].
  Future<int> backupSize({Set<String> without = const {}}) async {
    var sum = 0;
    for (final dir in [nodesDir, filesDir, historyDir]) {
      if (!await dir.exists()) continue;
      await for (final e in dir.list()) {
        if (e is! File || !e.path.endsWith('.bin')) continue;
        if (without.contains(p.basenameWithoutExtension(e.path))) continue;
        try {
          sum += await e.length();
        } on FileSystemException {
          // Deleted meanwhile.
        }
      }
    }
    return sum;
  }

  /// Writes the whole (already encrypted) vault into a zip file.
  /// Opening a backup always needs the master password it was made with.
  /// Attachments [without] (their ids) stay out: videos, in a light copy.
  Future<File> exportBackup(
    File target, {
    Set<String> without = const {},
  }) async {
    final enc = ZipFileEncoder();
    // Contents are encrypted, compressing them only costs time.
    enc.create(target.path, level: ZipFileEncoder.store);
    // media.bin: albums, favourites, marks, the media trash.
    for (final name in [
      'meta.json',
      'settings.json',
      'templates.bin',
      'media.bin',
      'signs.bin',
    ]) {
      final f = File(p.join(root.path, name));
      if (await f.exists()) await enc.addFile(f, name);
    }
    if (without.isNotEmpty) {
      enc.addArchiveFile(
        ArchiveFile.string(copyInfo, jsonEncode({'noVideo': true})),
      );
    }
    for (final dir in [nodesDir, filesDir, historyDir]) {
      if (!await dir.exists()) continue;
      await for (final e in dir.list()) {
        if (e is File && e.path.endsWith('.bin')) {
          if (dir.path == filesDir.path &&
              without.contains(p.basenameWithoutExtension(e.path))) {
            continue;
          }
          try {
            await enc.addFile(
              e,
              '${p.basename(dir.path)}/${p.basename(e.path)}',
            );
          } on FileSystemException {
            // Deleted while the copy was being made (the app keeps working
            // during an automatic backup): simply not part of this copy.
          }
        }
      }
    }
    await enc.close();
    return target;
  }

  /// Replaces this vault with the contents of [backup] after checking that
  /// [password] opens it. The current vault is kept until the very end, so a
  /// broken backup never destroys existing data. What its notes show but it
  /// does not hold (videos of a light copy) is kept from here, when the
  /// copy is of this very vault: [mine] is its data key.
  Future<void> importBackup(
    File backup,
    String password, {
    List<int>? mine,
  }) async {
    final parent = root.parent;
    final staging = Directory(
      p.join(parent.path, '${p.basename(root.path)}_import'),
    );
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    try {
      // extractFileToDisk picks the format from the extension.
      var source = backup;
      if (p.extension(backup.path).toLowerCase() != '.zip') {
        source = await backup.copy(p.join(parent.path, 'import_tmp.zip'));
      }
      try {
        await extractFileToDisk(source.path, staging.path);
      } finally {
        if (source.path != backup.path) await source.delete();
      }
      final staged = VaultStore(staging);
      if (!await staged.exists()) {
        throw const CorruptDataException('это не резервная копия Notty');
      }
      final key = await staged.unlock(password); // throws on wrong password
      final cipher = await Cipher.fromBytes(key);
      final check = await staged.readAll(cipher);
      if (check.nodes.isEmpty && check.broken.isNotEmpty) {
        throw const CorruptDataException('резервная копия повреждена');
      }
      final same =
          mine != null &&
          mine.length == key.length &&
          [for (var i = 0; i < key.length; i++) key[i] ^ mine[i]]
              .every((x) => x == 0);
      final wanted = same
          ? blobsOf(check.nodes, await staged.readMedia(cipher))
          : const <String, Attachment>{};
      final info = File(p.join(staging.path, copyInfo));
      if (await info.exists()) await info.delete();
      final old = Directory(
        p.join(parent.path, '${p.basename(root.path)}_old'),
      );
      if (await old.exists()) await old.delete(recursive: true);
      if (await root.exists()) await root.rename(old.path);
      await staging.rename(root.path);
      final before = VaultStore(old);
      for (final id in wanted.keys) {
        final f = before.attachmentFile(id);
        if (!await f.exists() || await attachmentFile(id).exists()) continue;
        await filesDir.create(recursive: true);
        await f.rename(attachmentFile(id).path);
      }
      if (await old.exists()) await old.delete(recursive: true);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}

/// Every file on disk that [nodes] and the media trash of [media]
/// (media.bin) need, with what it belongs to; an edited file's original too.
Map<String, Attachment> blobsOf(
  Iterable<Node> nodes, [
  Map<String, dynamic> media = const {},
]) => {
  for (final a in [
    for (final n in nodes) ...n.attachments,
    for (final t in (media['trash'] as List?) ?? const [])
      if (t is Map && t['a'] is Map)
        Attachment.fromJson((t['a'] as Map).cast<String, dynamic>()),
  ])
    if (a.hasBlob) ...{a.id: a, if (a.orig != null) a.orig!: a},
};

/// Write to a temporary file then rename: a crash mid-write never leaves a
/// half-written note behind.
Future<void> writeAtomic(File f, List<int> bytes) async {
  await f.parent.create(recursive: true);
  final tmp = File('${f.path}.tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  await tmp.rename(f.path);
}
