/// A big file made into several smaller ones and put together again.
///
/// What is a zip inside (a pack of Notty, an archive, a comic) is dealt out
/// by what lies in it: every part is a zip of its own. Any file at all can
/// be cut into pieces («film.mkv.001»…) that open only once joined, here
/// or by the usual tools of a computer. Nothing is packed anew: bytes are
/// copied, and compared after that.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../core/crypto.dart' show CorruptDataException;
import 'models.dart' show AttachmentKind, newId;
import 'page_zip.dart';

/// More of them would not find room in what each says of the others.
const mostParts = 500;

/// What messengers take: 2000 and 4000 MiB for Telegram, with some room.
const twoGb = 1950 << 20, fourGb = 3900 << 20;

/// Smaller parts make no sense, and there would be thousands of them.
const leastPart = 1 << 20;

enum PartKind {
  notes('Записи'),
  photos('Фото'),
  videos('Видео'),
  sounds('Звук'),
  files('Остальное');

  const PartKind(this.label);
  final String label;

  static PartKind of(AttachmentKind k) => switch (k) {
    AttachmentKind.image => photos,
    AttachmentKind.video => videos,
    AttachmentKind.audio => sounds,
    _ => files,
  };
}

/// A file inside the big one; [at] = its number there.
class PartItem {
  final int at;
  final String name;
  final PartKind kind;
  final int size;

  /// Where it belongs: the note, or the folder of the archive.
  final String group;
  const PartItem(this.at, this.name, this.kind, this.size, {this.group = ''});
}

/// [item] whole, or its bytes [from]..[to] as piece [no] of [of].
class PartSlice {
  final PartItem item;
  final int from, to, no, of;
  const PartSlice(this.item, this.from, this.to, {this.no = 1, this.of = 1});
  PartSlice.whole(this.item) : from = 0, to = item.size, no = 1, of = 1;
  bool get cut => of > 1;
  int get size => to - from;
}

class PartPlan {
  final String label;
  final List<PartSlice> slices;

  /// With what every part carries.
  final int bytes;
  const PartPlan(this.label, this.slices, this.bytes);

  /// «120 фото, 14 видео».
  Map<PartKind, int> get counts {
    final m = <PartKind, int>{};
    for (final s in slices) {
      m[s.item.kind] = (m[s.item.kind] ?? 0) + 1;
    }
    return m;
  }
}

class PartsException implements Exception {
  final String message;
  const PartsException(this.message);
  @override
  String toString() => message;
}

class PartsStopped implements Exception {
  const PartsStopped();
}

/// What an entry takes in the zip beside its bytes.
int _around(PartItem i) => 200 + utf8.encode(i.name).length * 2;

/// Deals [groups] out into parts no bigger than [limit]; each group begins
/// a part of its own. [head] = what every part carries. A file is cut only
/// when it fits into no part whole. [inOrder]: pages stay in a row, though
/// the parts come out less full.
List<PartPlan> dealOut(
  List<(String label, List<PartItem> items)> groups, {
  required int limit,
  int head = 0,
  bool inOrder = false,
}) {
  // What each part says of all the others stands at its end.
  final all = groups.expand((g) => g.$2).fold(0, (a, i) => a + i.size);
  final room =
      limit - head - 4096 - 80 * (groups.length * 2 + all * 2 ~/ limit);
  if (limit < leastPart || room < leastPart ~/ 2) {
    throw const PartsException('Слишком маленький размер части');
  }
  final out = <PartPlan>[];
  for (final (label, items) in groups) {
    final bins = <List<PartSlice>>[[]];
    final used = <int>[0];
    void open() {
      bins.add([]);
      used.add(0);
    }

    for (final i in items) {
      final around = _around(i);
      final need = i.size + around;
      if (need > room) {
        // Bigger than any part: goes on from one to the next.
        if (bins.last.isNotEmpty && room - used.last < room ~/ 10) open();
        final cuts = <(int, int, int)>[];
        for (var at = 0; at < i.size;) {
          final free = room - used.last - around;
          if (free < 1024) {
            open();
            continue;
          }
          final to = at + free < i.size ? at + free : i.size;
          cuts.add((bins.length - 1, at, to));
          used.last += to - at + around;
          at = to;
        }
        for (final (k, (bin, from, to)) in cuts.indexed) {
          bins[bin].add(PartSlice(i, from, to, no: k + 1, of: cuts.length));
        }
        continue;
      }
      var bin = -1;
      for (var b = inOrder ? bins.length - 1 : 0; b < bins.length; b++) {
        if (used[b] + need <= room) {
          bin = b;
          break;
        }
      }
      if (bin < 0) {
        open();
        bin = bins.length - 1;
      }
      bins[bin].add(PartSlice.whole(i));
      used[bin] += need;
    }
    // «Записи» alone stay: a part of the notes only.
    if (items.isEmpty && head == 0) continue;
    for (final (k, b) in bins.indexed) {
      out.add(
        PartPlan(
          bins.length == 1 || label.isEmpty ? label : '$label ${k + 1}',
          b,
          used[k] + head,
        ),
      );
    }
  }
  if (out.length > mostParts) {
    throw const PartsException('Частей слишком много: возьмите размер больше');
  }
  return out;
}

