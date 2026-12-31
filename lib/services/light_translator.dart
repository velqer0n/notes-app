/// The light translator: Mozilla's small networks (the ones Firefox
/// translates pages with) in a hidden page that has no way to the network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart' show ZstdDecoder;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

import '../data/translate_text.dart' show translateLangs;
import 'extra_part.dart';
import 'platform_services.dart';
import 'voice_store.dart' show VoiceFile;

const _mozilla =
    'https://firefox-settings-attachments.cdn.mozilla.net/main-workspace/'
    'translations-models-v2';

/// Files of each way: every language goes to English and back.
const lightFiles = <String, List<VoiceFile>>{
  'en-ru': [
    VoiceFile(
      'en-ru.vocab.zst',
      '$_mozilla/e88102cf-1664-482e-a1f2-a5e1390e2584.zst',
      345737,
      '088a38d8b5faf6315b284e3088714f70a8c79438496b15826b6c62496503c447',
    ),
    VoiceFile(
      'en-ru.model.zst',
      '$_mozilla/bcb1b4a7-3a6a-4974-86f6-76f39b1adf28.zst',
      21044601,
      'a55b2af86653d6e5f4501c674f3806535734f93540e83db19bffdafe456d0887',
    ),
    VoiceFile(
      'en-ru.lex.zst',
      '$_mozilla/c846c29f-b9e0-465d-b74f-de3e022de8c7.zst',
      1013057,
      'd7998ec23c850255c2436bab1a248944877f63bf1842e02f67e50807d172b1bf',
    ),
  ],
  'ru-en': [
    VoiceFile(
      'ru-en.vocab.zst',
      '$_mozilla/20260901210122--ae25ce40-fafe-4007-b46e-a6102be02380--869477ea-0384-4cda-be95-823dfc66f128.zst',
      366313,
      'db7d5931908ba7597ec12fcbab9109c5e254c582b1fe515e7d76ab2cd36388c6',
    ),
    VoiceFile(
      'ru-en.lex.zst',
      '$_mozilla/20260901210123--a88cb304-587e-4b4f-8ae2-14c56187aa8d--7ca1a627-9daa-4458-b7a1-d06b83fd952b.zst',
      1553356,
      'e22557093855eb6e81170ffd91512fa49eac4bd17ffb1159eedc4339c6638aca',
    ),
    VoiceFile(
      'ru-en.model.zst',
      '$_mozilla/20260901210120--f62bc4c8-4ab7-4393-ba90-c6424e407eed--df7c8cfe-6ab9-457c-940a-d4436ed73b9f.zst',
      22222762,
      '7ea801682242498cb1ab3fcd7c17ed78d27849608cb9277781d27fe963b0c8bc',
    ),
  ],
  'en-ja': [
    VoiceFile(
      'en-ja.lex.zst',
      '$_mozilla/83e22dc9-40c4-4ac1-8c25-5d3877b5f628.zst',
      1751977,
      '8954d5b63432366992b22ad2aaa11895e2643014835049fe677655540a705915',
    ),
    VoiceFile(
      'en-ja.trgvocab.zst',
      '$_mozilla/e54d177c-1131-4fbf-90ea-6741a98d6675.zst',
      361180,
      '5384abf34f0e1298f795bd14909a577272059041e60f91a5eb10500e35d0ee98',
    ),
    VoiceFile(
      'en-ja.srcvocab.zst',
      '$_mozilla/d10e4482-b9ba-4565-ab44-5ba3cebcf94b.zst',
      345747,
      'dd1e93d625d9a8d8a42f75255343f302ea37527933eda1a490652b66a7408a64',
    ),
    VoiceFile(
      'en-ja.model.zst',
      '$_mozilla/a01a5318-41c7-4266-8fe1-66c105d6d711.zst',
      32431590,
      'f92259b9904812350b71f440c3328f3e2e856f31c1a3ab6002756380dd908e00',
    ),
  ],
  'ja-en': [
    VoiceFile(
      'ja-en.model.zst',
      '$_mozilla/74c6f502-909a-4683-a5f3-e1283ad086a9.zst',
      31973916,
      'dadb385632174c77ab57c130c9e3cab1cd1a6874fe85b799a8b0af439fe78c91',
    ),
    VoiceFile(
      'ja-en.vocab.zst',
      '$_mozilla/9c331ae2-c079-425a-908b-c1a3192dcfaa.zst',
      617539,
      'f41f32e36f879643a47fedbd0616fa12f416da62e23af8620ee4fc7705217acc',
    ),
    VoiceFile(
      'ja-en.lex.zst',
      '$_mozilla/55f9a9f0-891f-448b-85b7-d62488b45b1e.zst',
      3359102,
      '571403c44adfa4d545e9e4d537e0e7e56ab6bc3858669db7545c70b0bf39f31e',
    ),
  ],
  'en-zh': [
    VoiceFile(
      'en-zh.lex.zst',
      '$_mozilla/900beaed-2dba-4a88-ad7c-852ec9e73f6a.zst',
      2499275,
      'c7e4b2ee202e6cf526d07f9c5a47b759ba32b0b42a5353d3db4ee1ff3bfb5217',
    ),
    VoiceFile(
      'en-zh.srcvocab.zst',
      '$_mozilla/83278466-fec4-4944-a99d-c2372fa9de88.zst',
      348078,
      'ec495ad8f0c80ba4eae5ac3b9a8e2ccb4a3a7becb1992efcfea5f4653ffdece1',
    ),
    VoiceFile(
      'en-zh.trgvocab.zst',
      '$_mozilla/84236654-1b66-42fc-9ba2-74c37f27e5eb.zst',
      354994,
      '25c6c984a7556cb6478b9f1748ff68d8fd433c0e7d472bfdbd4d64a2dffa21f1',
    ),
    VoiceFile(
      'en-zh.model.zst',
      '$_mozilla/321191b6-2c42-4bca-84ec-b7b074b67bd6.zst',
      32923790,
      'f0c96e546b0af7c1fe84647d450b1eba0b0591c167e1ead135b334e4b54f6e08',
    ),
  ],
  'zh-en': [
    VoiceFile(
      'zh-en.vocab.zst',
      '$_mozilla/369efa59-d98e-4aa9-8a91-363ba16c3ba7.zst',
      611595,
      '4f9c18c3665d995845a4e3ff71476a881a2c4257a5caf88a042237f4d1f14e58',
    ),
    VoiceFile(
      'zh-en.lex.zst',
      '$_mozilla/a2261cbe-7fe7-498d-a128-c08d918b42fc.zst',
      3427789,
      '59d9e4341d8cd4403ea1d12fc54c6100c4f25a7529df1f21f3d35952808e7d45',
    ),
    VoiceFile(
      'zh-en.model.zst',
      '$_mozilla/8bb74789-fad9-40e0-8f49-d3e017106138.zst',
      32186434,
      '37af47d465cd0bfdf5cf3c6452e860c6682519a7109f86c33cf5f332a3f4cfa4',
    ),
  ],
};

