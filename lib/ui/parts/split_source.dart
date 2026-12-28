import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../core/crypto.dart';
import '../../core/natural_sort.dart';
import '../../data/app_box.dart' show looksLikeAppBox;
import '../../data/boxes.dart';
import '../../data/models.dart' show AttachmentKind, newId;
import '../../data/pack_parts.dart';
import '../../data/page_zip.dart';
import '../../data/parts.dart';
import '../../data/phone_folder.dart' show kindOfName;
import '../../services/platform_services.dart';

/// Ways to make a big file into parts.
enum SplitWay {
  size('По размеру', 'сколько влезет в каждую часть'),
  kinds('По видам', 'записи, фото, видео и звук отдельно'),
  ticks('Галочками', 'сами отметите, что отдельно'),
  time('По времени', 'каждая часть смотрится сама'),
  pieces('Просто на куски', 'откроется только после сборки, точь-в-точь');

  const SplitWay(this.label, this.about);
  final String label, about;
}

/// A part as the screen shows it.
class SplitPart {
  final String label, name;
  final int bytes;

  /// What lies in it: «340 фото, 12 видео».
  final Map<PartKind, int> counts;
  const SplitPart(this.label, this.name, this.bytes, [this.counts = const {}]);
}

/// The parts planned, each made when asked for.
class SplitPlan {
  final List<SplitPart> parts;

  /// Writes part [i] into the folder.
  final Future<File> Function(
    int i,
    Directory to,
    void Function(int bytes)? onBytes,
    bool Function()? stopped,
  )
  make;

  /// The note on how to join the pieces, for those that need one.
  final Future<File> Function(
    Directory to,
    void Function(int bytes)? onBytes,
    bool Function()? stopped,
  )?
  note;
  const SplitPlan(this.parts, this.make, {this.note});
}

/// A big file looked into: [items] when there is something inside to choose.
class SplitSource {
  final PlatformServices services;
  final File file;
  final String name;
  final int size;
  final PackInside? pack;
  final PageZip? zip;
  final Box? box;
  final List<PartItem> items;
  SplitSource._(
    this.services,
    this.file,
    this.name,
    this.size, {
    this.pack,
    this.zip,
    this.box,
    this.items = const [],
  });

  bool get isVideo => kindOfName(name) == AttachmentKind.video;

  /// Its parts are of no use alone.
  bool get isApp => looksLikeAppBox(name);

  /// [password] is asked when it is a pack; null then = only pieces.
  static Future<SplitSource> open(
    PlatformServices services,
    File file,
    String name,
    Future<String?> Function(Future<String?> Function(String) check) password,
  ) async {
    final size = await file.length();
    final lower = name.toLowerCase();
    if (lower.endsWith('.notty')) {
      PackInside? pack;
      Future<String?> check(String s) async {
        try {
          pack = await PackInside.open(file, s);
          return null;
        } on WrongPasswordException {
          return 'Неверный пароль от файла';
        } catch (_) {
          return null;
        }
      }

      if (await _isPack(file)) await password(check);
      return SplitSource._(
        services,
        file,
        name,
        size,
        pack: pack,
        items: [...?pack?.items]
          ..sort((a, b) {
            final c = naturalCompare(a.group, b.group);
            return c != 0 ? c : naturalCompare(a.name, b.name);
          }),
      );
    }
    if (looksLikeBox(name) || looksLikeAppBox(name)) {
      try {
        final z = await PageZip.open(FileSource(file));
        return SplitSource._(
          services,
          file,
          name,
          size,
          zip: z,
          items: _ofBox([
            for (final (i, e) in z.entries.indexed)
              if (!e.isDir) (i, e.name, e.packed),
          ]),
        );
      } catch (_) {}
      try {
        final b = await Box.open(services, file);
        if (!b.locked) {
          return SplitSource._(
            services,
            file,
            name,
            size,
            box: b,
            items: _ofBox([for (final e in b.files) (e.at, e.name, e.size)]),
          );
        }
      } catch (_) {}
    }
    return SplitSource._(services, file, name, size);
  }

  static Future<bool> _isPack(File f) async {
    try {
      return (await PageZip.open(FileSource(f))).entries
          .any((e) => e.name == 'nodes.bin');
    } catch (_) {
      return false;
    }
  }

  static List<PartItem> _ofBox(List<(int, String, int)> l) => [
    for (final (at, name, size) in l)
      PartItem(
        at,
        name,
        PartKind.of(kindOfName(name)),
        size,
        group: switch (p.posix.dirname(name)) {
          '.' => '',
          final d => d,
        },
      ),
  ]..sort((a, b) => naturalCompare(a.name, b.name));

