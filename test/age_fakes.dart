import 'dart:io';
import 'dart:typed_data';

import 'package:notty/data/ages.dart';
import 'package:notty/services/age_net.dart';

import 'helpers.dart';

/// Tells by the colour in the middle, so that tests need no networks.
class ColourNet implements AgeNet {
  static const ordinary = 0x3060f0, teen = 0x30d060, adult = 0xf03030;
  static const doubt = 0xf0e030;
  int looks = 0;

  @override
  Future<Float32List> signs(Float32List px) async {
    looks++;
    final at = (224 * 448 + 224) * 3;
    final b = px[at] > 128, g = px[at + 1] > 128, r = px[at + 2] > 128;
    final out = Float32List(10861);
    if (r && !g && !b) {
      out[3] = 0.9;
    } else if (g && !r && !b) {
      out[2] = 0.6;
    } else if (r && g && !b) {
      out[495] = 0.5; // tied
    }
    return out;
  }

  @override
  Future<Float32List> rating(Float32List px) async =>
      Float32List.fromList([1, 0, 0]);
  @override
  Future<double> drawn(Float32List px) async => 1;
  @override
  Future<double> photo(Float32List px) async => 0;
  @override
  Future<List<double>> body(Float32List px) async =>
      List.filled(PhotoSigns.kinds, 0);
  @override
  Future<void> close() async {}
}

Future<ColourNet> useColourNet() async {
  final n = ColourNet();
  AgePart.make = (_) => n;
  AgePart.instance
    ..dir = Directory((await tempDir()).path)
    ..ready = true;
  return n;
}

void dropColourNet() {
  AgePart.make = null;
  AgePart.instance
    ..dir = null
    ..ready = false;
}