/// The ways from [from] to [to]: by way of English when neither is.
List<String> lightWays(String from, String to) => from == to
    ? const []
    : from == 'en' || to == 'en'
    ? ['$from-$to']
    : ['$from-en', 'en-$to'];

/// The files of [ways] on the phone, got as any other extra part and
/// unpacked at once: the engine takes them as they are.
class LightPart extends ExtraPart {
  final List<String> ways;
  LightPart(this.ways, {String? name, String? what})
    : super(
        'light_${ways.join('_')}',
        name ?? 'Лёгкий переводчик',
        what ?? 'Переводит на телефоне, без интернета',
        [for (final w in ways) ...lightFiles[w]!],
      );

  static Future<bool> _has(Directory d, String way) async {
    for (final f in lightFiles[way]!) {
      if (!await File('${d.path}/${lightBare(f)}').exists()) return false;
    }
    return true;
  }

  @override
  Future<void> look(PlatformServices s) async {
    final d = dir = Directory('${(await s.appDir()).path}/parts/light');
    final left = [
      for (final w in ways)
        if (!await _has(d, w)) w,
    ];
    ready = left.isEmpty;
    files = [for (final w in ready ? ways : left) ...lightFiles[w]!];
    notifyListeners();
  }

  @override
  Future<bool> fetch(PlatformServices s) async {
    // Two pairs of languages may need the same files: one after another.
    final before = _turn;
    final mine = Completer<void>();
    _turn = mine.future;
    await before;
    try {
      return await _fetch(s);
    } finally {
      mine.complete();
    }
  }