  Map<PartKind, (int, int)> get inside {
    final m = <PartKind, (int, int)>{};
    final x = pack;
    if (x != null) m[PartKind.notes] = (x.notes, x.head);
    for (final i in items) {
      final (n, b) = m[i.kind] ?? (0, 0);
      m[i.kind] = (n + 1, b + i.size);
    }
    return {for (final k in PartKind.values) k: ?m[k]};
  }

  List<SplitWay> get ways => [
    if (items.length > 1) ...[
      SplitWay.size,
      if (inside.length > 1) SplitWay.kinds,
      SplitWay.ticks,
    ],
    if (isVideo) SplitWay.time,
    SplitWay.pieces,
  ];

  /// The bytes to go through for all [SplitPlan.parts] together.
  Future<SplitPlan> plan(
    SplitWay way,
    int limit, {
    Set<int> ticked = const {},
    void Function(int bytes)? onBytes,
  }) async {
    switch (way) {
      case SplitWay.pieces:
        return _pieces(limit);
      case SplitWay.time:
        return _times(limit, onBytes);
      default:
        break;
    }
    final z = zip;
    final all = z == null
        ? items
        : [
            for (final i in items)
              PartItem(
                i.at,
                i.name,
                i.kind,
                // A little less than there is room for: one near the edge
                // is counted as it is cut.
                sizeInPart(z.entries[i.at], limit * 3 ~/ 4),
                group: i.group,
              ),
          ];
    final deal = dealOut(
      switch (way) {
        SplitWay.kinds => [
          if (pack != null) (PartKind.notes.label, const <PartItem>[]),
          for (final k in PartKind.values)
            if (all.any((i) => i.kind == k))
              (
                k.label,
                [
                  for (final i in all)
                    if (i.kind == k) i,
                ],
              ),
        ],
        SplitWay.ticks => [
          for (final on in const [true, false])
            if (all.any((i) => ticked.contains(i.at) == on))
              (
                on ? 'Отмеченное' : 'Остальное',
                [
                  for (final i in all)
                    if (ticked.contains(i.at) == on) i,
                ],
              ),
        ],
        _ => [('', all)],
      },
      limit: limit,
      head: pack?.head ?? 0,
      // Pages and episodes go on in a row.
      inOrder: pack == null,
    );
    if (z != null &&
        deal.any(
          (d) => d.slices.any((s) => s.cut && z.entries[s.item.at].locked),
        )) {
      throw const PartsException(
        'Внутри есть файл под паролем больше части: разделите просто на куски',
      );
    }
    final List<PartMark> marks;
    final String ending;
    if (pack case final x?) {
      marks = x.marks(deal, name);
      ending = '.notty';
    } else {
      final sizes = {for (final i in items) i.at: i.size};
      marks = marksFor(
        deal,
        kind: 'box',
        name: name,
        seed: size.toUnsigned(32),
        crcOf: (i) => z?.entries[i.at].crc ?? 0,
        nameOf: (i) => i.name.isEmpty ? '${sizes[i.at]}' : i.name,
      );
      final was = p.extension(name).toLowerCase();
      ending = switch (was) {
        '.cbz' || '.cbr' || '.cb7' => '.cbz',
        _ => '.zip',
      };
    }
    return SplitPlan(
      [
        for (final (i, d) in deal.indexed)
          SplitPart(d.label, partFileName(marks[i], ending), d.bytes, d.counts),
      ],
      (i, to, onBytes, stopped) async {
        final out = File(p.join(to.path, partFileName(marks[i], ending)));
        if (pack case final x?) {
          return x.make(
            deal,
            marks[i],
            out,
            onBytes: onBytes,
            stopped: stopped,
          );
        }
        if (z != null) {
          return writeZip(
            out,
            [
              if (i == 0)
                for (final e in z.entries)
                  if (e.isDir) ZipPut.same(file.path, e),
              ...putsOf(deal[i], file.path, z.entries),
            ],
            comment: marks[i].write(),
            onBytes: onBytes,
            stopped: stopped,
          );
        }
        return _fromBox(deal[i], marks[i], out, onBytes, stopped);
      },
    );
  }

  /// Rar and 7z are read by the phone alone: taken out first.
  Future<File> _fromBox(
    PartPlan deal,
    PartMark mark,
    File out,
    void Function(int bytes)? onBytes,
    bool Function()? stopped,
  ) async {
    final b = box!;
    final by = {for (final e in b.files) e.at: e};
    final temp = await (await services.tempDir()).createTemp('part_');
    try {
      final got = await b.take([
        for (final s in deal.slices) by[s.item.at]!,
      ], temp);
      final files = {for (final e in got.entries) e.key.at: e.value};
      return await writeZip(
        out,
        [
          for (final s in deal.slices)
            ZipPut(
              ZipEntry(
                s.cut ? cutName(s.item.name, s.no) : s.item.name,
                0,
                s.size,
                s.size,
                0,
                false,
              ),
              [PutFrom(files[s.item.at]!.path, from: s.from, to: s.to)],
            ),
        ],
        comment: mark.write(),
        onBytes: onBytes,
        stopped: stopped,
      );
    } finally {
      await temp.delete(recursive: true);
    }
  }

