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
  /// beforehand, for the one that was taught so. [plain]: goes on with the
  /// words as they are, not as one side of a talk.
  Future<String> answer(
    File file,
    String prompt, {
    String? system,
    bool plain = false,
    int most = 900,
  });

  /// Gives the memory back; it opens again by itself.
  Future<void> close();
}

/// Gemma 4 E2B, Index-Translate 2B and Translate Gemma 4 Sub E2B (all
/// Apache-2.0); Yandex-8B-WMT26 (the licence of YandexGPT-5-Lite-8B).
class SmartPart extends ExtraPart {
  /// The phone it is for, by its memory as shops say it, in GB.
  final int phone;

  /// How much of it is to be free when it starts, in bytes.
  final int free;

  /// Whether a phone with [all] bytes can be expected to run it: the system
  /// says less than the shop.
  bool fits(int all) => all >= phone * 0.8 * (1 << 30);
  SmartPart._()
    : phone = 6,
      free = 3 << 29,
      super(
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
    : phone = 4,
      free = 3 << 29,
      super(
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
    : phone = 6,
      free = 3 << 29,
      super(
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

  SmartPart._yandex()
    : phone = 12,
      free = 5 << 30,
      super(
        'smart_yandex',
        'Переводчик Яндекса',
        'Самый точный с английского на русский, но и самый тяжёлый: нужен '
            'телефон от 12 ГБ памяти. На меньшем будет работать очень '
            'медленно или закроется. С других языков не умеет, для них '
            'выберите другой. Без интернета',
        const [
          VoiceFile(
            _yandexFile,
            'https://huggingface.co/AlbedoExit/Yandex-8B-WMT26-Q4_K_M-GGUF/'
                'resolve/10846293e5340ee1d5560baa05257a110e2aee6d/'
                'yandex-8b-wmt26-q4_k_m.gguf',
            4920740672,
            '3403f30206f7f3dc3219f9ae7562f054ee9735e13caeb13ae2aca14a5f7b3a87',
          ),
        ],
      );
  static const _yandexFile = 'yandex.gguf';

  /// Whether the model in [file] takes bare text and only from English into
  /// Russian.
  static bool bare(File file) => file.path.endsWith('/$_yandexFile');

  static final talk = SmartPart._talk();
  static final yandex = SmartPart._yandex();
  static final all = [small, talk, yandex, instance];

  /// Those to choose from: the former big one only where it is already.
  static List<SmartPart> get offered => [
    for (final p in all)
      if (p != instance || p.ready || p.loading) p,
  ];

  /// What it is called in the settings.
  String get choice => switch (id) {
    'smart_small' => 'small',
    'smart_talk' => 'talk',
    'smart_yandex' => 'yandex',
    _ => 'smart',
  };
  static final instance = SmartPart._();
  static final small = SmartPart._small();

  /// By what was chosen («small», «talk», «yandex», «smart»); when that is the light
  /// one now, whichever is here.
  static SmartPart by(Object? choice) => switch (choice) {
    'small' => small,
    'talk' => talk,
    'yandex' => yandex,
    'smart' when instance.ready => instance,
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
    bool plain = false,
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
      final params = GenerationParams(maxTokens: most, temp: 0);
      if (plain) return await e.generate(prompt, params: params).join();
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
            params: params,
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
  if (SmartPart.bare(file)) {
    // Of other languages it makes things up.
    if (from != 'en' || to != 'ru') return [for (final _ in lines) null];
    for (final part in smartPieces([
      for (final l in lines) l.replaceAll('\n', ' '),
    ])) {
      if (stop?.call() ?? false) break;
      Future<List<String>> ask(List<String> l) async => [
        for (final x in (await engine.answer(
          file,
          yandexPrompt(l),
          plain: true,
        )).trim().split(RegExp(r'\s*\n\s*')))
          x.trim(),
      ];
      final whole = await ask(part);
      if (whole.length == part.length && !whole.contains('')) {
        out.addAll(whole);
        continue;
      }
      // Two were said as one: then each by itself.
      for (final l in part) {
        if (stop?.call() ?? false) break;
        final x = (await ask([l])).join(' ').trim();
        out.add(x.isEmpty ? null : x);
      }
    }
    return [...out, for (var i = out.length; i < lines.length; i++) null];
  }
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
