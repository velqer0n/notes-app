import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:llamadart/llamadart.dart';

import '../data/translate_text.dart';
import 'extra_part.dart';
import 'platform_services.dart';
import 'voice_store.dart' show VoiceFile;

/// A language model that translates with an eye to the whole page, right
/// into the language wanted. Slower and hungrier than the light one.
abstract class SmartTranslator {
  /// Answers [prompt] with the model in [file]. [system]: what it is told
  /// beforehand, for the one that was taught so.
  Future<String> answer(
    File file,
    String prompt, {
    String? system,
    int most = 900,
  });

  /// Gives the memory back; it opens again by itself.
  Future<void> close();
}

/// Gemma 4 E2B, Index-Translate 2B and Translate Gemma 4 Sub E2B (all
/// Apache-2.0).
class SmartPart extends ExtraPart {
  SmartPart._()
    : super(
        'smart',
        'Большой переводчик',
        'Прежний умный. Русский, английский, японский и китайский — с любого на любой '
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
  SmartPart._small()
    : super(
        'smart_small',
        'Умный переводчик',
        'С китайского и английского на русский и обратно, японский тоже '
            'понимает. '
            'Сделан именно для перевода: комиксы, рассказы, переписка, '
            'объявления, инструкции. Для телефонов от 4 ГБ. Без интернета',
        const [
          VoiceFile(
            'smart.gguf',
            'https://huggingface.co/IndexTeam/Index-Translate-2B-GGUF/resolve/'
                '3a0eca6ce931d88d00614d427ab3ed8ff0743902/'
                'Index-Translate-2B.Q4_K_M.gguf',
            1312164352,
            '044b313d29342bd3b2c77cbb64023ca0d209bd9b3247763f9d162767ef2d746a',
          ),
        ],
      );
  SmartPart._talk()
    : super(
        'smart_talk',
        'Разговорный переводчик',
        'Лучший для английского. Учился на живой речи и субтитрах: лучше понимает '
            'обороты, шутки и сленг, переводит каждую фразу с оглядкой на '
            'предыдущие. Японский и китайский тоже знает, но китайский лучше '
            'у «Умного». Для телефонов от 6 ГБ. Без интернета',
        const [
          VoiceFile(
            _talkFile,
            'https://huggingface.co/17slever17/translate-gemma-4-sub-e2b-GGUF/'
                'resolve/dc7285667d34af7679d4d6b824d6565e7b69ec84/'
                'translate_gemma4_sub-E2B-Q4_K_XL.gguf',
            3184494816,
            'ade14eaefcd3f70051f87a359b48e284b456d757b3d63ce7c8b397991b5b9d8d',
          ),
        ],
      );
  static const _talkFile = 'talk.gguf';

  /// Whether the model in [file] takes line after line, as it was taught,
  /// and not a numbered page.
  static bool byLines(File file) => file.path.endsWith('/$_talkFile');
  static final talk = SmartPart._talk();
  static final all = [small, talk, instance];
  static final instance = SmartPart._();
  static final small = SmartPart._small();

  /// By what was chosen («small», «talk», «smart»); when that is the light
  /// one now, whichever is here.
  static SmartPart by(Object? choice) => switch (choice) {
    'small' => small,
    'talk' => talk,
    'smart' => instance,
    _ => all.firstWhere((p) => p.ready, orElse: () => small),
  };

  /// The file of the one chosen, looked for.
  static Future<File> fileFor(PlatformServices s, Object? choice) async {
    for (final p in all) {
      await p.look(s);
    }
    return by(choice).file;
  }

  File get file => File('${dir!.path}/${files.single.name}');
}

/// Whether this phone's processor can run it at all.
bool get smartRuns =>
    Platform.isAndroid &&
    (Abi.current() == Abi.androidArm64 || Abi.current() == Abi.androidX64);

class LlamaTranslator implements SmartTranslator {
  LlamaEngine? _engine;
  String _open = '';
  Future<void> _turn = Future.value();
  Timer? _idle;

  @override
  Future<String> answer(
    File file,
    String prompt, {
    String? system,
    int most = 900,
  }) => _inTurn(() async {
    _idle?.cancel();
    if (_open != file.path) await _end();
    _open = file.path;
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
            [
              if (system != null)
                LlamaChatMessage.fromText(
                  role: LlamaChatRole.system,
                  text: system,
                ),
              LlamaChatMessage.fromText(role: LlamaChatRole.user, text: prompt),
            ],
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
  if (SmartPart.byLines(file)) {
    final system = talkSystem(lines, from, to, comic: comic, names: names);
    for (final (i, l) in lines.indexed) {
      if (stop?.call() ?? false) break;
      final said = await engine.answer(
        file,
        talkPrompt(lines, out, i),
        system: system,
        most: 60 + l.length * 2,
      );
      out.add(talkAnswer(said));
    }
    return [...out, for (var i = out.length; i < lines.length; i++) null];
  }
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
