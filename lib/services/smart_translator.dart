import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:llamadart/llamadart.dart';

import '../data/translate_text.dart';
import 'extra_part.dart';
import 'voice_store.dart' show VoiceFile;

/// A language model that translates with an eye to the whole page, right
/// into the language wanted. Slower and hungrier than the light one.
abstract class SmartTranslator {
  /// Answers [prompt] with the model in [file].
  Future<String> answer(File file, String prompt, {int most = 900});

  /// Gives the memory back; it opens again by itself.
  Future<void> close();
}

/// Gemma 4 E2B (Apache-2.0).
class SmartPart extends ExtraPart {
  SmartPart._()
    : super(
        'smart',
        'Умный переводчик',
        'Русский, английский, японский и китайский — с любого на любой '
            'сразу, без английского посередине. '
            'Понимает разговор целиком и переводит живее лёгкого. Работает '
            'заметно дольше и просит много памяти: для телефонов от 6 ГБ. '
            'Без интернета',
        const [
          VoiceFile(
            'smart.gguf',
            'https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/'
                '0314792d7f1f7e229411f620751375812bb9faf2/'
                'gemma-4-E2B-it-Q4_K_M.gguf',
            3106738272,
            '740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8',
          ),
        ],
      );
  static final instance = SmartPart._();

  File get file => File('${dir!.path}/${files.single.name}');
}

/// Whether this phone's processor can run it at all.
bool get smartRuns =>
    Platform.isAndroid &&
    (Abi.current() == Abi.androidArm64 || Abi.current() == Abi.androidX64);

class LlamaTranslator implements SmartTranslator {
  LlamaEngine? _engine;
  Future<void> _turn = Future.value();
  Timer? _idle;

  @override
  Future<String> answer(
    File file,
    String prompt, {
    int most = 900,
  }) => _inTurn(() async {
    _idle?.cancel();
    try {
      final e = _engine ??= await LlamaEngine.load(
        LlamaModel(ModelSource.path(file.path)),
        params: const ModelParams(
          contextSize: 3072,
          device: ComputeDevice.cpu,
          gpuLayers: 0,
        ),
      );
      return await e
          .create(
            [LlamaChatMessage.fromText(role: LlamaChatRole.user, text: prompt)],
            params: GenerationParams(maxTokens: most, temp: 0),
            enableThinking: false,
          )
          .text();
    } catch (_) {
      // Broken inside once, it is not to be trusted.
      await _end();
      rethrow;
    } finally {
      _idle = Timer(const Duration(minutes: 1), close);
    }
  });

  Future<T> _inTurn<T>(Future<T> Function() what) {
    final r = _turn.then((_) => what());
    _turn = r.then((_) {}, onError: (_) {});
    return r;
  }

  Future<void> _end() async {
    final e = _engine;
    _engine = null;
    await e?.dispose();
  }

  @override
  Future<void> close() {
    _idle?.cancel();
    return _inTurn(_end);
  }
}

/// [lines] from one language into another by [engine]. A line it left out
/// is asked for once more by itself; null: it would not say it.
Future<List<String?>> smartLines(
  SmartTranslator engine,
  File file,
  List<String> lines, {
  required String from,
  required String to,
  bool comic = false,
  List<(String, String)> names = const [],
  bool Function()? stop,
}) async {
  final out = <String?>[];
  for (final part in smartPieces(lines)) {
    if (stop?.call() ?? false) break;
    Future<List<String?>> ask(List<String> l) async => smartAnswer(
      await engine.answer(
        file,
        smartPrompt(l, from, to, comic: comic, names: names),
      ),
      l.length,
    );
    final r = await ask(part);
    for (final (i, x) in r.indexed) {
      if (x != null || part.length == 1) continue;
      if (stop?.call() ?? false) break;
      r[i] = (await ask([part[i]])).single;
    }
    out.addAll(r);
  }
  return [...out, for (var i = out.length; i < lines.length; i++) null];
}

/// How much memory the phone has and how much of it is free, in bytes;
/// null where nobody says.
@visibleForTesting
({int all, int free})? Function() readMemory = _meminfo;
({int all, int free})? phoneMemory() => readMemory();

({int all, int free})? _meminfo() {
  try {
    final l = File('/proc/meminfo').readAsLinesSync();
    int of(String k) =>
        int.parse(
          RegExp(r'\d+').firstMatch(l.firstWhere((x) => x.startsWith(k)))![0]!,
        ) *
        1024;
    return (all: of('MemTotal:'), free: of('MemAvailable:'));
  } catch (_) {
    return null;
  }
}
