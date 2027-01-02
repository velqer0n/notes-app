/// Reads words off a picture on the phone: PP-OCR (PaddleOCR, Apache-2.0).
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../data/page_text.dart';
import '../data/photo_look.dart' show Pixels;

abstract class TextEyes {
  /// Where lines are on 3×[h]×[w] numbers: [w]×[h] of 0…1.
  Future<Float32List> find(Float32List px, int w, int h);

  /// What is written on 3×48×[w] numbers, see [wordsFrom]; [russian] asks
  /// the network that knows Cyrillic letters.
  Future<Float32List> read(Float32List px, int w, {bool russian = false});
  List<String> signs({bool russian = false});
  Future<void> close();
}

class OnnxTextEyes implements TextEyes {
  final Directory dir;
  OnnxTextEyes(this.dir);
  final _open = <String, OrtSession>{};
  final _signs = <String, List<String>>{};

  Future<Float32List> _run(String name, Float32List px, int w, int h) async {
    final s = _open[name] ??= await OnnxRuntime().createSession(
      '${dir.path}/$name.onnx',
      options: OrtSessionOptions(intraOpNumThreads: 4, useArena: false),
    );
    final x = await OrtValue.fromList(px, [1, 3, h, w]);
    Map<String, OrtValue>? r;
    try {
      r = await s.run({s.inputNames.first: x});
      final l = await r[s.outputNames.first]!.asFlattenedList();
      return l is Float32List ? l : Float32List.fromList(l.cast<double>());
    } finally {
      for (final v in [x, ...?r?.values]) {
        await v.dispose();
      }
    }
  }

  String _reader(bool russian) => russian ? 'read_ru' : 'read';

  @override
  Future<Float32List> find(Float32List px, int w, int h) =>
      _run('find', px, w, h);
  @override
  Future<Float32List> read(Float32List px, int w, {bool russian = false}) =>
      _run(_reader(russian), px, w, readHigh);
  @override
  List<String> signs({bool russian = false}) =>
      _signs[_reader(russian)] ??= File('${dir.path}/${_reader(russian)}.txt')
          .readAsStringSync()
          .split('\n');

  @override
  Future<void> close() async {
    for (final s in _open.values) {
      await s.close();
    }
    _open.clear();
  }
}

// Apart: a closure made in readPage would take the networks along.
Future<Float32List> _find(Pixels p, int top, int high, int w, int h) =>
    Isolate.run(() => findPlanes(p, top, high, w, h));
Future<List<LineBox>> _lines(
  Float32List map,
  int w,
  int h,
  int toW,
  int toH,
  int top,
) => Isolate.run(() => linesFrom(map, w, h, toW, toH, top: top));
Future<(Float32List, int)> _flat(Pixels p, LineBox b) =>
    Isolate.run(() => readPlanes(p, b));

/// What is written on [p]. [lang] is of the picture ('ru', 'en', 'ja',
/// 'zh'); null = found out by the first lines. [pick]: which of the lines
/// found are to be read, all by default.
Future<List<TextLine>> readPage(
  TextEyes eyes,
  Pixels p, {
  String? lang,
  List<LineBox> Function(List<LineBox> all)? pick,
}) async {
  final found = <LineBox>[];
  final pieces = findPieces(p.w, p.h);
  for (final (top, high) in pieces) {
    final (w, h) = findSize(p.w, high);
    final px = await _find(p, top, high, w, h);
    final map = await eyes.find(px, w, h);
    found.addAll(await _lines(map, w, h, p.w, high, top));
  }
  final all = pieces.length > 1 ? withoutDoubles(found) : found;
  final boxes = pick == null ? all : pick(all).toList();
  if (boxes.isEmpty) return const [];
  // The longest lines tell the language best.
  boxes.sort((a, b) => _long(b).compareTo(_long(a)));
  Future<TextLine> read(LineBox b, bool russian) async {
    final (px, w) = await _flat(p, b);
    final (text, sure) = wordsFrom(
      await eyes.read(px, w, russian: russian),
      eyes.signs(russian: russian),
    );
    return TextLine(b, text, sure);
  }

  var russian = lang == 'ru';
  final out = <TextLine>[];
  if (lang == null) {
    final some = boxes.take(3).toList();
    final a = [for (final b in some) await read(b, false)];
    final c = [for (final b in some) await read(b, true)];
    russian = inRussian([for (final x in a) x.text], [for (final x in c) x]);
    out.addAll(russian ? c : a);
  }
  for (final b in boxes.skip(out.length)) {
    out.add(await read(b, russian));
  }
  return [
    for (final x in out)
      if (x.sure >= 0.5 && x.text.isNotEmpty)
        russian ? TextLine(x.box, russianLetters(x.text), x.sure) : x,
  ];
}

double _long(LineBox b) => (b.upright ? b.h : b.w) / b.size;

/// Letters no Latin one looks like. The network of both alphabets writes
/// them only where they are; the other one is often surer of itself while it
/// reads «СТОЛ» as «CTON», so how sure they are decides nothing.
final _onlyRussian = RegExp('[БГДЖЗИЙЛПФЦЧШЩЪЫЬЭЮЯбвгджзийклмнптфцчшщъыьэюя]');
final _letter = RegExp(r'\p{L}', unicode: true);
final _east = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]');

/// Whether a page is in Russian by a few of its lines, read by the network
/// of all letters ([plain]) and by the one that knows Cyrillic ([russian]).
bool inRussian(List<String> plain, List<TextLine> russian) {
  final east = plain.fold(0, (a, x) => a + _east.allMatches(x).length);
  var own = 0, all = 0;
  for (final x in russian) {
    if (x.sure < 0.5) continue;
    own += _onlyRussian.allMatches(x.text).length;
    all += _letter.allMatches(x.text).length;
  }
  return own >= 2 && own * 6 >= all && own > east;
}

const _latin = 'ABEKMHOPCTXYaeopcyxk', _same = 'АВЕКМНОРСТХУаеорсухк';
final _word = RegExp(r'[A-Za-zА-Яа-яЁё]+');
final _ownLatin = RegExp('[DFGIJLNQRSUVWZbdfghijlmnqrstuvwz]');

/// «BOT TAK» on a Russian page is «ВОТ ТАК»: words made wholly of letters
/// that look the same. A line with real Latin words is left.
String russianLetters(String line) {
  if (_ownLatin.hasMatch(line)) return line;
  return line.replaceAllMapped(
    _word,
    (m) => [
      for (final c in m[0]!.split(''))
        _latin.contains(c) ? _same[_latin.indexOf(c)] : c,
    ].join(),
  );
}
