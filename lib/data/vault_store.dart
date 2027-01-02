import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import '../core/crypto.dart';
import 'copy_parts.dart';
import 'models.dart';

/// On-disk layout of a vault directory:
///
/// ```
/// meta.json            kdf params + data key encrypted with the master password
/// settings.json        non-secret app settings
/// nodes/<id>.bin       one encrypted JSON document per folder/note
/// nodes/<id>.top       a long note without its parts, when only that changed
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

  /// Files on their way in from the phone, piece by piece (see MoveIn).
  Directory get movingDir => Directory(p.join(root.path, 'moving'));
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

  File _topFile(String id) => File(p.join(nodesDir.path, '$id.top'));

  /// From so many letters on a note is packed apart from the screen: a book
  /// of a thousand pages takes seconds.
  static const longNote = 200000;

  /// Letters in [o], counted no further than [longNote].
  static int _letters(Object? o, [int had = 0]) {
    if (o is String) return had + o.length;
    for (final x in switch (o) {
      final Map m => m.values,
      final List l => l,
      _ => const [],
    }) {
      if (had >= longNote) return had;
      had = _letters(x, had);
    }
    return had;
  }

  static bool isLong(Node n) => _letters(n.data) >= longNote;
  static bool hasLongParts(Node n) => _letters(n.data['sections']) >= longNote;

  /// Of the long notes: which writing of the parts lies in the .bin, and
  /// the very list that was written ([Node.sections] sets a new one).
  final _parts = <String, (String, Object?)>{};

  /// [parts]: the list of parts in the live note [n] was copied from. The
  /// same one as last time is not written again: the place in a book, a
  /// star or the trash cost a few lines, not the whole book.
  Future<void> writeNode(Cipher c, Node n, {Object? parts}) async {
    if (!isLong(n)) {
      await writeAtomic(
        _nodeFile(n.id),
        await c.encryptString(jsonEncode(n.toJson())),
      );
      if (_parts.remove(n.id) != null) await _drop(_topFile(n.id));
      return;
    }
    final json = n.toJson();
    if (_parts[n.id] case (final rev, final was)
        when parts != null && identical(was, parts) && hasLongParts(n)) {
      final top = {
        ...json,
        'rev': rev,
        'data': {...n.data}..remove('sections'),
      };
      await writeAtomic(_topFile(n.id), await c.encryptString(jsonEncode(top)));
      return;
    }
    final rev = newId();
    _parts.remove(n.id);
    await _writeApart(await c.key.extractBytes(), _nodeFile(n.id).path, {
      ...json,
      'rev': rev,
    });
    // One left by a crash right here is of another rev: not read.
    await _drop(_topFile(n.id));
    if (parts != null) _parts[n.id] = (rev, parts);
  }

  // Static: what goes to an isolate must not hold the store.
  static Future<void> _writeApart(List<int> key, String path, Object json) =>
      Isolate.run(() async {
        Cipher.alone();
        final c = await Cipher.fromBytes(key);
        await writeAtomic(File(path), await c.encryptString(jsonEncode(json)));
      });

  static Future<void> _drop(File f) async {
    if (await f.exists()) await f.delete();
  }

  Future<void> deleteNode(String id) async {
    _parts.remove(id);
    await _drop(_nodeFile(id));
    await _drop(_topFile(id));
  }

  /// A note as stored, with what its [top] says when that belongs to it.
  static Map<String, dynamic> joinTop(Map<String, dynamic> full, Object? top) {
    if (top is! Map || top['rev'] == null || top['rev'] != full['rev']) {
      return full;
    }
    return {
      ...top.cast<String, dynamic>(),
      'data': {
        ...top['data'] as Map,
        'sections': ?(full['data'] as Map)['sections'],
      },
    };
  }

  static Future<(Node, String?)> _read(Cipher c, String path, bool top) async {
    final full = await c.decrypt(await File(path).readAsBytes());
    Uint8List? part;
    if (top) {
      try {
        final f = File(p.setExtension(path, '.top'));
        part = await c.decrypt(await f.readAsBytes());
      } catch (_) {
        // Spoiled: the note as it was before.
      }
    }
    return _parse(full, part);
  }

  static final _json = utf8.decoder.fuse(json.decoder);

  static (Node, String?) _parse(Uint8List full, Uint8List? top) {
    var j = _json.convert(full) as Map<String, dynamic>;
    if (top != null) {
      try {
        j = joinTop(j, _json.convert(top));
      } catch (_) {
        // Spoiled: the note as it was before.
      }
    }
    return (Node.fromJson(j), j['rev'] as String?);
  }

  // Static: what goes to an isolate must not hold the store.
  static Future<(Node, String?)> _readApart(
    List<int> key,
    String path,
    bool top,
  ) => Isolate.run(() async {
    Cipher.alone();
    return _read(await Cipher.fromBytes(key), path, top);
  });

  /// Files from this size on are opened apart from the screen.
  static const _longFile = 400 << 10;

  /// Asked of the phone in one go.
  static const _batchBytes = 4 << 20;

  /// How long the parts of the last reading took: finding the files, opening
  /// them, making notes of them. The last two go side by side.
  ({Duration list, Duration open, Duration parse})? readTimes;

  /// All at once and beside the screen: asked for one by one, the sizes of a
  /// thousand files took as long as the files themselves.
  static Future<({List<File> files, Map<String, int> sizes, Set<String> tops})>
  _listed(String dir) => Isolate.run(() {
    final files = <File>[];
    final sizes = <String, int>{};
    final tops = <String>{};
    for (final e in Directory(dir).listSync()) {
      if (e is! File) continue;
      if (e.path.endsWith('.bin')) {
        files.add(e);
        try {
          sizes[e.path] = e.lengthSync();
        } on FileSystemException {
          // Will be told of when it is read.
        }
      }
      if (e.path.endsWith('.top')) {
        tops.add(p.basenameWithoutExtension(e.path));
      }
    }
    return (files: files, sizes: sizes, tops: tops);
  });

  static Future<List<(int, (Node, String?)?)>> _parseMany(
    List<(int, Uint8List, Uint8List?)> l,
  ) => Isolate.run(
    () => [
      for (final (i, full, top) in l)
        (
          i,
          () {
            try {
              return _parse(full, top);
            } catch (_) {
              return null;
            }
          }(),
        ),
    ],
  );

  /// Loads every node. Unreadable files are reported, not fatal, so one
  /// damaged note never locks the user out of everything else.
  Future<({List<Node> nodes, List<String> broken})> readAll(Cipher c) async {
    final nodes = <Node>[];
    final broken = <String>[];
    if (!await nodesDir.exists()) return (nodes: nodes, broken: broken);
    final sw = Stopwatch()..start();
    final (:files, :sizes, :tops) = await _listed(nodesDir.path);
    readTimes = (list: sw.elapsed, open: Duration.zero, parse: Duration.zero);
    final key = await c.key.extractBytes();
    void take((Node, String?) r) {
      final (n, rev) = r;
      nodes.add(n);
      if (rev != null) _parts[n.id] = (rev, n.data['sections']);
    }

    // Many at once: one by one, a big vault (a whole universe pack) waited
    // on each file and each decryption in turn, which made opening slow.
    Future<void> one(File e) async {
      try {
        final top = tops.contains(p.basenameWithoutExtension(e.path));
        take(
          await e.length() < _longFile
              ? await _read(c, e.path, top)
              : await _readApart(key, e.path, top),
        );
      } catch (_) {
        broken.add(p.basename(e.path));
      }
    }

    Future<void> each(List<File> l) async {
      for (var i = 0; i < l.length; i += 32) {
        await Future.wait(l.skip(i).take(32).map(one));
      }
    }

    // The phone opens them in its own threads, hundreds in one go: each asked
    // for apart costs more than the opening itself.
    Future<void> batch(List<File> l) async {
      final withTop = [
        for (final f in l)
          if (tops.contains(p.basenameWithoutExtension(f.path))) f,
      ];
      final got = await Cipher.files?.many([
        for (final f in l) f.path,
        for (final f in withTop) p.setExtension(f.path, '.top'),
      ], key);
      if (got == null) return each(l);
      final topOf = {
        for (final (i, f) in withTop.indexed) f.path: got[l.length + i],
      };
      final opened = sw.elapsed;
      final again = <File>[];
      final whole = <(int, Uint8List, Uint8List?)>[];
      for (final (i, f) in l.indexed) {
        final full = got[i];
        full == null ? again.add(f) : whole.add((i, full, topOf[f.path]));
      }
      // Beside the thread that draws: a thousand notes are seconds of work,
      // and the notes made there are handed over, not copied.
      for (final (i, r) in await _parseMany(whole)) {
        r == null ? again.add(l[i]) : take(r);
      }
      readTimes = (
        list: readTimes!.list,
        open: opened - readTimes!.list,
        parse: sw.elapsed - opened,
      );
      if (again.isNotEmpty) await each(again);
    }

    if (Cipher.files == null) {
      await each(files);
    } else {
      final batches = <List<File>>[];
      var size = _batchBytes;
      for (final f in files) {
        final n = sizes[f.path] ?? 0;
        if (size + n > _batchBytes || batches.last.length >= 400) {
          batches.add([]);
          size = 0;
        }
        batches.last.add(f);
        size += n;
      }
      var next = 0;
      Future<void> worker() async {
        while (next < batches.length) {
          await batch(batches[next++]);
        }
      }

      await Future.wait([for (var i = 0; i < 3; i++) worker()]);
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
    _seen.remove(id);
    for (final f in [
      attachmentFile(id),
      stillFile(id),
      shownFile(id),
      smallFile(id),
    ]) {
      if (await f.exists()) await f.delete();
    }
  }

  // ---------------- previews of videos ----------------

  /// Made again when missing, so no backup carries them.
  Directory get stillsDir => Directory(p.join(root.path, 'stills'));
  File stillFile(String id) => File(p.join(stillsDir.path, '$id.bin'));

  /// A picture the phone cannot draw, made into one it can.
  File shownFile(String id) => File(p.join(stillsDir.path, '$id.shown.bin'));

  /// How much all that is made again when missing takes.
  Future<int> stillsSize() => sizeUnder(stillsDir);

  /// A photo as big as lists and grids show it.
  File smallFile(String id) => File(p.join(stillsDir.path, '$id.small.bin'));

  // ---------------- history ----------------

  File historyFile(String id) => _historyFile(id);
  File _historyFile(String id) => File(p.join(historyDir.path, '$id.bin'));

  Future<List<Map<String, dynamic>>> readHistory(Cipher c, String id) async {
    final f = _historyFile(id);
    if (!await f.exists()) return [];
    return await f.length() < _longFile
        ? _versions(c, f)
        : _versionsApart(await c.key.extractBytes(), f.path);
  }

  static Future<List<Map<String, dynamic>>> _versions(Cipher c, File f) async {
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

  static Future<List<Map<String, dynamic>>> _versionsApart(
    List<int> key,
    String path,
  ) => Isolate.run(() async {
    Cipher.alone();
    return _versions(await Cipher.fromBytes(key), File(path));
  });

  /// Versions of a long note are whole books: so many are kept.
  static const longVersions = 3;

  /// Puts version [v] after the others, unless the newest one says the same
  /// or is younger than [minGap]; no more than [keep] stay.
  Future<void> addVersion(
    Cipher c,
    String id,
    Map<String, dynamic> v, {
    required Duration minGap,
    required int keep,
  }) async {
    final f = _historyFile(id);
    final long = _letters(v) >= longNote;
    if (!long && (!await f.exists() || await f.length() < _longFile)) {
      return _addVersion(c, f, v, minGap, keep);
    }
    return _addVersionApart(
      await c.key.extractBytes(),
      f.path,
      v,
      minGap,
      long && keep > longVersions ? longVersions : keep,
    );
  }

  static Future<void> _addVersionApart(
    List<int> key,
    String path,
    Map<String, dynamic> v,
    Duration minGap,
    int keep,
  ) => Isolate.run(() async {
    Cipher.alone();
    await _addVersion(await Cipher.fromBytes(key), File(path), v, minGap, keep);
  });

  static Future<void> _addVersion(
    Cipher c,
    File f,
    Map<String, dynamic> v,
    Duration minGap,
    int keep,
  ) async {
    final list = await f.exists()
        ? await _versions(c, f)
        : <Map<String, dynamic>>[];
    if (list.isNotEmpty) {
      final last = list.last;
      String words(Map m) => jsonEncode([m['title'], m['tags'], m['data']]);
      if (words(last) == words(v)) return;
      if ((v['at'] as int) - ((last['at'] as int?) ?? 0) <
          minGap.inMilliseconds) {
        return;
      }
    }
    list.add(v);
    while (list.length > keep) {
      list.removeAt(0);
    }
    await writeAtomic(f, await c.encryptString(jsonEncode({'versions': list})));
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

  Future<List<dynamic>> readTemplates(Cipher c) async =>
      switch (await _readKept(templatesFile, c)) {
        final List l => l,
        _ => const [],
      };

  /// A big one beside the screen.
  static Future<Object?> _decoded(Uint8List b) async => b.length < 200 << 10
      ? _json.convert(b)
      : Isolate.run(() => _json.convert(b));

  /// Null when there is none. One that cannot be read is copied aside: the
  /// next change writes it anew, and all that was in it would be gone.
  Future<Object?> _readKept(File f, Cipher c) async {
    if (!await f.exists()) return null;
    for (var i = 0; ; i++) {
      try {
        return await _decoded(await c.decrypt(await f.readAsBytes()));
      } catch (_) {
        // The phone may have failed to give it just now.
        if (i == 0) continue;
        try {
          await f.copy('${f.path}.bad');
        } catch (_) {}
        return null;
      }
    }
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

  Future<Map<String, dynamic>> readMedia(Cipher c) async =>
      switch (await _readKept(mediaFile, c)) {
        final Map m => m.cast<String, dynamic>(),
        _ => {},
      };

  Future<void> writeMedia(Cipher c, Map<String, dynamic> m) async =>
      writeAtomic(mediaFile, await c.encryptString(jsonEncode(m)));

  // ---------------- what was done and opened ----------------

  File get logFile => File(p.join(root.path, 'log.bin'));

  Future<Map<String, dynamic>> readLog(Cipher c) async {
    try {
      if (await logFile.exists()) {
        final b = await c.decrypt(await logFile.readAsBytes());
        return (await _decoded(b) as Map?)?.cast<String, dynamic>() ?? {};
      }
    } catch (_) {}
    return {};
  }

  Future<void> writeLog(Cipher c, Map<String, dynamic> m) async =>
      writeAtomic(logFile, await c.encryptString(jsonEncode(m)));

  // ---------------- translations ----------------

  File get translatedFile => File(p.join(root.path, 'translated.bin'));
  File get netFile => File(p.join(root.path, 'net.bin'));

  Future<List<Object?>> readTranslated(Cipher c) =>
      _readList(translatedFile, c);
  Future<void> writeTranslated(Cipher c, List<Object?> l) =>
      _writeList(translatedFile, c, l);
  Future<List<Object?>> readNet(Cipher c) => _readList(netFile, c);
  Future<void> writeNet(Cipher c, List<Object?> l) => _writeList(netFile, c, l);

  Future<List<Object?>> _readList(File f, Cipher c) async {
    try {
      if (await f.exists()) {
        return jsonDecode(await c.decryptString(await f.readAsBytes())) as List;
      }
    } catch (_) {}
    return const [];
  }

  Future<void> _writeList(File f, Cipher c, List<Object?> l) async => l.isEmpty
      ? (await f.exists() ? await f.delete() : null)
      : await writeAtomic(f, await c.encryptString(jsonEncode(l)));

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

  static bool _ours(File f) =>
      f.path.endsWith('.bin') || f.path.endsWith('.top');

  /// In a copy not of everything: what is left out, `{"without": [parts]}`
  /// (in older ones `{"noVideo": true}`: no videos and chapters).
  static const copyInfo = 'copy.json';

  /// How much each attachment takes on the disk, by its id.
  Future<Map<String, int>> fileSizes() async {
    final l = await _apart(_sizesIn, [filesDir.path]);
    _seen.addAll(l.keys);
    return l;
  }

  /// Files that were seen to be there: asking the phone of thousands of them
  /// for every drawing holds the screen up.
  final _seen = <String>{};
  bool hasFile(String id) =>
      _seen.contains(id) || attachmentFile(id).existsSync() && _seen.add(id);

  /// Bytes of each file, 0 for one that is not there: counted aside.
  static Future<List<int>> sizesAt(List<String> paths) =>
      _apart(_lengths, paths);

  /// How much all there is in [dir] and under it takes.
  static Future<int> sizeUnder(Directory dir) => _apart(_sumUnder, dir.path);

  /// How much a copy takes, but for attachments [without].
  Future<int> backupSize({Set<String> without = const {}}) async {
    final l = await _apart(_sizesIn, [
      for (final d in [nodesDir, filesDir, historyDir]) d.path,
    ]);
    return [
      for (final MapEntry(:key, :value) in l.entries)
        if (!without.contains(key)) value,
    ].fold<int>(0, (a, b) => a + b);
  }

  /// Writes the whole (already encrypted) vault into a zip file.
  /// Opening a backup always needs the master password it was made with.
  /// Attachments [without] (their ids) stay out; [skipped] says in the copy
  /// which parts they are.
  Future<File> exportBackup(
    File target, {
    Set<String> without = const {},
    Set<CopyPart> skipped = const {},
  }) async {
    final enc = ZipFileEncoder();
    // Contents are encrypted, compressing them only costs time.
    enc.create(target.path, level: ZipFileEncoder.store);
    // media.bin: albums, favourites, marks, the media trash; log.bin: what
    // was read and for how long, kept searches, names said one way.
    for (final name in [
      'meta.json',
      'settings.json',
      'templates.bin',
      'media.bin',
      'signs.bin',
      'log.bin',
      'translated.bin',
    ]) {
      final f = File(p.join(root.path, name));
      if (await f.exists()) await enc.addFile(f, name);
    }
    if (skipped.isNotEmpty) {
      enc.addArchiveFile(
        ArchiveFile.string(
          copyInfo,
          jsonEncode({'without': copyPartsJson(skipped)}),
        ),
      );
    }
    for (final dir in [nodesDir, filesDir, historyDir]) {
      if (!await dir.exists()) continue;
      await for (final e in dir.list()) {
        if (e is File && _ours(e)) {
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

  Directory get _aside =>
      Directory(p.join(root.parent.path, '${p.basename(root.path)}_old'));

  /// Files of the notebook set aside that the new one still needs.
  static const _carryList = 'carry';

  /// The app may be closed while a copy takes the place of the notebook:
  /// then the start ends that. Called before anything is read.
  Future<void> recover() async {
    final old = _aside;
    if (!await File(p.join(old.path, 'meta.json')).exists()) return;
    if (!await exists()) {
      // Between the two: back to how it was.
      if (await root.exists()) {
        if (await nodesDir.exists()) return;
        await root.delete(recursive: true);
      }
      await old.rename(root.path);
      await _drop(File(p.join(root.path, _carryList)));
      return;
    }
    await _carry(old);
    await old.delete(recursive: true);
  }

  Future<void> _carry(Directory old) async {
    final list = File(p.join(old.path, _carryList));
    if (!await list.exists()) return;
    final before = VaultStore(old);
    for (final id in await list.readAsLines()) {
      if (id.isEmpty) continue;
      final f = before.attachmentFile(id);
      if (!await f.exists() || await attachmentFile(id).exists()) continue;
      await filesDir.create(recursive: true);
      await f.rename(attachmentFile(id).path);
    }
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
      // Copies made before these went along: what is here stays.
      for (final f in [if (same) logFile, if (same) translatedFile]) {
        final to = File(p.join(staging.path, p.basename(f.path)));
        if (await f.exists() && !await to.exists()) await f.copy(to.path);
      }
      final info = File(p.join(staging.path, copyInfo));
      if (await info.exists()) await info.delete();
      final old = _aside;
      if (await old.exists()) await old.delete(recursive: true);
      if (await root.exists()) {
        await File(p.join(root.path, _carryList))
            .writeAsString(wanted.keys.join('\n'), flush: true);
        await root.rename(old.path);
      }
      try {
        await staging.rename(root.path);
      } catch (_) {
        if (!await root.exists() && await old.exists()) {
          await old.rename(root.path);
        }
        rethrow;
      }
      await _carry(old);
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

/// Off the thread that draws: of ten thousand files one by one it takes
/// seconds there.
Future<R> _apart<A, R>(R Function(A) work, A a) =>
    Platform.isAndroid ? Isolate.run(() => work(a)) : Future(() => work(a));

List<int> _lengths(List<String> paths) => [
  for (final p in paths)
    switch (FileStat.statSync(p)) {
      final s when s.type == FileSystemEntityType.file => s.size,
      _ => 0,
    },
];

int _sumUnder(String dir) {
  final d = Directory(dir);
  if (!d.existsSync()) return 0;
  var sum = 0;
  for (final e in d.listSync(recursive: true, followLinks: false)) {
    try {
      if (e is File) sum += e.lengthSync();
    } on FileSystemException {
      // Gone meanwhile.
    }
  }
  return sum;
}

/// How big each file in [dirs] is, by its name without the ending.
Map<String, int> _sizesIn(List<String> dirs) {
  final out = <String, int>{};
  for (final d in dirs) {
    final dir = Directory(d);
    if (!dir.existsSync()) continue;
    for (final e in dir.listSync()) {
      if (e is! File || !VaultStore._ours(e)) continue;
      try {
        final k = p.basenameWithoutExtension(e.path);
        out[k] = (out[k] ?? 0) + e.lengthSync();
      } on FileSystemException {
        // Deleted meanwhile.
      }
    }
  }
  return out;
}
