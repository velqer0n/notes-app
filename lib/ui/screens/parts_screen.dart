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
import '../smart_choice.dart';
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

  Widget _comicsLine() => Padding(
    key: const Key('part_comics'),
    padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
    child: Row(
      children: [
        Icon(Icons.auto_awesome_outlined, color: context.accent),
        const SizedBox(width: 14),
        const Expanded(
          child: Text(
            'Всё для перевода комиксов',
            style: TextStyle(fontSize: 15),
          ),
        ),
        _getting
            ? _ring(_comics.where((p) => p.loading).firstOrNull?.task)
            : _getButton('comics', _comicsLeft, _getComics),
      ],
    ),
  );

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
    ...SmartPart.all,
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
    for (final p in SmartPart.all) {
      await p.look(s);
    }
    for (final p in _light) {
      if (!p.loading) await p.look(s);
    }
    final n = await VoiceStore.instance.size();
    final free = await s.freeSpace();
    if (mounted) {
      setState(() {
        _voices = n;
        _free = free;
      });
    }
  }

  /// One thing to get: short until it is tapped. [more]: what else can be
  /// done with it, seen when it is open.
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
    String note = '',
    Widget? more,
    WorkTask? task,
  }) {
    final open = _open.contains(id);
    return InkWell(
      key: Key('part_$id'),
      onTap: () => setState(() => open ? _open.remove(id) : _open.add(id)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(icon, color: here ? context.accent : NColors.textDim),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: const TextStyle(fontSize: 15)),
                  if (loading)
                    Text(
                      'Скачивается · ${_came(task) ?? formatSize(size)}',
                      style: TextStyle(color: context.accent, fontSize: 13),
                    ),
                  if (note.isNotEmpty)
                    Text(
                      note,
                      style: TextStyle(color: context.accent, fontSize: 13),
                    ),
                  Text(
                    what,
                    maxLines: open ? null : 1,
                    overflow: open ? null : TextOverflow.ellipsis,
                    style: TextStyle(color: NColors.textDim, fontSize: 13),
                  ),
                  if (open) ?more,
                ],
              ),
            ),
            const SizedBox(width: 4),
            if (loading)
              _ring(task)
            else if (here) ...[
              Text(
                formatSize(size),
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
              IconButton(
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
                    if (mounted) await _look();
                  }
                },
              ),
            ] else
              _getButton(id, size, () => unawaited(get())),
          ],
        ),
      ),
    );
  }

  Widget _getButton(String id, int size, VoidCallback? get) => TextButton.icon(
    key: Key('partGet_$id'),
    icon: const Icon(Icons.download, size: 20),
    label: Text(formatSize(size)),
    onPressed: get,
  );

  /// What the smart one costs this phone, and a way to choose it.
  Widget _smart(SmartPart p, PlatformServices s) {
    final m = phoneMemory();
    final chosen = smartOn(context) && smartPart(context) == p;
    return _part(
      p.id,
      Icons.psychology_outlined,
      p.name,
      p.what,
      note: chosen
          ? 'Переводит сейчас'
          : m != null && !p.fits(m.all)
          ? 'Тяжёл для этого телефона: нужно от ${p.phone} ГБ памяти'
          : '',
      here: p.ready,
      loading: p.loading,
      task: p.task,
      size: p.size,
      get: () => p.install(s),
      drop: () => p.remove(s),
      more: chosen || !p.ready
          ? null
          : TextButton(
              key: Key('partUse_${p.id}'),
              onPressed: () async {
                await chooseTranslator(context, p);
                if (mounted) setState(() {});
              },
              child: const Text('Переводить им'),
            ),
    );
  }

  /// Rows whose whole description is shown, and groups that are open; the
  /// groups stay so while the app runs.
  final _open = <String>{};
  static final _groups = <String>{};
  _Show _show = _Show.all;
  int? _free;

  /// The files of the light translator that are here, each once.
  int get _lightHere {
    final ways = {
      for (final p in _light)
        if (p.ready) ...p.ways,
    };
    return [
      for (final w in ways)
        for (final f in lightFiles[w]!) f.size,
    ].fold(0, (a, b) => a + b);
  }

  /// A group: shut, it says how much of it is here.
  Widget _group(String id, IconData icon, String title, List<_Row> rows) {
    final seen = [
      for (final r in rows)
        if (switch (_show) {
          _Show.all => true,
          _Show.here => r.here,
          _Show.coming => r.loading,
        })
          r,
    ];
    if (seen.isEmpty) return const SizedBox.shrink();
    final open = _show != _Show.all || _groups.contains(id);
    final here = rows.where((r) => r.here);
    final size = here.fold(0, (a, r) => a + r.size);
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: NColors.panel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              key: Key('partsGroup_$id'),
              leading: Icon(icon, color: context.accent),
              title: Text(title),
              subtitle: Text(
                [
                  here.isEmpty
                      ? 'ничего не скачано'
                      : 'есть ${here.length} из ${rows.length} · '
                            '${formatSize(size)}',
                  if (rows.any((r) => r.loading)) 'скачивается',
                ].join(' · '),
              ),
              trailing: _show != _Show.all
                  ? null
                  : Icon(open ? Icons.expand_less : Icons.expand_more),
              onTap: _show != _Show.all
                  ? null
                  : () => setState(
                      () => open ? _groups.remove(id) : _groups.add(id),
                    ),
            ),
            if (open) ...[
              for (final r in seen) r.view,
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }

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
          _Row extra(ExtraPart p, IconData icon) => (
            here: p.ready,
            loading: p.loading,
            size: p.size,
            view: p is SmartPart
                ? _smart(p, s)
                : _part(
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
                  ),
          );
          _Row who({required bool fine}) {
            final here = drawn.ready && drawn.fine == fine;
            final size = DrawnStore.sizeOf(fine: fine);
            return (
              here: here,
              loading: drawn.loading,
              size: size,
              view: _part(
                fine ? 'whoFine' : 'who',
                fine ? Icons.person_search : Icons.face_retouching_natural,
                'Кто на фото · ${fine ? 'точное' : 'лёгкое'}',
                '${fine ? 'Реже ошибается, когда лицо закрыто или картинка '
                              'мелкая, но смотрит фото примерно втрое дольше' : 'Узнаёт персонажей аниме, манги и комиксов'}. '
                    'Из двух хранится одно. После замены рисунки надо '
                    'просмотреть заново, отметки сохраняются',
                here: here,
                loading: drawn.loading,
                size: size,
                get: () => drawn.install(s, fine: fine),
                drop: () => drawn.remove(s),
                kept: 'Отметки и альбомы останутся. ',
              ),
            );
          }

          _Row speech(SpeechStore x, String what) => (
            here: x.ready,
            loading: x.loading,
            size: x.bytes,
            view: _part(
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
            ),
          );
          final _Row light = (
            here: _light.any((p) => p.ready),
            loading: _light.any((p) => p.loading),
            size: _lightHere,
            view: ExpansionTile(
              key: const Key('part_light'),
              shape: const Border(),
              leading: Icon(
                Icons.translate,
                color: _light.any((p) => p.ready)
                    ? context.accent
                    : NColors.textDim,
              ),
              title: const Text(
                'Лёгкий переводчик',
                style: TextStyle(fontSize: 15),
              ),
              subtitle: Text(
                '${_light.where((p) => p.ready).length} из ${_light.length} '
                'направлений. Нужное скачивается само при первом переводе',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
              children: [for (final p in _light) _lightLine(p, s)],
            ),
          );
          final _Row aloud = (
            here: voices.ready,
            loading: false,
            size: _voices,
            view: ListTile(
              key: const Key('part_voices'),
              leading: Icon(
                Icons.record_voice_over_outlined,
                color: voices.ready ? context.accent : NColors.textDim,
              ),
              title: const Text(
                'Голоса для чтения вслух',
                style: TextStyle(fontSize: 15),
              ),
              subtitle: Text(
                voices.ready
                    ? 'На телефоне: ${voices.have.length} · '
                          '${formatSize(_voices)}'
                    : 'Не скачано · ${formatSize(VoiceStore.baseSize)} на все '
                          'и по 0,3 МБ на голос',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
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
          );
          final translate = [
            light,
            if (s.smartTranslator != null)
              for (final p in SmartPart.offered)
                extra(p, Icons.psychology_outlined),
            extra(ExtraPart.pages, Icons.auto_stories_outlined),
          ];
          final hear = [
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
          ];
          final photos = [
            extra(ExtraPart.text, Icons.document_scanner_outlined),
            extra(ExtraPart.cut, Icons.content_cut),
            extra(AgePart.instance, Icons.eighteen_up_rating_outlined),
            who(fine: false),
            who(fine: true),
          ];
          final all = [...translate, ...hear, aloud, ...photos];
          final here = all.where((r) => r.here);
          final coming = all.where((r) => r.loading).length;
          final show = _show == _Show.coming && coming == 0 ? _Show.all : _show;
          _show = show;
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(
                  'Занимают ${formatSize(here.fold(0, (a, r) => a + r.size))}'
                  '${_free == null ? '' : ' · свободно ${formatSize(_free!)}'}',
                  key: const Key('partsRoom'),
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Скачивается один раз, дальше работает без интернета. '
                  'Заметки от этого не зависят.',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final (x, name) in [
                      (_Show.all, 'Все'),
                      (_Show.here, 'Скачано · ${here.length}'),
                      if (coming > 0) (_Show.coming, 'Скачивается · $coming'),
                    ])
                      ChoiceChip(
                        key: Key('partsShow_${x.name}'),
                        showCheckmark: false,
                        label: Text(name),
                        selected: show == x,
                        onSelected: (_) => setState(() => _show = x),
                      ),
                  ],
                ),
              ),
              if (show == _Show.all && _comicsLeft > 0) _comicsLine(),
              if (show == _Show.here && here.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Пока ничего', textAlign: TextAlign.center),
                ),
              _group('translate', Icons.translate, 'Перевод', translate),
              _group('hear', Icons.mic_none, 'Речь в текст', hear),
              _group('aloud', Icons.volume_up_outlined, 'Чтение вслух', [
                aloud,
              ]),
              _group('photos', Icons.image_outlined, 'Фото и картинки', photos),
            ],
          );
        },
      ),
    );
  }
}

enum _Show { all, here, coming }

/// A line of the list and what the group and the filter ask about it.
typedef _Row = ({bool here, bool loading, int size, Widget view});
