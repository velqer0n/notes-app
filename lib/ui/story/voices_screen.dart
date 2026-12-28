import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../../services/background_work.dart';
import '../../services/read_aloud.dart';
import '../../services/voice_store.dart';
import '../../data/speech.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'words_screen.dart';

/// Plays the short sample of a voice; it is in the app, so a voice can be
/// heard before it is got.
Future<void> playSample(BuildContext context, String voice) async {
  final services = context.services;
  final b = await rootBundle.load('assets/say/$voice.mp3');
  final d = Directory('${(await services.tempDir()).path}_say');
  await d.create(recursive: true);
  final f = File('${d.path}/$voice.mp3');
  await f.writeAsBytes(b.buffer.asUint8List(b.offsetInBytes, b.lengthInBytes));
  await ReadAloud.instance.pause();
  await ReadAloud.instance.playFile(f.path);
}

/// The voices: hear, get, take away; and how the reading goes.
class VoicesScreen extends StatefulWidget {
  const VoicesScreen({super.key});

  @override
  State<VoicesScreen> createState() => _VoicesScreenState();
}

class _VoicesScreenState extends State<VoicesScreen> {
  final _store = VoiceStore.instance;
  late final Set<String> _want = {for (final v in VoiceStore.voices) v.id};
  int _size = 0;
  bool _ready = false;
  bool _testing = false;
  String? _speed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    _store.addListener(_measure);
    unawaited(_store.look(context.services));
  }

  @override
  void dispose() {
    _store.removeListener(_measure);
    super.dispose();
  }

  Future<void> _measure() async {
    final n = await _store.size();
    if (mounted) setState(() => _size = n);
  }

  Map<String, dynamic> get _speech => context.vault.settings.speech;
  Future<void> _set(String key, Object? v) async {
    final m = {..._speech};
    v == null ? m.remove(key) : m[key] = v;
    final app = context.app;
    await app.updateSettings(app.vault.settings.copyWith(speech: m));
    if (mounted) setState(() {});
  }

  Future<void> _get(List<String> ids) async {
    final s = context.services;
    await _store.install(s, ids);
  }

  Future<void> _remove(VoiceInfo v) async {
    final s = context.services;
    await _store.remove(s, v.id);
    if (ReadAloud.instance.active) unawaited(ReadAloud.instance.refresh());
    Toasts.instance.show(
      'Голос «${v.name}» убран. Кого он читал, прочитает похожий',
      action: ToastAction(
        'ВЕРНУТЬ',
        () => unawaited(_store.install(s, [v.id])),
      ),
    );
  }

  Future<void> _removeAll() async {
    final ok = await confirm(
      context,
      'Удалить все голоса?',
      message:
          'Освободится ${formatSize(_size)}. Кто каким голосом читает, '
          'останется записано; голоса можно скачать снова',
      ok: 'Удалить',
      danger: true,
    );
    if (!ok || !mounted) return;
    final s = context.services;
    await ReadAloud.instance.stop();
    await _store.removeAll(s);
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    final r = ReadAloud.instance;
    final fine = _speech['fine'] as bool? ?? true;
    final voice = _store.orOther('F1')!;
    String line;
    try {
      // The first one opens the network: not counted.
      await r.makeWav('Раз.', voice, VoiceRole(voice), steps: 5);
      final t = Stopwatch()..start();
      final wav = await r.makeWav(
        'Дождь начался ещё утром, и к вечеру улицы превратились в реки.',
        voice,
        VoiceRole(voice),
        steps: fine ? 8 : 5,
      );
      final x = (wav.length - 44) / 88200 * 1000 / t.elapsedMilliseconds;
      final n = x.toStringAsFixed(1).replaceAll('.', ',');
      line = x >= 1.5
          ? 'Успевает с запасом: готовит в $n раза быстрее, чем звучит'
          : x >= 1.05
          ? 'Успевает впритык (в $n раза быстрее, чем звучит)'
                '${fine ? '. Без «Чище звук» будет спокойнее' : ''}'
          : 'Не успевает (скорость $n): между фразами будут паузы'
                '${fine ? '. Выключите «Чище звук»' : ''}';
    } catch (_) {
      line = 'Не вышло: голос не отвечает';
    }
    if (mounted) {
      setState(() {
        _testing = false;
        _speed = line;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Голоса для чтения')),
    body: ListenableBuilder(
      listenable: Listenable.merge([_store, BackgroundWork.instance]),
      builder: (context, _) {
        final left = VoiceStore.voices
            .where((v) => !_store.have.contains(v.id))
            .toList();
        final loading = _store.loading;
        final task = _store.task;
        return ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            if (!_store.hasBase)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Рассказы читаются вслух на самом телефоне, текст никуда не '
                  'отправляется. Интернет нужен один раз, с обновлениями '
                  'приложения заново не скачивается.\n\n'
                  'Почти всё место (${formatSize(VoiceStore.baseSize)}) '
                  'занимает сама читалка: она одна на все голоса. Голос это '
                  'только настройки к ней, поэтому весит мало. Послушать '
                  'можно до скачивания.',
                  style: TextStyle(color: NColors.textDim, height: 1.35),
                ),
              ),
            for (final v in VoiceStore.voices) _voice(v, loading),
            if (loading)
              ListTile(
                leading: const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                title: Text(
                  task!.line.isEmpty ? 'Скачиваю…' : 'Скачиваю: ${task.line}',
                ),
                subtitle: LinearProgressIndicator(value: task.progress),
                trailing: TextButton(
                  onPressed: () => BackgroundWork.instance.stop(task),
                  child: const Text('СТОП'),
                ),
              )
            else if (!_store.hasBase)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: FilledButton.icon(
                  key: const Key('voicesGet'),
                  icon: const Icon(Icons.download),
                  label: Text(
                    'Скачать · ${_want.length == VoiceStore.voices.length ? 'все голоса' : 'отмеченные (${_want.length})'} · '
                    '${formatSize(_want.fold(VoiceStore.baseSize, (a, id) => a + VoiceStore.sizeOf(id)))}',
                  ),
                  onPressed: _want.isEmpty ? null : () => _get([..._want]),
                ),
              )
            else if (left.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('voicesRest'),
                    icon: const Icon(Icons.download),
                    label: Text('Скачать остальные (${left.length})'),
                    onPressed: () => _get([for (final v in left) v.id]),
                  ),
                ),
              ),
            if (!loading && (task?.failed ?? false) && task?.result != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  task!.result!,
                  style: const TextStyle(color: Color(0xFFE57373)),
                ),
              ),
            const Divider(height: 24),
            SwitchListTile(
              key: const Key('voiceFine'),
              title: const Text('Чище звук'),
              subtitle: const Text(
                'Дольше готовится и сильнее греет телефон. Выключите, если '
                'между фразами паузы',
              ),
              value: _speech['fine'] as bool? ?? true,
              onChanged: (v) => _set('fine', v ? null : false),
            ),
            ListTile(
              key: const Key('voiceWords'),
              leading: const Icon(Icons.spellcheck),
              title: const Text('Словарь: как читать слова'),
              subtitle: Text(switch (wordsOf(_speech).length) {
                0 => 'Имена и слова, которые голос читает неверно',
                final n => 'Своих слов: $n',
              }),
              onTap: () async {
                await Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => const WordsScreen()),
                );
                if (mounted) setState(() {});
              },
            ),
            if (_store.ready) ...[
              ListTile(
                key: const Key('voiceTest'),
                leading: _testing
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed),
                title: const Text('Проверить, успевает ли телефон'),
                subtitle: Text(_speed ?? 'Прочитает одну фразу про себя'),
                onTap: _testing ? null : _test,
              ),
            ],
            if (_size > 0)
              ListTile(
                key: const Key('voicesRemoveAll'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('Удалить все голоса'),
                subtitle: Text(
                  'Занимают ${formatSize(_size)}. В копии не попадают',
                ),
                onTap: loading ? null : _removeAll,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                'Голоса: Supertonic 3 (Supertone), лицензия OpenRAIL-M. '
                'Буква «ё»: словарь eyo-kernel, MIT.',
                style: TextStyle(fontSize: 12, color: NColors.textDim),
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _voice(VoiceInfo v, bool loading) {
    final here = _store.have.contains(v.id);
    return ListTile(
      key: Key('voice_${v.id}'),
      leading: IconButton(
        key: Key('voiceHear_${v.id}'),
        tooltip: 'Послушать',
        icon: Icon(Icons.play_circle_outline, color: context.accent),
        onPressed: () => playSample(context, v.id),
      ),
      title: Text(v.name),
      subtitle: Text(
        [
          v.about,
          formatSize(VoiceStore.sizeOf(v.id)),
          if (here && _speech['author'] == v.id) 'автор в новых рассказах',
        ].join(' · '),
      ),
      trailing: !_store.hasBase
          ? Checkbox(
              value: _want.contains(v.id),
              onChanged: loading
                  ? null
                  : (on) => setState(
                      () => on! ? _want.add(v.id) : _want.remove(v.id),
                    ),
            )
          : here
          ? PopupMenuButton<String>(
              key: Key('voiceMenu_${v.id}'),
              onSelected: (x) =>
                  x == 'author' ? _set('author', v.id) : _remove(v),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'author',
                  child: Text('Автор в новых рассказах'),
                ),
                PopupMenuItem(value: 'remove', child: Text('Убрать голос')),
              ],
            )
          : IconButton(
              key: Key('voiceAdd_${v.id}'),
              tooltip: 'Скачать',
              icon: const Icon(Icons.download),
              onPressed: loading ? null : () => _get([v.id]),
            ),
    );
  }
}