/// Said at the end of each part: what it is a part of.
class PartMark {
  final String set;
  final int no, of;

  /// 'pack' or 'box'.
  final String kind;

  /// The name of the big file.
  final String name;
  final List<String> labels;
  final List<int> counts, sizes;

  /// Files cut between parts: name → pieces, bytes, sum.
  final Map<String, (int, int, int)> cuts;
  const PartMark({
    required this.set,
    required this.no,
    required this.of,
    required this.kind,
    required this.name,
    this.labels = const [],
    this.counts = const [],
    this.sizes = const [],
    this.cuts = const {},
  });

  String get label => labelOf(no);
  String labelOf(int no) => labels.length >= no ? labels[no - 1] : '';

  String write() => jsonEncode({
    'notty': 1,
    'set': set,
    'no': no,
    'of': of,
    'kind': kind,
    'name': name,
    'labels': labels,
    'counts': counts,
    'sizes': sizes,
    'cuts': {
      for (final MapEntry(:key, value: (n, size, crc)) in cuts.entries)
        key: [n, size, crc],
    },
  });

  static PartMark? read(String comment) {
    if (!comment.startsWith('{"notty":1,')) return null;
    try {
      final j = jsonDecode(comment) as Map;
      return PartMark(
        set: j['set'] as String,
        no: j['no'] as int,
        of: j['of'] as int,
        kind: j['kind'] as String,
        name: j['name'] as String,
        labels: [for (final x in j['labels'] as List) '$x'],
        counts: [for (final x in j['counts'] as List) x as int],
        sizes: [for (final x in j['sizes'] as List) x as int],
        cuts: {
          for (final MapEntry(:key, :value) in (j['cuts'] as Map).entries)
            '$key': (value[0] as int, value[1] as int, value[2] as int),
        },
      );
    } catch (_) {
      return null;
    }
  }

  static Future<PartMark?> ofFile(File f) async {
    try {
      return read((await PageZip.open(FileSource(f))).comment);
    } catch (_) {
      return null;
    }
  }
}

/// The marks of all [plan]; the same plan of the same file gives the same
/// ones, so parts made one by one still belong together. [crcs] by item.
List<PartMark> marksFor(
  List<PartPlan> plan, {
  required String kind,
  required String name,
  required int seed,
  required int Function(PartItem) crcOf,
  String Function(PartItem)? nameOf,
}) {
  final what = utf8.encode(
    jsonEncode([
      name,
      seed,
      for (final p in plan)
        [
          for (final s in p.slices) [s.item.at, s.from, s.to],
        ],
    ]),
  );
  final set =
      '${crc32(what).toRadixString(16)}-'
      '${crc32(what.reversed.toList()).toRadixString(16)}';
  final cuts = {
    for (final p in plan)
      for (final s in p.slices)
        if (s.cut)
          nameOf?.call(s.item) ?? s.item.name: (
            s.of,
            s.item.size,
            crcOf(s.item),
          ),
  };
  return [
    for (var i = 0; i < plan.length; i++)
      PartMark(
        set: set,
        no: i + 1,
        of: plan.length,
        kind: kind,
        name: name,
        labels: [for (final p in plan) p.label],
        counts: [for (final p in plan) p.slices.length],
        sizes: [for (final p in plan) p.bytes],
        cuts: cuts,
      ),
  ];
}

