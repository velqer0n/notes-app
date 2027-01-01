/// Files between the phone and a computer over the home Wi-Fi: the phone
/// serves a page, any browser on the same network opens it.
///
/// It runs only while asked to, and asks for the code shown on the phone.
/// A file goes up in pieces, each appended where the last one ended, so a
/// lost connection goes on from the same byte.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'net_gate.dart';
import '../data/page_zip.dart' show ByteSource;
import '../data/vault.dart';
import 'background_work.dart';
import 'pc_page.dart';
import 'platform_services.dart';

/// A file sent from the computer, whole or on its way.
class Incoming {
  final Directory dir;
  final String name;
  final int size;
  int have;
  final DateTime at;

  /// The folder of the computer it lay in, from the one sent; '' if alone.
  final String folder;
  Incoming(
    this.dir,
    this.name,
    this.size,
    this.have,
    this.at, [
    this.folder = '',
  ]);
  String get path => folder.isEmpty ? name : '$folder/$name';

  String get key => p.basename(dir.path);
  bool get whole => have == size;

  /// Under its own name: what takes it in reads the kind from the ending.
  File get file => File(p.join(dir.path, name));
  Future<void> delete() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

/// A file offered to the computer.
class Outgoing {
  final String name;
  final int size;
  final ByteSource source;
  final int id = ++_last;
  static int _last = 0;
  Outgoing(this.name, this.size, this.source);
}

class _Upload {
  int turn = 0;
  Future<void> write = Future.value();
}

class PcLink extends ChangeNotifier {
  PcLink._();
  static final instance = PcLink._();
  void _gate() {
    if (NetGate.instance.closed) unawaited(stop());
  }

  /// Files not taken anywhere are deleted after this.
  static const keep = Duration(days: 14);

  /// Nothing sent for so long: it closes by itself.
  static const idleLimit = Duration(minutes: 20);

  HttpServer? _server;
  WorkTask? _task;
  Vault? _vault;
  PlatformServices? _services;
  Timer? _idle;
  String _token = '';
  String code = '';
  String? address;
  int _wrong = 0, _wrongAll = 0;

  /// Whether a computer has given the right code.
  bool joined = false;
  bool get on => _server != null;
  List<Incoming> incoming = [];
  final outgoing = <Outgoing>[];
  final _uploads = <String, _Upload>{};
  Directory? _dir;

  /// Bytes a second of the file on its way (for «осталось 5 мин»).
  double speed = 0;
  DateTime _mark = DateTime(0);
  int _markBytes = 0;

  /// The phone's own address in the home network.
  @visibleForTesting
  static Future<String?> Function() findAddress = _findAddress;

  static Future<String?> _findAddress() async {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    int rank(NetworkInterface i) {
      final n = i.name.toLowerCase();
      if (n.startsWith('wlan')) return 0;
      // The phone gives out the Wi-Fi itself, or a cable is the network.
      if (RegExp('^(ap|swlan|softap)').hasMatch(n)) return 1;
      if (RegExp('^(eth|en|rndis|usb)').hasMatch(n)) return 2;
      return 9; // mobile internet, VPN
    }

    final ok = all.where((i) => rank(i) < 9).toList()
      ..sort((a, b) => rank(a).compareTo(rank(b)));
    return ok.firstOrNull?.addresses.firstOrNull?.address;
  }

  static String _digits() => '${100000 + Random.secure().nextInt(900000)}';

  /// Null when it runs, else why not.
  Future<String?> start(PlatformServices services, Vault vault) async {
    if (on) return null;
    if (NetGate.instance.closed) {
      return 'Включено «Без интернета»: связь с компьютером тоже закрыта';
    }
    final ip = await findAddress();
    if (ip == null) {
      return 'Телефон не в сети Wi-Fi. Подключите его к тому же Wi-Fi, '
          'что и компьютер, или включите на телефоне точку доступа и '
          'подключите к ней компьютер';
    }
    // All that waits comes first: nothing can close it half-open.
    await look(services);
    HttpServer? s;
    for (final port in [8080, 8081, 8090, 0]) {
      try {
        s = await HttpServer.bind(ip, port);
        break;
      } on SocketException {
        continue;
      }
    }
    if (s == null) return 'Не удалось открыть связь';
    _server = s;
    NetGate.instance.addListener(_gate);
    s.idleTimeout = const Duration(seconds: 30);
    address = '${s.address.address}:${s.port}';
    code = _digits();
    final r = Random.secure();
    _token = [for (var i = 0; i < 24; i++) r.nextInt(256).toRadixString(16)]
        .join('-');
    _wrong = _wrongAll = 0;
    joined = false;
    _services = services;
    _vault = vault;
    vault.beforeClose.add(stop);
    _task = BackgroundWork.instance.start(
      services,
      'Связь с компьютером',
      onStop: stop,
    );
    _say();
    _alive();
    s.listen((q) => unawaited(_serve(q)), onError: (_) {});
    notifyListeners();
    return null;
  }

