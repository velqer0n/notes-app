import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/drawn_net.dart';
import '../../data/translate_text.dart' show translateLangs;
import '../../services/background_work.dart';
import '../../services/extra_part.dart';
import '../../services/light_translator.dart';
import '../../services/smart_translator.dart';
import '../../services/platform_services.dart';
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
  /// Every way between two languages, those into Russian first. Without
  /// English at either end it takes two steps: «zh → en → ru».
  static final _light = [
    for (final to in translateLangs.keys)
      for (final from in translateLangs.keys)
        if (from != to)
          LightPart(
            lightWays(from, to),
            name:
                '${translateLangs[from]} → ${translateLangs[to]!.toLowerCase()}',
            what: from == 'en' || to == 'en' ? 'Напрямую' : 'Через английский',
          ),
  ];

  static String? _came(WorkTask? t) =>
      t == null || !t.running || t.line.isEmpty ? null : t.line;

  /// How far it has come; a tap stops it.
  Widget _ring(WorkTask? t) => IconButton(
    tooltip: 'Остановить',
    onPressed: t == null || !t.running || t.stopping
        ? null
        : () => BackgroundWork.instance.stop(t),
    icon: Stack(
      alignment: Alignment.center,
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            value: t?.running == true ? t!.progress : null,
          ),
        ),
        if (t?.running == true) const Icon(Icons.stop, size: 14),
      ],
    ),
  );

  /// All it takes to translate comics into Russian, one after another.
  static final _comics = <ExtraPart>[
    ExtraPart.pages,
    for (final p in _light)
      if (p.ways.last == 'en-ru') p,
  ];

  /// Without counting twice what two languages share.
  int get _comicsLeft {
    final seen = <String>{};
    return [
      for (final p in _comics)
        if (!p.ready)
          for (final f in p.files)
            if (seen.add(f.name)) f.size,
    ].fold(0, (a, b) => a + b);
  }

  bool _getting = false;

  /// Ticks: a language that is not needed takes no room.
  Future<List<ExtraPart>?> _choose() {
    final smart = context.services.smartTranslator == null
        ? null
        : SmartPart.small;
    final all = [
      for (final p in [..._comics, ?smart])
        if (!p.ready) p,
    ];
    final on = {
      for (final p in all)
        if (p != smart) p,
    };
    return showModalBottomSheet<List<ExtraPart>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          final seen = <String>{};
          final size = [
            for (final p in on)
              for (final f in p.files)
                if (seen.add(f.name)) f.size,
          ].fold(0, (a, b) => a + b);
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ListTile(title: Text('Что скачать для комиксов')),
                for (final p in all)
                  CheckboxListTile(
                    key: Key('comicsPart_${p.name}'),
                    value: on.contains(p),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(p.name),
                    subtitle: Text(
                      p == smart
                          ? '${formatSize(p.size)} · точнее, но медленнее; '
                                'один файл сразу на все языки'
                          : formatSize(p.size),
                    ),
                    onChanged: (x) => set(() => x! ? on.add(p) : on.remove(p)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: FilledButton(
                    key: const Key('comicsPartsGet'),
                    onPressed: on.isEmpty
                        ? null
                        : () => Navigator.pop(c, [
                            for (final p in all)
                              if (on.contains(p)) p,
                          ]),
                    child: Text('Скачать · ${formatSize(size)}'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _getComics() async {
    if (_getting) return;
    final s = context.services;
    final want = await _choose();
    if (want == null || !mounted) return;
    setState(() => _getting = true);
    for (final p in want) {
      await p.look(s);
      if (!p.ready && !await p.install(s)) break;
    }
    _getting = false;
    if (mounted) await _look();
  }

  Widget _comicsLine() {
    final left = _comicsLeft;
    return ListTile(
      key: const Key('part_comics'),
      leading: Icon(
        left == 0 ? Icons.check_circle_outline : Icons.download_for_offline,
        color: context.accent,
      ),
      title: const Text('Всё для перевода комиксов'),
      subtitle: Text(
        left == 0
            ? 'Есть всё: чтение страниц и перевод на русский. Интернет не нужен'
            : 'Чтение страниц и перевод на русский с английского, японского '
                  'и китайского. Осталось ${formatSize(left)}, потом работает '
                  'без интернета',
      ),
      isThreeLine: true,
      trailing: left == 0
          ? null
          : _getting
          ? _ring(_comics.where((p) => p.loading).firstOrNull?.task)
          : IconButton(
              key: const Key('partGet_comics'),
              tooltip: 'Выбрать и скачать',
              icon: const Icon(Icons.download),
              onPressed: _getComics,
            ),
    );
  }

  /// The step that only this language needs: the second one serves others.
  static LightPart _own(LightPart p) => LightPart([p.ways.first]);

  Widget _lightLine(LightPart p, PlatformServices s) {
    final [from, to] = p.ways.length == 1
        ? p.ways.single.split('-')
        : [p.ways.first.split('-').first, p.ways.last.split('-').last];
    final all = p.ways
        .expand((w) => lightFiles[w]!)
        .fold(0, (a, f) => a + f.size);
    final left = p.size;
    final busy = _light.any(
      (x) => x != p && x.loading && x.ways.any(p.ways.contains),
    );
    return ListTile(
      key: Key('part_light_$from-$to'),
      contentPadding: const EdgeInsets.only(left: 32, right: 16),
      title: Text(p.name),
      subtitle: Text(
        '${p.ready
            ? 'На телефоне · ${formatSize(all)}'
            : p.loading
            ? 'Скачивается · ${_came(p.task) ?? formatSize(left)}'
            : left < all
            ? 'Докачать ${formatSize(left)}'
            : 'Скачать ${formatSize(all)}'} · ${p.what.toLowerCase()}',
      ),
      trailing: p.loading || busy
          ? _ring(p.task)
          : p.ready
          ? IconButton(
              key: Key('partDrop_light_$from-$to'),
              tooltip: 'Удалить',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final own = _own(p);
                if (!await confirm(
                  context,
                  'Удалить «${p.name}»?',
                  message:
                      '${from == 'en' ? 'Переводить на этот язык с других тоже '
                                'станет нечем' : 'Переводить с этого языка на '
                                'другие тоже станет нечем'}. '
                      'Освободится ${formatSize(lightFiles[own.ways.single]!.fold(0, (a, f) => a + f.size))}, '
                      'скачать можно снова.',
                  ok: 'УДАЛИТЬ',
                  danger: true,
                )) {
                  return;
                }
                await own.look(s);
                await own.remove(s);
                await _look();
              },
            )
          : IconButton(
              key: Key('partGet_light_$from-$to'),
              tooltip: 'Скачать',
              icon: const Icon(Icons.download),
              onPressed: () async {
                await p.install(s);
                if (mounted) await _look();
              },
            ),
    );
  }

  late final _all = Listenable.merge([
    VoiceStore.instance,
    ...SpeechStore.all,
    DrawnStore.instance,
    AgePart.instance,
    ExtraPart.cut,
    ExtraPart.text,
    ExtraPart.pages,
    SmartPart.instance,
    SmartPart.small,
    BackgroundWork.instance,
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
    for (final x in SpeechStore.all) {
      await x.look(s);
    }
    await DrawnStore.instance.look(s);
    await AgePart.instance.look(s);
    await ExtraPart.cut.look(s);
    await ExtraPart.text.look(s);
    await ExtraPart.pages.look(s);
    await SmartPart.instance.look(s);
    await SmartPart.small.look(s);
    for (final p in _light) {
      if (!p.loading) await p.look(s);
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
    WorkTask? task,
  }) => ListTile(
    key: Key('part_$id'),
    leading: Icon(icon, color: here ? context.accent : NColors.textDim),
    title: Text(name),
    subtitle: Text(
      '${here
          ? 'На телефоне · ${formatSize(size)}'
          : loading
          ? 'Скачивается · ${_came(task) ?? formatSize(size)}'
          : 'Не скачано · ${formatSize(size)}'}\n$what',
    ),
    isThreeLine: true,
    trailing: loading
        ? _ring(task)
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
          final voices = VoiceStore.instance;
          final drawn = DrawnStore.instance;
          Widget extra(ExtraPart p, IconData icon) => _part(
            p.id,
            icon,
            p.name,
            p.what,
            here: p.ready,
            loading: p.loading,
            task: p.task,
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
          Widget speech(SpeechStore x, String what) => _part(
            'speech${x.kind.isEmpty ? '' : '_${x.kind}'}',
            Icons.hearing,
            x.title,
            what,
            here: x.ready,
            loading: x.loading,
            task: x.task,
            size: x.bytes,
            get: () => x.install(s),
            drop: () => x.remove(s),
            kept: 'Записи и тексты останутся. ',
          );
          Widget head(String t, [String what = '']) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t,
                  style: TextStyle(
                    color: context.accent,
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
                if (what.isNotEmpty)
                  Text(
                    what,
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
              ],
            ),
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
              head('Перевод'),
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
                  'Русский, английский, японский, китайский. Готово: '
                  '${_light.where((p) => p.ready).length} из ${_light.length}. '
                  'Нужное скачивается само при первом переводе',
                ),
                children: [for (final p in _light) _lightLine(p, s)],
              ),
              if (s.smartTranslator != null) ...[
                extra(SmartPart.small, Icons.psychology_outlined),
                extra(SmartPart.instance, Icons.psychology_outlined),
              ],
              _comicsLine(),
              extra(ExtraPart.pages, Icons.auto_stories_outlined),
              head(
                'Речь в текст',
                'Запись голосом, звук и видео. Качайте только свои языки',
              ),
              speech(
                SpeechStore.instance,
                'Диктовка в заметку и перевод голосом',
              ),
              speech(
                SpeechStore.english,
                'Перевод голосом и записи на английском. Модель Parakeet '
                '(NVIDIA, CC BY 4.0)',
              ),
              speech(
                SpeechStore.others,
                'Один файл на оба языка. Модель SenseVoice (FunAudioLLM, '
                'Alibaba)',
              ),
              head('Чтение вслух'),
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
              head('Фото и картинки'),
              extra(ExtraPart.text, Icons.document_scanner_outlined),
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
            ],
          );
        },
      ),
    );
  }
}