/// «Блич - 2 из 3 - Видео.notty»: sorts well, and any system takes it.
String partFileName(PartMark m, String ending) {
  final all = '${m.of}'.length;
  final label = m.label.isEmpty ? '' : ' - ${m.label}';
  return safeName(
    '${p.basenameWithoutExtension(m.name)} - '
    '${'${m.no}'.padLeft(all, '0')} из ${m.of}$label$ending',
  );
}

String safeName(String s) {
  final t = s
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return t.isEmpty ? 'файл' : t;
}

String cutName(String name, int no) => '$name.${'$no'.padLeft(3, '0')}';

// ------------------------------------------------------------ the writing

/// Where bytes come from: a file, or an entry of a zip lying at [path].
class PutFrom {
  final String path;
  final ZipEntry? entry;
  final int from;
  final int? to;

  /// Unpacked on the way (a piece of a packed file).
  final bool unpack;
  const PutFrom(
    this.path, {
    this.entry,
    this.from = 0,
    this.to,
    this.unpack = false,
  });
}

/// One file of the new zip.
class ZipPut {
  final ZipEntry about;
  final List<PutFrom> from;
  const ZipPut(this.about, this.from);

  /// Goes over as it is.
  ZipPut.same(String path, ZipEntry e)
    : about = e,
      from = [PutFrom(path, entry: e)];
}

ZipEntry entryLike(ZipEntry e, String name, int size, {int crc = 0}) =>
    ZipEntry(
      name,
      0,
      size,
      size,
      0,
      false,
      crc: crc,
      stamp: e.stamp,
      attrs: e.attrs,
    );

/// Runs [work] aside, so that the screen does not stand still. [onBytes]
/// hears how much was read and written so far; [stopped] is asked then.
/// [work] must hold nothing but plain data.
Future<T> apart<T>(
  Future<T> Function(void Function(int bytes) done) work, {
  void Function(int bytes)? onBytes,
  bool Function()? stopped,
}) async {
  final port = ReceivePort();
  final end = Completer<T>();
  final iso = await Isolate.spawn(_aside<T>, (
    port.sendPort,
    work,
  ), onExit: port.sendPort);
  final watch = Timer.periodic(const Duration(milliseconds: 200), (_) {
    if (!(stopped?.call() ?? false) || end.isCompleted) return;
    end.completeError(const PartsStopped());
    iso.kill(priority: Isolate.immediate);
  });
  final sub = port.listen((m) {
    if (end.isCompleted) return;
    switch (m) {
      case int n:
        onBytes?.call(n);
      case (true, final Object? r):
        end.complete(r as T);
      case (false, final Object e):
        end.completeError(e);
      default:
        end.completeError(const PartsException('Прервалось'));
    }
  });
  try {
    return await end.future;
  } finally {
    watch.cancel();
    await sub.cancel();
    port.close();
  }
}

Future<void> _aside<T>(
  (SendPort, Future<T> Function(void Function(int))) job,
) async {
  final (port, work) = job;
  var all = 0, told = 0;
  try {
    final r = await work((n) {
      all += n;
      if (all - told < 4 << 20) return;
      told = all;
      port.send(all);
    });
    port.send((true, r as Object?));
  } on PartsException catch (e) {
    port.send((false, e));
  } on CorruptDataException catch (e) {
    port.send((false, PartsException('$e')));
  } on FileSystemException catch (e) {
    final full = e.osError?.errorCode == 28;
    port.send((
      false,
      PartsException(
        full ? 'Не хватает места на телефоне' : 'Файл: ${e.message}',
      ),
    ));
  } catch (e) {
    port.send((false, PartsException('$e')));
  }
}

