import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../services/background_work.dart';
import '../../services/read_aloud.dart';
import '../../services/voice_store.dart';
import '../../services/voiced_store.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'voices_screen.dart';

/// «Озвучка заранее»: how much of the story (or of the folder's stories) is
/// ready as sound, making the rest, saving it as sound files.
class VoicedTile extends StatefulWidget {
  final Node node;
  const VoicedTile({super.key, required this.node});

  @override
  State<VoicedTile> createState() => _VoicedTileState();
}

class _VoicedTileState extends State<VoicedTile> {
  VoicedState? _state;
  bool _asked = false;
  bool _ran = false;
  int _turn = 0;
  Timer? _soon;

  List<Node> get _stories => widget.node.isFolder
      ? storiesOfVoices(context.vault, widget.node)
      : [widget.node];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    BackgroundWork.instance.addListener(_worked);
    context.vault.addListener(_later);
    unawaited(_look());
  }

  late final _vault = context.vault;

  @override
  void dispose() {
    _soon?.cancel();
    BackgroundWork.instance.removeListener(_worked);
    _vault.removeListener(_later);
    super.dispose();
  }

  /// Voices were changed: some of it is to be made again.
  void _later() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 600), () => unawaited(_look()));
  }

  void _worked() {
    final on = Voicing.instance.running;
    if (_ran && !on) unawaited(_look());
    _ran = on;
    if (mounted) setState(() {});
  }

  Future<void> _look() async {
    if (!mounted || _vault.isDisposed) return;
    final turn = ++_turn;
    var ready = 0, all = 0, bytes = 0;
    var sound = Duration.zero;
    for (final n in _stories) {
      final s = await voicedState(_vault, n);
      if (turn != _turn || !mounted) return;
      ready += s.ready;
      all += s.all;
      bytes += s.bytes;
      sound += s.sound;
    }
    setState(
      () => _state = (ready: ready, all: all, bytes: bytes, sound: sound),
    );
  }

  Future<void> _make() async {
    final store = VoiceStore.instance;
    if (!store.ready) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => const VoicesScreen()),
      );
      if (!store.ready || !mounted) return;
    }
    unawaited(
      Voicing.instance.make(
        context.services,
        _vault,
        _stories,
        title: widget.node.displayTitle,
      ),
    );
  }

  Future<void> _drop() async {
    if (!await confirm(
      context,
      'Удалить готовую озвучку?',
      message: 'Рассказ останется, слушать его можно и дальше.',
      ok: 'Удалить',
      danger: true,
    )) {
      return;
    }
    for (final n in _stories) {
      await VoicedPack.drop(_vault, n.id);
    }
    await _look();
  }

  /// Every chapter as a sound file: to «Загрузки», or into the note.
  Future<void> _save({required bool toNote}) async {
    final services = context.services;
    final vault = _vault;
    final work = BackgroundWork.instance;
    var stop = false;
    final t = work.start(
      services,
      'Аудиофайл: ${widget.node.displayTitle}',
      onStop: () => stop = true,
    );
    final d = Directory('${(await services.tempDir()).path}_out_${newId()}');
    var saved = 0;
    String? place;
    var bad = false;
    try {
      await d.create(recursive: true);
      for (final n in _stories) {
        if (stop) break;
        final files = await Voicing.instance.export(
          services,
          vault,
          n,
          d,
          onPart: (a, b) => work.update(
            t,
            line: '${n.displayTitle}: ${a + 1} из $b',
            progress: a / b,
          ),
        );
        if (files == null) {
          bad = true;
          break;
        }
        for (final f in files) {
          final name = f.uri.pathSegments.last;
          if (toNote) {
            await vault.addFileAttachment(
              n,
              f,
              kind: AttachmentKind.audio,
              name: name,
            );
          } else {
            place = (await services.saveToDevice(f, name, image: false)).place;
          }
          saved++;
          await f.delete();
        }
      }
    } catch (_) {
      bad = true;
    } finally {
      try {
        await d.delete(recursive: true);
      } catch (_) {}
    }
    work.finish(
      t,
      result: bad
          ? 'Не вышло, сохранено файлов: $saved'
          : toNote
          ? 'В заметке, файлов: $saved'
          : 'Файлов: $saved${place == null ? '' : ', где: $place'}',
      failed: bad,
    );
    if (saved > 0) {
      Toasts.instance.show(toNote ? 'Звук добавлен в заметку' : 'Сохранено');
    }
  }

  static String _long(Duration d) => d.inHours > 0
      ? '${d.inHours} ч ${d.inMinutes % 60} мин'
      : d.inMinutes > 0
      ? '${d.inMinutes} мин'
      : '${d.inSeconds} с';

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final task = Voicing.instance.task;
    final busy = Voicing.instance.running;
    final whole = s != null && s.all > 0 && s.ready == s.all;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: const Key('voiced'),
          leading: const Icon(Icons.library_music_outlined),
          title: const Text('Озвучка заранее'),
          subtitle: Text(
            busy
                ? '${task!.title}\n${task.line}'
                : s == null
                ? '…'
                : s.ready == 0
                ? 'Готовится один раз и хранится как звук: потом слушать '
                      'без ожидания и меньше тратя батарею'
                : whole
                ? 'Готова вся: ${_long(s.sound)}, ${formatSize(s.bytes)}'
                : 'Готово ${s.ready * 100 ~/ s.all}%: ${_long(s.sound)}, '
                      '${formatSize(s.bytes)}',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(
            children: [
              if (busy)
                TextButton(
                  key: const Key('voicedStop'),
                  onPressed: () => BackgroundWork.instance.stop(task!),
                  child: const Text('ОСТАНОВИТЬ'),
                )
              else if (s != null && s.all > 0 && !whole)
                TextButton(
                  key: const Key('voicedMake'),
                  onPressed: _make,
                  child: Text(s.ready == 0 ? 'ПОДГОТОВИТЬ' : 'ДОДЕЛАТЬ'),
                ),
              if (whole && !busy)
                PopupMenuButton<bool>(
                  key: const Key('voicedSave'),
                  onSelected: (note) => unawaited(_save(toNote: note)),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      key: Key('voicedToPhone'),
                      value: false,
                      child: Text('На телефон (каждая часть — файл)'),
                    ),
                    PopupMenuItem(
                      key: Key('voicedToNote'),
                      value: true,
                      child: Text('Во вложения рассказа'),
                    ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    child: Text(
                      'СОХРАНИТЬ АУДИОФАЙЛОМ',
                      style: TextStyle(
                        color: context.accent,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              if (s != null && s.ready > 0 && !busy)
                TextButton(
                  key: const Key('voicedDrop'),
                  onPressed: _drop,
                  child: const Text('УДАЛИТЬ'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
