/// An app cut into parts: .xapk, .apks, .apkm. Inside is the app itself, a
/// piece for each processor, screen and language, and the data of games.
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

bool looksLikeAppBox(String name) =>
    const {'.xapk', '.apks', '.apkm'}.contains(p.extension(name).toLowerCase());

class AppBoxError implements Exception {
  final String message;
  const AppBoxError(this.message);
  @override
  String toString() => message;
}

/// What of the box goes onto this phone, as names inside it.
class AppParts {
  final String base;
  final List<String> pieces;

  /// The data of a game, laid beside the app.
  final List<String> data;

  /// Processors the pieces are for, when none is this phone's.
  final List<String> strange;
  const AppParts(
    this.base,
    this.pieces, [
    this.data = const [],
    this.strange = const [],
  ]);
}

const _processors = [
  'arm64_v8a',
  'armeabi_v7a',
  'armeabi',
  'x86_64',
  'x86',
  'mips64',
  'mips',
];

/// The processor the piece [name] is made for.
String? processorOf(String name) {
  final n = p.posix
      .basenameWithoutExtension(name)
      .toLowerCase()
      .replaceAll('-', '_');
  for (final x in _processors) {
    if (n == x || n.endsWith('.$x') || n.endsWith('_$x')) return x;
  }
  return null;
}

/// [names] = all files of the box; [phone] = the processors the phone knows,
/// its own first.
AppParts chooseParts(List<String> names, List<String> phone) {
  final data = [
    for (final n in names)
      if (n.toLowerCase().endsWith('.obb')) n,
  ];
  var apks = [
    for (final n in names)
      if (n.toLowerCase().endsWith('.apk') && !n.startsWith('__MACOSX')) n,
  ];
  if (apks.isEmpty) throw const AppBoxError('Внутри нет приложения');
  // As Google's own tool makes them: whole ones for old phones lie beside.
  final cut = [
    for (final n in apks)
      if (n.startsWith('splits/')) n,
  ];
  if (cut.isNotEmpty) {
    // «_2» is the same piece made for another Android.
    apks = [
      for (final n in cut)
        if (!RegExp(r'_\d+\.apk$').hasMatch(n)) n,
    ];
  }
  bool piece(String n) => RegExp(
    r'^(?:split_)?config\.|^split_|^base-(?!master)',
    caseSensitive: false,
  ).hasMatch(p.posix.basename(n));
  final whole = [
    for (final n in apks)
      if (!piece(n)) n,
  ];
  if (whole.isEmpty) throw const AppBoxError('Внутри нет самого приложения');
  int rank(String n) => switch (p.posix.basename(n).toLowerCase()) {
    'base.apk' || 'base-master.apk' || 'universal.apk' => 0,
    _ => 1,
  };
  whole.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.length.compareTo(b.length);
  });
  final base = whole.first;
  final rest = [
    for (final n in apks)
      if (n != base) n,
  ];
  final made = {for (final n in rest) ?processorOf(n)};
  final own = [for (final x in phone) x.toLowerCase().replaceAll('-', '_')]
      .where(made.contains)
      .firstOrNull;
  return AppParts(
    base,
    [
      for (final n in rest)
        if (processorOf(n) case final x when x == null || x == own) n,
    ],
    data,
    made.isNotEmpty && own == null ? made.toList() : const [],
  );
}

/// The parts of [box] laid into [dir]: the app first, then its pieces.
Future<({List<File> apks, List<File> data, List<String> strange})> openAppBox(
  File box,
  Directory dir,
  List<String> phone,
) async {
  final input = InputFileStream(box.path);
  try {
    final Archive zip;
    try {
      zip = ZipDecoder().decodeStream(input);
    } catch (_) {
      throw const AppBoxError('Файл повреждён или неполный');
    }
    final files = {
      for (final f in zip.files)
        if (f.isFile) f.name: f,
    };
    var parts = chooseParts(files.keys.toList(), phone);
    // An .xapk names its own app: others of the same length are no guess.
    if (files['manifest.json'] case final m?) {
      try {
        final j = jsonDecode(utf8.decode(m.readBytes()!)) as Map;
        for (final s in (j['split_apks'] as List?) ?? const []) {
          if (s is Map && s['id'] == 'base' && files.containsKey(s['file'])) {
            final base = s['file'] as String;
            parts = AppParts(
              base,
              {
                for (final n in [parts.base, ...parts.pieces])
                  if (n != base) n,
              }.toList(),
              parts.data,
              parts.strange,
            );
          }
        }
      } catch (_) {
        // Told by the names then.
      }
    }
    await dir.create(recursive: true);
    Future<File> lay(String name, String as) async {
      final out = OutputFileStream(p.join(dir.path, as));
      files[name]!.writeContent(out);
      await out.close();
      return File(p.join(dir.path, as));
    }

    return (
      apks: [
        await lay(parts.base, 'base.apk'),
        for (final (i, n) in parts.pieces.indexed) await lay(n, 'part_$i.apk'),
      ],
      data: [
        // Its name says to the game what it is; never a path.
        for (final n in parts.data)
          await lay(n, p.posix.basename(n).replaceAll('\\', '_')),
      ],
      strange: parts.strange,
    );
  } finally {
    await input.close();
  }
}