Stream<List<int>> _bytes(PutFrom f, Map<String, PageZip> open) async* {
  final e = f.entry;
  if (e == null) {
    final s = File(f.path);
    yield* FileSource(s).pieces(f.from, f.to ?? await s.length());
    return;
  }
  final z = open[f.path] ??= await PageZip.open(FileSource(File(f.path)));
  if (!f.unpack) {
    yield* z.raw(e, from: f.from, to: f.to);
    return;
  }
  var at = 0;
  final to = f.to ?? e.size;
  await for (final b in z.plain(e)) {
    final a = (f.from - at).clamp(0, b.length);
    final c = (to - at).clamp(0, b.length);
    at += b.length;
    if (c > a) yield a == 0 && c == b.length ? b : b.sublist(a, c);
    if (at >= to) break;
  }
}

Future<int> _write(
  String out,
  List<ZipPut> puts,
  String comment,
  void Function(int) done,
) async {
  final half = File('$out.half');
  final open = <String, PageZip>{};
  try {
    final z = await ZipOut.create(half);
    var whole = false;
    final sums = <int>[];
    try {
      for (final t in puts) {
        final e = t.about;
        // A packed file goes over as it is, but is looked into first.
        if (t.from case [PutFrom(entry: final x?, unpack: false, :final path)]
            when x.method == 8 && !x.locked) {
          final from = open[path] ??= await PageZip.open(
            FileSource(File(path)),
          );
          var sum = 0;
          await for (final b in from.plain(x)) {
            sum = crc32(b, sum);
          }
          if (sum != x.crc) {
            throw PartsException('«${x.name}» внутри файла повреждён');
          }
        }
        sums.add(
          await z.addStream(e, () async* {
            for (final f in t.from) {
              await for (final b in _bytes(f, open)) {
                done(b.length);
                yield b;
              }
            }
          }()),
        );
      }
      whole = true;
    } finally {
      await z.close(whole: whole, comment: comment);
    }
    // Read back: what is said to be written is there.
    final back = await PageZip.open(FileSource(half));
    if (back.entries.length != puts.length) {
      throw const PartsException('Файл записался не целиком');
    }
    for (final (i, e) in back.entries.indexed) {
      var sum = 0;
      await for (final b in back.raw(e)) {
        sum = crc32(b, sum);
        done(b.length);
      }
      if (sum != sums[i]) {
        throw const PartsException('Файл записался с ошибкой');
      }
    }
    await half.rename(out);
    return await File(out).length();
  } catch (_) {
    if (await half.exists()) await half.delete();
    rethrow;
  }
}

/// Makes the zip [out] of [puts] and compares it with where they came from.
/// [onBytes] goes up to twice the bytes of all.
Future<File> writeZip(
  File out,
  List<ZipPut> puts, {
  String comment = '',
  void Function(int bytes)? onBytes,
  bool Function()? stopped,
}) async {
  try {
    await apart(
      _writeJob(out.path, puts, comment),
      onBytes: onBytes,
      stopped: stopped,
    );
  } on PartsStopped {
    final half = File('${out.path}.half');
    if (await half.exists()) await half.delete();
    rethrow;
  }
  return out;
}

Future<int> Function(void Function(int)) _writeJob(
  String out,
  List<ZipPut> puts,
  String comment,
) =>
    (done) => _write(out, puts, comment, done);

// ---------------------------------------------------- parts of an archive

/// What goes into a part of the zip at [path], whose [entries] it is made
/// of; [nameOf] = the name of an item inside.
List<ZipPut> putsOf(PartPlan plan, String path, List<ZipEntry> entries) => [
  for (final s in plan.slices)
    if (s.cut && s.item.size != entries[s.item.at].size)
      throw const PartsException('Не получилось разделить')
    else if (entries[s.item.at] case final e)
      if (!s.cut)
        ZipPut.same(path, e)
      else
        ZipPut(entryLike(e, cutName(e.name, s.no), s.size), [
          PutFrom(
            path,
            entry: e,
            from: s.from,
            to: s.to,
            unpack: e.method != 0,
          ),
        ]),
];