  Future<void> stop([String? why]) async {
    final s = _server;
    if (s == null) return;
    _server = null;
    NetGate.instance.removeListener(_gate);
    _idle?.cancel();
    address = null;
    joined = false;
    speed = 0;
    outgoing.clear();
    _uploads.clear();
    _vault?.beforeClose.remove(stop);
    _vault = null;
    await s.close(force: true);
    final t = _task;
    _task = null;
    if (t != null) {
      BackgroundWork.instance.finish(t, result: why ?? 'Связь закрыта');
    }
    notifyListeners();
  }

  void _alive() {
    _idle?.cancel();
    _idle = Timer(
      idleLimit,
      () => unawaited(stop('Связь закрыта: ничего не передавалось')),
    );
  }

  void _say() {
    final t = _task;
    if (t == null) return;
    final now = incoming.where((f) => !f.whole).toList()
      ..sort((a, b) => b.have.compareTo(a.have));
    final f = speed > 0 ? now.firstOrNull : null;
    BackgroundWork.instance.update(
      t,
      line: f == null
          ? (joined ? 'Компьютер подключён' : 'Жду компьютер')
          : f.name,
      progress: f == null || f.size == 0 ? null : f.have / f.size,
    );
  }

  /// What has come and was not taken yet; old ones go.
  Future<void> look(PlatformServices services) async {
    // A file on its way is counted by its own entry.
    if (_uploads.isNotEmpty) return;
    final dir = _dir = Directory(
      p.join((await services.appDir()).path, 'from_computer'),
    );
    final out = <Incoming>[];
    if (await dir.exists()) {
      for (final d in await dir.list().toList()) {
        if (d is! Directory) continue;
        try {
          final m = jsonDecode(
            await File(p.join(d.path, 'about.json')).readAsString(),
          ) as Map;
          final f = File(p.join(d.path, '${m['name']}'));
          final there = await f.exists();
          final at = await (there ? f : File(p.join(d.path, 'about.json')))
              .lastModified();
          if (DateTime.now().difference(at) > keep) {
            await d.delete(recursive: true);
            continue;
          }
          out.add(
            Incoming(
              d,
              '${m['name']}',
              (m['size'] as num).toInt(),
              there ? await f.length() : 0,
              at,
              '${m['folder'] ?? ''}',
            ),
          );
        } catch (_) {
          await d.delete(recursive: true);
        }
      }
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    incoming = out;
    notifyListeners();
  }

  /// The folder inside of which files of sites lie.
  static const sites = 'С сайтов';
  Iterable<Incoming> get ofSites =>
      incoming.where((f) => f.whole && f.folder.startsWith('$sites/'));
  String get placeName =>
      ofSites.isEmpty ? 'С компьютера' : 'С компьютера и сайтов';

  /// [f], taken from a site, waits here like what comes from a computer: it
  /// is moved and not copied.
  Future<Incoming> adopt(
    PlatformServices services,
    File f,
    String name,
    String folder,
    String from,
  ) async {
    if (_dir == null) await look(services);
    final size = await f.length();
    final hash = await const DartSha256().hash(
      utf8.encode('$from|$folder|$name|$size'),
    );
    final key = [
      for (final b in hash.bytes.take(12)) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    incoming.removeWhere((x) => x.key == key);
    final dir = Directory(p.join(_dir!.path, key));
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    await File(
      p.join(dir.path, 'about.json'),
    ).writeAsString(jsonEncode({'name': name, 'size': size, 'folder': folder}));
    final i = Incoming(dir, name, size, size, DateTime.now(), folder);
    await f.rename(i.file.path);
    // Its days begin now and not when the site made it.
    await i.file.setLastModified(DateTime.now());
    incoming.insert(0, i);
    notifyListeners();
    return i;
  }

  Future<void> remove(Incoming f) async {
    _uploads[f.key]?.turn++;
    await _uploads[f.key]?.write.catchError((_) {});
    incoming.remove(f);
    await f.delete();
    notifyListeners();
  }

  void offer(Iterable<Outgoing> files) {
    outgoing.addAll(files);
    _alive();
    notifyListeners();
  }

  void withdraw(Outgoing f) {
    outgoing.remove(f);
    notifyListeners();
  }

  // ------------------------------------------------------------ the server

  Future<void> _serve(HttpRequest q) async {
    final a = q.response;
    a.headers
      ..set('Cache-Control', 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer');
    try {
      final path = q.uri.path;
      if (q.method == 'GET' && path == '/') {
        a.headers
          ..contentType = ContentType.html
          ..set('X-Frame-Options', 'DENY');
        a.write(pcPage);
      } else if (q.method == 'POST' && path == '/enter') {
        await _enter(q);
      } else if (!q.cookies.any((c) => c.name == 'notty' && _same(c.value))) {
        a.statusCode = HttpStatus.unauthorized;
      } else if (q.method == 'GET' && path == '/list') {
        _json(a, {
          'files': [
            for (final f in outgoing)
              {'id': f.id, 'name': f.name, 'size': f.size},
          ],
        });
      } else if (q.method == 'POST' && path == '/have') {
        await _have(q);
      } else if (q.method == 'PUT' && path.startsWith('/put/')) {
        await _put(q, path.substring(5));
      } else if (q.method == 'GET' && path.startsWith('/get/')) {
        await _get(q, path.substring(5));
      } else {
        a.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      // Headers may be sent already.
      try {
        a.statusCode = HttpStatus.internalServerError;
      } catch (_) {}
    }
    try {
      await a.close();
    } catch (_) {}
  }

  bool _same(String token) {
    if (token.length != _token.length) return false;
    var d = 0;
    for (var i = 0; i < token.length; i++) {
      d |= token.codeUnitAt(i) ^ _token.codeUnitAt(i);
    }
    return d == 0;
  }

  void _json(HttpResponse a, Object o) {
    a.headers.contentType = ContentType.json;
    a.write(jsonEncode(o));
  }

  /// A short body only: nobody fills the memory with a long one.
  Future<String> _body(HttpRequest q) async {
    final out = BytesBuilder();
    await for (final c in q.timeout(const Duration(seconds: 20))) {
      out.add(c);
      if (out.length > 8192) throw const FormatException('long');
    }
    return utf8.decode(out.takeBytes());
  }

  Future<void> _enter(HttpRequest q) async {
    final given = (await _body(q)).replaceAll(RegExp(r'\D'), '');
    if (given == code) {
      _wrong = 0;
      joined = true;
      q.response.headers.add(
        'Set-Cookie',
        'notty=$_token; Path=/; HttpOnly; SameSite=Strict',
      );
      _alive();
      _say();
      notifyListeners();
      return;
    }
    q.response.statusCode = HttpStatus.forbidden;
    _wrongAll++;
    if (++_wrong >= 5) {
      // Somebody guesses: the code is another one now.
      _wrong = 0;
      code = _digits();
      notifyListeners();
    }
    if (_wrongAll >= 30) unawaited(stop('Закрыто: код вводили неверно'));
  }

  static String _clean(String name) {
    var s = name
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(RegExp(r'[\x00-\x1f:*?"<>|]'), '_')
        .trim();
    if (s.isEmpty || s == '.' || s == '..' || s == 'about.json') s = 'файл';
    // The disk takes 255 bytes, two for a Russian letter.
    final ext = p.extension(s);
    if (s.length > 100) {
      s = ext.length < 12 && ext.length < s.length
          ? '${s.substring(0, 100 - ext.length)}$ext'
          : s.substring(0, 100);
    }
    return s;
  }

  /// The computer names a file; the answer says how much of it is here.
  Future<void> _have(HttpRequest q) async {
    final m = jsonDecode(await _body(q)) as Map;
    final name = _clean('${m['name']}');
    // «Манга/Том 1»: each step cleaned like a name.
    final folder = '${m['folder'] ?? ''}'
        .split(RegExp(r'[/\\]'))
        .where((s) => s.trim().isNotEmpty)
        .take(12)
        .map(_clean)
        .join('/');
    final size = (m['size'] as num).toInt();
    if (size < 0) throw const FormatException('size');
    final hash = await const DartSha256().hash(
      utf8.encode(
        '$name|$size|${m['time']}${folder.isEmpty ? '' : '|$folder'}',
      ),
    );
    final key = [
      for (final b in hash.bytes.take(12)) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    var f = incoming.where((f) => f.key == key).firstOrNull;
    final free = await _services!.freeSpace();
    if (free != null && free < size - (f?.have ?? 0) + (200 << 20)) {
      q.response.statusCode = HttpStatus.insufficientStorage;
      return;
    }
    if (f == null) {
      final dir = Directory(p.join(_dir!.path, key));
      await dir.create(recursive: true);
      await File(p.join(dir.path, 'about.json')).writeAsString(
        jsonEncode({
          'name': name,
          'size': size,
          if (folder.isNotEmpty) 'folder': folder,
        }),
      );
      f = Incoming(dir, name, size, 0, DateTime.now(), folder);
      if (size == 0) await f.file.create();
      // Asked twice at once: one entry.
      if (!incoming.any((x) => x.key == key)) incoming.insert(0, f);
      notifyListeners();
    }
    _alive();
    _json(q.response, {'id': key, 'have': f.have});
  }

  Future<void> _put(HttpRequest q, String key) async {
    final f = incoming.where((f) => f.key == key).firstOrNull;
    if (f == null) {
      q.response.statusCode = HttpStatus.notFound;
      return;
    }
    // A newer request takes over from one whose connection hangs.
    final u = _uploads.putIfAbsent(key, _Upload.new);
    final mine = ++u.turn;
    await u.write.catchError((_) {});
    final from = int.tryParse(q.uri.queryParameters['from'] ?? '') ?? -1;
    if (from != f.have || mine != u.turn) {
      q.response.statusCode = HttpStatus.conflict;
      _json(q.response, {'have': f.have});
      return;
    }
    final raf = await f.file.open(mode: FileMode.append);
    try {
      await for (final c in q.timeout(const Duration(seconds: 30))) {
        if (mine != u.turn) break;
        if (f.have + c.length > f.size) {
          throw const FormatException('longer than said');
        }
        final w = u.write = raf.writeFrom(c).then((_) {});
        await w;
        f.have += c.length;
        _count(c.length);
      }
    } finally {
      await raf.close();
      // A write that failed half-way: the disk knows best.
      if (mine == u.turn && await f.file.exists()) {
        f.have = await f.file.length();
      }
    }
    if (f.whole) {
      speed = 0;
      _uploads.remove(key);
    }
    _alive();
    _say();
    notifyListeners();
    _json(q.response, {'have': f.have});
  }

  void _count(int n) {
    final now = DateTime.now();
    final gap = now.difference(_mark).inMilliseconds;
    if (gap > 5000) {
      _mark = now;
      _markBytes = 0;
      speed = 0;
      return;
    }
    _markBytes += n;
    if (gap < 1000) return;
    final v = _markBytes * 1000 / gap;
    speed = speed == 0 ? v : speed * .7 + v * .3;
    _mark = now;
    _markBytes = 0;
    _alive();
    _say();
    notifyListeners();
  }

  Future<void> _get(HttpRequest q, String id) async {
    final a = q.response;
    final f = outgoing.where((f) => '${f.id}' == id).firstOrNull;
    if (f == null) {
      a.statusCode = HttpStatus.notFound;
      return;
    }
    var from = 0, to = f.size;
    final tag = '"${_token.hashCode}-$id-${f.size}"';
    final range = RegExp(r'^bytes=(\d+)-(\d*)$')
        .firstMatch(q.headers.value('range') ?? '');
    final asked = q.headers.value('if-range');
    if (range != null && (asked == null || asked == tag)) {
      from = int.parse(range[1]!);
      if (range[2]!.isNotEmpty) to = min(to, int.parse(range[2]!) + 1);
      if (from >= to) {
        a.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        a.headers.set('Content-Range', 'bytes */${f.size}');
        return;
      }
      a.statusCode = HttpStatus.partialContent;
      a.headers.set('Content-Range', 'bytes $from-${to - 1}/${f.size}');
    }
    a.headers
      ..contentType = ContentType.binary
      ..set('Accept-Ranges', 'bytes')
      ..set('ETag', tag)
      ..set(
        'Content-Disposition',
        "attachment; filename*=UTF-8''${Uri.encodeComponent(f.name)}",
      );
    a.contentLength = to - from;
    a.bufferOutput = false;
    Stream<List<int>> pieces() async* {
      for (var at = from; at < to;) {
        final piece = await f.source.read(at, min(1 << 18, to - at));
        if (piece.isEmpty) throw const FileSystemException('short');
        at += piece.length;
        _alive();
        yield piece;
      }
    }

    await a.addStream(pieces());
  }
}
