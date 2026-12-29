import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/drawn_net.dart';
import '../../data/translate_text.dart' show translateLangs;
import '../../services/extra_part.dart';
import '../../services/light_translator.dart';
import '../../services/smart_translator.dart';
import '../../services/speech_store.dart';
import '../../services/voice_store.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../story/voices_screen.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import '../../services/age_net.dart';

/// «Дополнительные части»: heavy things that are not in the app itself —
/// each is got and removed here.
class PartsScreen extends StatefulWidget {
  const PartsScreen({super.key});

  @override
  State<PartsScreen> createState() => _PartsScreenState();
}

class _PartsScreenState extends State<PartsScreen> {
  static final _light = [
    for (final w in lightFiles.keys)
      LightPart(
        [w],
        name: 'Переводчик: ${_way(w)}',
        what: 'Переводит на телефоне, без интернета',
      ),
  ];
  static String _way(String w) {
    final [a, b] = w.split('-');
    return '${translateLangs[a]} → ${translateLangs[b]!.toLowerCase()}';
  }

  late final _all = Listenable.merge([
    VoiceStore.instance,
    SpeechStore.instance,
    DrawnStore.instance,
    AgePart.instance,
    ExtraPart.cut,
    ExtraPart.text,
    ExtraPart.pages,
    SmartPart.instance,
    ..._light,
  ]);
  bool _asked = false;
  int _voices = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_look());
  }

  Future<void> _look() async {
    final s = context.services;
    await VoiceStore.instance.look(s);
    await SpeechStore.instance.look(s);
    await DrawnStore.instance.look(s);
    await AgePart.instance.look(s);
    await ExtraPart.cut.look(s);
    await ExtraPart.text.look(s);
    await ExtraPart.pages.look(s);
    await SmartPart.instance.look(s);
    for (final p in _light) {
      await p.look(s);
    }
    final n = await VoiceStore.instance.size();
    if (mounted) setState(() => _voices = n);
  }

  Widget _part(
    String id,
    IconData icon,
    String name,
    String what, {
    required bool here,
    required bool loading,
    required int size,
    required Future<Object?> Function() get,
    required Future<void> Function() drop,
    String kept = '',
  }) => ListTile(
    key: Key('part_$id'),
    leading: Icon(icon, color: here ? context.accent : NColors.textDim),
    title: Text(name),
    subtitle: Text(
      '${here
          ? 'На телефоне'
          : loading
          ? 'Скачивается'
          : 'Не скачано'} · '
      '${formatSize(size)}\n$what',
    ),
    isThreeLine: true,
    trailing: loading
        ? const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : here
        ? IconButton(
            key: Key('partDrop_$id'),
            tooltip: 'Удалить',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              if (await confirm(
                context,
                'Удалить «$name»?',
                message:
                    'Освободится ${formatSize(size)}. $kept'
                    'Скачать можно снова.',
                ok: 'УДАЛИТЬ',
                danger: true,
              )) {
                await drop();
              }
            },
          )
        : IconButton(
            key: Key('partGet_$id'),
            tooltip: 'Скачать',
            icon: const Icon(Icons.download),
            onPressed: () => unawaited(get()),
          ),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.services;
    return Scaffold(
      appBar: AppBar(title: const Text('Дополнительные части')),
      body: ListenableBuilder(
        listenable: _all,
        builder: (context, _) {
          final voices = VoiceStore.instance, speech = SpeechStore.instance;
          final drawn = DrawnStore.instance;
          Widget extra(ExtraPart p, IconData icon) => _part(
            p.id,
            icon,
            p.name,
            p.what,
            here: p.ready,
            loading: p.loading,
            size: p.size,
            get: () => p.install(s),
            drop: () => p.remove(s),
          );
          Widget who({required bool fine}) => _part(
            fine ? 'whoFine' : 'who',
            fine ? Icons.person_search : Icons.face_retouching_natural,
            'Узнавание персонажей · ${fine ? 'точное' : 'лёгкое'}',
            fine
                ? 'Реже ошибается, когда лицо закрыто или картинка мелкая, '
                      'но смотрит фото примерно втрое дольше'
                : 'Аниме, манга, комиксы в «Кто на фото»',
            here: drawn.ready && drawn.fine == fine,
            loading: drawn.loading,
            size: DrawnStore.sizeOf(fine: fine),
            get: () => drawn.install(s, fine: fine),
            drop: () => drawn.remove(s),
            kept: 'Отметки и альбомы останутся. ',
          );
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Text(
                  'Тяжёлое, что нужно не всем. Скачивается один раз и дальше '
                  'работает без интернета, ничего никуда не отправляя. '
                  'Заметки и файлы от этого не зависят.',
                  style: TextStyle(color: NColors.textDim),
                ),
              ),
              extra(ExtraPart.text, Icons.document_scanner_outlined),
              extra(ExtraPart.pages, Icons.auto_stories_outlined),
              extra(ExtraPart.cut, Icons.content_cut),
              extra(AgePart.instance, Icons.eighteen_up_rating_outlined),
              who(fine: false),
              who(fine: true),
              Padding(
                padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
                child: Text(
                  'Из двух хранится одно. После замены рисунки надо '
                  'просмотреть заново, отметки сохраняются',
                  style: TextStyle(color: NColors.textDim, fontSize: 12),
                ),
              ),
              _part(
                'speech',
                Icons.hearing,
                'Голос в текст',
                'Речь с диктофона, из звука и видео становится текстом. '
                    'Русский язык',
                here: speech.ready,
                loading: speech.loading,
                size: SpeechStore.bytes,
                get: () => speech.install(s),
                drop: () => speech.remove(s),
                kept: 'Записи и тексты останутся. ',
              ),
              if (s.smartTranslator != null)
                extra(SmartPart.instance, Icons.psychology_outlined),
              ExpansionTile(
                key: const Key('part_light'),
                leading: Icon(
                  Icons.translate,
                  color: _light.any((p) => p.ready)
                      ? context.accent
                      : NColors.textDim,
                ),
                title: const Text('Лёгкий переводчик'),
                subtitle: Text(
                  'Языков на телефоне: '
                  '${_light.where((p) => p.ready).length} из ${_light.length}. '
                  'Нужные скачиваются сами при первом переводе',
                ),
                children: [for (final p in _light) extra(p, Icons.translate)],
              ),
              ListTile(
                key: const Key('part_voices'),
                leading: Icon(
                  Icons.record_voice_over_outlined,
                  color: voices.ready ? context.accent : NColors.textDim,
                ),
                title: const Text('Голоса для чтения вслух'),
                subtitle: Text(
                  voices.ready
                      ? 'На телефоне: ${voices.have.length} · '
                            '${formatSize(_voices)}'
                      : 'Не скачано · ${formatSize(VoiceStore.baseSize)} на все '
                            'и по 0,3 МБ на голос',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(builder: (_) => const VoicesScreen()),
                  );
                  if (mounted) await _look();
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