/// The size of [e] when dealt out: packed as it is, unless it is cut.
int sizeInPart(ZipEntry e, int room) =>
    e.method != 0 && !e.locked && e.packed + 1000 > room ? e.size : e.packed;

/// Parts given to be put together, read by their ends.
class PartSet {
  final List<(File, PageZip, PartMark)> parts;
  PartSet._(this.parts);

  PartMark get mark => parts.first.$3;
  Set<int> get have => {for (final x in parts) x.$3.no};
  List<int> get missing => [
    for (var i = 1; i <= mark.of; i++)
      if (!have.contains(i)) i,
  ];
  int get bytes => parts.fold(0, (a, x) => a + _sizes[x.$1.path]!);
  final _sizes = <String, int>{};

  /// «часть 2 («Видео»), часть 3».
  String get missingWords => partWords(mark, missing);

  static Future<PartSet> open(Iterable<File> files) async {
    final out = <int, (File, PageZip, PartMark)>{};
    final set = PartSet._([]);
    for (final f in files) {
      final PageZip z;
      try {
        z = await PageZip.open(FileSource(f));
      } catch (_) {
        throw const PartsException(
          'Один из файлов не читается: скачался не целиком?',
        );
      }
      final m = PartMark.read(z.comment);
      if (m == null) {
        throw const PartsException('Среди выбранных есть файл не из частей');
      }
      if (out.values.any((x) => x.$3.set != m.set)) {
        throw const PartsException('Это части разных файлов');
      }
      out[m.no] = (f, z, m);
      set._sizes[f.path] = await f.length();
    }
    if (out.isEmpty) throw const PartsException('Частей нет');
    set.parts.addAll([for (final k in out.keys.toList()..sort()) out[k]!]);
    return set;
  }

  /// All as one zip again. [once]: names every part carries, taken once;
  /// [drop]: those of the parts themselves.
  Future<File> join(
    File out, {
    Set<String> once = const {},
    Set<String> drop = const {},
    void Function(int bytes)? onBytes,
    bool Function()? stopped,
  }) async {
    if (missing.isNotEmpty) {
      throw PartsException('Не хватает: $missingWords');
    }
    final cuts = mark.cuts;
    final slices = <String, Map<int, (String, ZipEntry)>>{};
    final puts = <ZipPut>[];
    final seen = <String>{};
    for (final (f, z, _) in parts) {
      for (final e in z.entries) {
        if (drop.contains(e.name)) continue;
        if (once.contains(e.name) && !seen.add(e.name)) continue;
        if (_cutOf(e.name, cuts) case (final name, final no)?) {
          (slices[name] ??= {})[no] = (f.path, e);
          continue;
        }
        puts.add(ZipPut.same(f.path, e));
      }
    }
    for (final MapEntry(key: name, value: (n, size, crc)) in cuts.entries) {
      final l = slices[name] ?? const {};
      if (l.length != n) throw PartsException('«$name» собран не весь');
      puts.add(
        ZipPut(entryLike(l[1]!.$2, name, size, crc: crc), [
          for (var i = 1; i <= n; i++) PutFrom(l[i]!.$1, entry: l[i]!.$2),
        ]),
      );
    }
    return writeZip(out, puts, onBytes: onBytes, stopped: stopped);
  }
}

String partWords(PartMark m, Iterable<int> which) => [
  for (final i in which)
    'часть $i${m.labelOf(i).isEmpty ? '' : ' («${m.labelOf(i)}»)'}',
].join(', ');

(String, int)? _cutOf(String name, Map<String, Object?> cuts) {
  final m = RegExp(r'^(.*)\.(\d{3,})$', dotAll: true).firstMatch(name);
  if (m == null || !cuts.containsKey(m[1])) return null;
  return (m[1]!, int.parse(m[2]!));
}