  SplitPlan _pieces(int limit) {
    if (limit < leastPart) {
      throw const PartsException('Слишком маленький размер части');
    }
    final n = (size / limit).ceil();
    if (n > mostParts) {
      throw const PartsException(
        'Частей слишком много: возьмите размер больше',
      );
    }
    final base = safeName(name);
    final sums = <int, int>{};
    return SplitPlan(
      [
        for (var i = 0; i < n; i++)
          SplitPart(
            '',
            cutName(base, i + 1),
            i < n - 1 ? limit : size - limit * i,
          ),
      ],
      (i, to, onBytes, stopped) async {
        final out = File(p.join(to.path, cutName(base, i + 1)));
        final from = limit * i;
        sums[i] = await cutPiece(
          file,
          out,
          from,
          from + limit < size ? from + limit : size,
          onBytes: onBytes,
          stopped: stopped,
        );
        return out;
      },
      note: (to, onBytes, stopped) async {
        final all = sums.length == n
            ? [for (var i = 0; i < n; i++) sums[i]!]
            : await pieceSums(file, limit, onBytes: onBytes, stopped: stopped);
        final info = PieceInfo(base, size, limit, all);
        final f = File(p.join(to.path, info.noteName));
        await f.writeAsString(info.text);
        return f;
      },
    );
  }

  Future<SplitPlan> _times(int limit, void Function(int)? onBytes) async {
    final l = await _polled(
      onBytes,
      null,
      () => services.videoPartsPlan(file.path, limit - (limit >> 6)),
    );
    if (l == null || l.isEmpty) {
      throw const PartsException(
        'Это видео по времени не делится. Разделите просто на куски',
      );
    }
    final base = safeName(p.basenameWithoutExtension(name));
    String nameOf(int i) =>
        '$base - ${'${i + 1}'.padLeft('${l.length}'.length, '0')} из '
        '${l.length}.mp4';
    return SplitPlan(
      [
        for (final (i, x) in l.indexed)
          SplitPart('${_clock(x.from)} – ${_clock(x.to)}', nameOf(i), x.bytes),
      ],
      (i, to, onBytes, stopped) async {
        final out = File(p.join(to.path, nameOf(i)));
        final r = await _polled(
          onBytes,
          stopped,
          () => services.videoPart(
            file.path,
            out,
            l[i].from,
            l[i].to,
            last: i == l.length - 1,
          ),
        );
        if (r == 'stopped') throw const PartsStopped();
        if (r != 'ok') {
          throw const PartsException(
            'Телефон не смог сделать эту часть. Разделите просто на куски',
          );
        }
        return out;
      },
    );
  }

  static String _clock(int us) {
    final d = Duration(microseconds: us);
    String two(int x) => '$x'.padLeft(2, '0');
    final m = two(d.inMinutes % 60), s = two(d.inSeconds % 60);
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  Future<T> _polled<T>(
    void Function(int)? onBytes,
    bool Function()? stopped,
    Future<T> Function() work,
  ) => pollVideo(services, onBytes, stopped, work);

  /// A little picture of [i]; null when there is none to show.
  Future<Uint8List?> thumb(PartItem i) async {
    if (i.kind != PartKind.photos && i.kind != PartKind.videos) return null;
    if (i.size > 80 << 20) return null;
    try {
      final Uint8List b;
      if (pack case final x?) {
        b = await x.bytes(i);
      } else if (zip case final z?) {
        b = await z.read(z.entries[i.at]);
      } else {
        return null;
      }
      if (i.kind == PartKind.photos) return b;
      final dir = await services.tempDir();
      final src = File(p.join(dir.path, 'thumb_${newId()}.mp4'));
      final out = File('${src.path}.jpg');
      try {
        await src.writeAsBytes(b);
        final ok = await services.videoFrame(
          src.path,
          const Duration(seconds: 1),
          out,
          side: 240,
        );
        return ok ? await out.readAsBytes() : null;
      } finally {
        if (await src.exists()) await src.delete();
        if (await out.exists()) await out.delete();
      }
    } catch (_) {
      return null;
    }
  }
}

/// Runs [work] of the phone's video tools, asking now and then how far it
/// is and whether to stop.
Future<T> pollVideo<T>(
  PlatformServices s,
  void Function(int bytes)? onBytes,
  bool Function()? stopped,
  Future<T> Function() work,
) async {
  final t = Timer.periodic(const Duration(milliseconds: 400), (_) async {
    if (stopped?.call() ?? false) return s.videoPartsStop();
    onBytes?.call(await s.videoPartsDone());
  });
  try {
    return await work();
  } finally {
    t.cancel();
  }
}