  static Future<void> _turn = Future.value();
  static final _shared = <String, LightPart>{};

  /// One for all who ask for the same: they see it being got.
  static LightPart of(String from, String to) =>
      _shared['$from-$to'] ??= LightPart(
        lightWays(from, to),
        name:
            '${translateLangs[from] ?? from} → '
            '${(translateLangs[to] ?? to).toLowerCase()}',
      );

  Future<bool> _fetch(PlatformServices s) async {
    if (!await super.fetch(s)) return false;
    final d = dir!;
    try {
      for (final w in ways) {
        if (!await _has(d, w)) await Isolate.run(() => unpackWay(d.path, w));
      }
    } catch (_) {
      await look(s);
      return false;
    }
    await look(s);
    return ready;
  }

  @override
  Future<void> remove(PlatformServices s) async {
    final d = dir;
    if (d != null) {
      for (final w in ways) {
        for (final x in lightFiles[w]!) {
          for (final n in [x.name, lightBare(x), '${lightBare(x)}.part']) {
            final f = File('${d.path}/$n');
            if (await f.exists()) await f.delete();
          }
        }
      }
    }
    await look(s);
  }
}

/// The name of [f] once unpacked: «en-ru.vocab».
@visibleForTesting
String lightBare(VoiceFile f) => f.name.substring(0, f.name.length - 4);

/// Unpacks what came of [way] in [dir]; a file appears only when whole, and
/// the packed ones go when all are there.
@visibleForTesting
Future<void> unpackWay(String dir, String way) async {
  final all = lightFiles[way]!;
  for (final f in all) {
    final part = File('$dir/${lightBare(f)}.part');
    part.writeAsBytesSync(
      ZstdDecoder().decodeBytes(File('$dir/${f.name}').readAsBytesSync()),
    );
    part.renameSync('$dir/${lightBare(f)}');
  }
  for (final f in all) {
    File('$dir/${f.name}').deleteSync();
  }
}

/// What the page answered to [count] texts.
@visibleForTesting
List<String> lightAnswer(String? raw, int count) {
  final x = raw == null ? null : jsonDecode(raw);
  final ok = x is Map ? x['ok'] : null;
  if (ok is List && ok.length == count) return ok.cast<String>();
  throw Exception((x is Map ? x['error'] : null) ?? 'пустой ответ');
}

abstract class LightTranslator {
  /// [texts] by way of [ways] (see [lightWays]), whose files are in [dir].
  Future<List<String>> translate(
    Directory dir,
    List<String> ways,
    List<String> texts,
  );
  Future<void> close();
}

/// The networks of this way got ready while the user still types: the first
/// phrase waits for them seconds, the next ones do not.
Future<void> warmLight(PlatformServices s, String from, String to) async {
  final engine = s.lightTranslator;
  if (engine is! PageLightTranslator) return;
  try {
    final part = LightPart(lightWays(from, to));
    await part.look(s);
    if (part.ready) await engine.translate(part.dir!, part.ways, const ['.']);
  } catch (_) {
    // The phrase itself will say what is wrong.
  }
}

class PageLightTranslator implements LightTranslator {
  static const _channel = MethodChannel('notty/window');
  Future<void> _turn = Future.value();

  @override
  Future<List<String>> translate(
    Directory dir,
    List<String> ways,
    List<String> texts,
  ) {
    final r = _turn.then((_) async {
      if (texts.isEmpty) return const <String>[];
      try {
        return await _ask(dir, ways, texts);
      } on PlatformException {
        // The phone took the page's memory away: once more from nothing.
        return _ask(dir, ways, texts);
      }
    });
    _turn = r.then((_) {}, onError: (_) {});
    return r;
  }

  Future<List<String>> _ask(
    Directory dir,
    List<String> ways,
    List<String> texts,
  ) async {
    try {
      final raw = await _channel
          .invokeMethod<String>('lightAsk', {
            'dir': dir.path,
            'ways': jsonEncode(ways),
            'texts': jsonEncode(texts),
          })
          .timeout(const Duration(minutes: 5));
      return lightAnswer(raw, texts.length);
    } on TimeoutException {
      await close();
      rethrow;
    }
  }

  @override
  Future<void> close() => _channel.invokeMethod<void>('lightClose');
}