/// The same for the reader of packs.
(String, int)? cutPieceOf(String name, PartMark? m) =>
    m == null ? null : _cutOf(name, m.cuts);

// --------------------------------------------------- pieces of any file

class PieceInfo {
  final String name;
  final int size, piece;

  /// The sums of the pieces, in order.
  final List<int> sums;
  const PieceInfo(this.name, this.size, this.piece, this.sums);

  int get count => (size / piece).ceil();

  static const _line = 'Для Notty: ';

  /// The note that goes with the pieces: how to join them without Notty.
  String get text {
    String quoted(int i) => '"${cutName(name, i)}"';
    final all = [for (var i = 1; i <= count; i++) quoted(i)];
    return 'Файл «$name» разрезан на части: $count.\r\n'
        '\r\n'
        'Notty: Настройки > Копии и перенос > Собрать из частей, выбрать '
        'все части и этот файл.\r\n'
        '\r\n'
        '7-Zip (Windows): положить все части в одну папку, открыть '
        '${quoted(1)}, нажать «Извлечь».\r\n'
        '\r\n'
        'Windows без программ, в командной строке в папке с частями:\r\n'
        'copy /b ${all.join('+')} "$name"\r\n'
        '\r\n'
        'Mac и Linux:\r\n'
        'cat ${all.join(' ')} > "$name"\r\n'
        '\r\n'
        'Должно получиться байт: $size\r\n'
        '\r\n'
        '$_line${jsonEncode({'name': name, 'size': size, 'piece': piece, 'sums': sums})}'
        '\r\n';
  }

  static PieceInfo? read(String text) {
    final at = text.lastIndexOf(_line);
    if (at < 0) return null;
    try {
      final j = jsonDecode(
        text.substring(at + _line.length).split('\n').first,
      ) as Map;
      return PieceInfo(
        j['name'] as String,
        j['size'] as int,
        j['piece'] as int,
        [for (final x in j['sums'] as List) x as int],
      );
    } catch (_) {
      return null;
    }
  }

  String get noteName => safeName('$name - как собрать.txt');
}

Future<int> _copy(
  RandomAccessFile out,
  String path,
  int from,
  int to,
  void Function(int) done,
) async {
  var sum = 0;
  await for (final b in FileSource(File(path)).pieces(from, to)) {
    sum = crc32(b, sum);
    await out.writeFrom(b);
    done(b.length);
  }
  return sum;
}

Future<int> _sum(String path, int from, int to, void Function(int) done) async {
  var sum = 0;
  await for (final b in FileSource(File(path)).pieces(from, to)) {
    sum = crc32(b, sum);
    done(b.length);
  }
  return sum;
}

Future<int> Function(void Function(int)) _pieceJob(
  String src,
  String out,
  int from,
  int to,
) => (done) async {
  final f = await File(out).open(mode: FileMode.write);
  final int sum;
  try {
    sum = await _copy(f, src, from, to, done);
    await f.flush();
  } finally {
    await f.close();
  }
  if (await _sum(out, 0, to - from, done) != sum) {
    throw const PartsException('Файл записался с ошибкой');
  }
  return sum;
};

/// Cuts bytes [from]..[to] of [src] out into [out]; gives their sum.
Future<int> cutPiece(
  File src,
  File out,
  int from,
  int to, {
  void Function(int bytes)? onBytes,
  bool Function()? stopped,
}) async {
  try {
    return await apart(
      _pieceJob(src.path, out.path, from, to),
      onBytes: onBytes,
      stopped: stopped,
    );
  } catch (_) {
    if (await out.exists()) await out.delete();
    rethrow;
  }
}

Future<List<int>> Function(void Function(int)) _sumsJob(
  String src,
  int size,
  int piece,
) =>
    (done) async => [
      for (var at = 0; at < size; at += piece)
        await _sum(src, at, at + piece < size ? at + piece : size, done),
    ];

Future<List<int>> pieceSums(
  File src,
  int piece, {
  void Function(int bytes)? onBytes,
  bool Function()? stopped,
}) async => apart(
  _sumsJob(src.path, await src.length(), piece),
  onBytes: onBytes,
  stopped: stopped,
);

final _pieceName = RegExp(r'^(.+?)( ?\(\d+\))?\.(\d{3})$', dotAll: true);

/// «film.mkv.002» → («film.mkv», 2). A copy the browser called
/// «film.mkv (1).002» is the same piece.
(String, int)? pieceOf(String name) {
  final m = _pieceName.firstMatch(name);
  if (m == null) return null;
  return (m[1]!, int.parse(m[3]!));
}

/// Pieces to be joined, looked through: in order, none missing.
class PieceSet {
  final String name;
  final List<File> files;
  final PieceInfo? info;
  final int size;
  const PieceSet(this.name, this.files, this.info, this.size);

  static Future<PieceSet> of(List<(String name, File file)> given) async {
    PieceInfo? info;
    final by = <int, File>{};
    final names = <String>{};
    for (final (name, f) in given) {
      if (pieceOf(name) case (final base, final no)?) {
        names.add(base);
        by[no] = f;
      } else if (name.toLowerCase().endsWith('.txt') &&
          await f.length() < 1 << 20) {
        info ??= PieceInfo.read(
          utf8.decode(await f.readAsBytes(), allowMalformed: true),
        );
      }
    }
    if (by.isEmpty) throw const PartsException('Среди выбранных нет частей');
    if (names.length > 1) {
      throw const PartsException('Это части разных файлов');
    }
    final last = info?.count ?? (by.keys.toList()..sort()).last;
    final gone = [
      for (var i = 1; i <= last; i++)
        if (!by.containsKey(i)) i,
    ];
    if (gone.isNotEmpty) {
      throw PartsException(
        'Не хватает ${gone.length == 1 ? 'части' : 'частей'} '
        '${gone.join(', ')}',
      );
    }
    final files = [for (var i = 1; i <= last; i++) by[i]!];
    final sizes = [for (final f in files) await f.length()];
    final piece = info?.piece ?? sizes.first;
    for (final (i, s) in sizes.indexed) {
      final want = i < sizes.length - 1
          ? piece
          : info == null
          ? null
          : info.size - piece * i;
      if (want != null && s != want) {
        throw PartsException('Часть ${i + 1} скачалась не целиком');
      }
      if (s > piece) throw const PartsException('Не хватает последних частей');
    }
    return PieceSet(
      info?.name ?? names.single,
      files,
      info,
      sizes.fold(0, (a, b) => a + b),
    );
  }

  /// Joins them into [out] and compares. Whether the sums of the note were
  /// at hand is for the caller to tell ([info]).
  Future<File> join(
    File out, {
    void Function(int bytes)? onBytes,
    bool Function()? stopped,
  }) async {
    try {
      await apart(
        _joinJob([for (final f in files) f.path], out.path, info?.sums),
        onBytes: onBytes,
        stopped: stopped,
      );
    } catch (_) {
      if (await out.exists()) await out.delete();
      rethrow;
    }
    return out;
  }
}

Future<bool> Function(void Function(int)) _joinJob(
  List<String> from,
  String out,
  List<int>? sums,
) => (done) async {
  final got = <(int, int)>[];
  final f = await File(out).open(mode: FileMode.write);
  try {
    for (final (i, path) in from.indexed) {
      final n = await File(path).length();
      final sum = await _copy(f, path, 0, n, done);
      if (sums != null && sums[i] != sum) {
        throw PartsException('Часть ${i + 1} повреждена: скачайте её заново');
      }
      got.add((n, sum));
    }
    await f.flush();
  } finally {
    await f.close();
  }
  var at = 0;
  for (final (n, sum) in got) {
    if (await _sum(out, at, at + n, done) != sum) {
      throw const PartsException('Файл записался с ошибкой');
    }
    at += n;
  }
  return true;
};

/// A folder for the parts made of one file, under [root] (kept a day).
Future<Directory> freshPartsDir(Directory root) =>
    Directory(p.join(root.path, newId())).create(recursive: true);
