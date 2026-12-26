import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/exported_packs.dart';
import '../../data/models.dart';
import '../../data/pack_resume.dart';
import '../../data/story.dart' show manyWord;
import '../../data/trash_rules.dart';
import '../../services/pc_link.dart';
import '../../services/speech_store.dart';
import '../../services/voice_store.dart';
import '../../services/voiced_store.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../pc_files_screen.dart';
import '../pc_link_screen.dart';
import '../story/voices_screen.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import '../widgets/gallery_home.dart' show MediaTrashScreen;
import 'backups_screen.dart';
import 'exports_screen.dart';
import 'trash_screen.dart';
import '../widgets/quiet_builder.dart';

/// «Место»: what takes how much, and what can be cleared at once.
class PlaceScreen extends StatefulWidget {
  const PlaceScreen({super.key});

  @override
  State<PlaceScreen> createState() => _PlaceScreenState();
}

class _PlaceScreenState extends State<PlaceScreen> {
  bool _asked = false;
  int? _free;
  int _history = 0, _histories = 0;
  int _voices = 0, _speech = 0, _copies = 0, _exports = 0, _fromPc = 0;
  List<PackResume> _halves = const [];
  List<(String, int)> _voiced = const [];
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_count());
  }

  Future<void> _count() async {
    final app = context.app;
    final vault = app.vault;
    final services = context.services;
    final free = await services.freeSpace();
    final (histories, history) = await vault.dropOldHistory(
      Duration.zero,
      count: true,
    );
    final store = VoiceStore.instance;
    if (store.dir == null) await store.look(services);
    final voices = await store.size();
    await SpeechStore.instance.look(services);
    final speech = await SpeechStore.instance.size();
    final voiced = await VoicedPack.all(vault);
    // The decoy notebook counts none of the real one's device files.
    final decoy = app.isDecoy;
    var copies = 0;
    for (final File f in await app.autoBackups()) {
      copies += await f.length();
    }
    var exports = 0;
    if (!decoy) {
      for (final e in await listExports(await services.appDir())) {
        exports += await e.file.length();
      }
      await PcLink.instance.look(services);
    }
    final fromPc = decoy
        ? 0
        : PcLink.instance.incoming.fold(0, (a, f) => a + f.have);
    final halves = await PackResume.all(vault);
    if (!mounted) return;
    setState(() {
      _fromPc = fromPc;
      _halves = halves;
      _free = free;
      _history = history;
      _histories = histories;
      _voices = voices;
      _speech = speech;
      _voiced = voiced;
      _copies = copies;
      _exports = exports;
      _ready = true;
    });
  }

  int get _half => _halves.fold(0, (a, h) => a + h.bytes);

  Future<void> _go(Widget to) async {
    await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => to));
    if (mounted) await _count();
  }

  Future<void> _clear(
    String title,
    String message,
    Future<void> Function() work,
  ) async {
    if (!await confirm(
      context,
      title,
      message: message,
      ok: 'Удалить',
      danger: true,
    )) {
      return;
    }
    await work();
    if (mounted) {
      await _count();
    }
    if (mounted) showSnack(context, 'Место освобождено');
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final seen = <String>{};
        final by = <String, (int, int)>{};
        for (final n in vault.all) {
          if (n.isTrashed) continue;
          for (final a in n.attachments) {
            if (!a.hasBlob || !seen.add(a.id)) continue;
            final k = _kind(a);
            final (count, bytes) = by[k] ?? (0, 0);
            by[k] = (count + 1, bytes + a.size);
          }
        }
        final trash = trashOf(vault);
        final trashed = trash.fold(0, (a, t) => a + t.bytes);
        final files = trash.where((t) => t.media != null);
        final voiced = _voiced.fold(0, (a, x) => a + x.$2);
        final all =
            by.values.fold(0, (a, x) => a + x.$2) +
            trashed +
            _history +
            _voices +
            _speech +
            voiced +
            _copies +
            _fromPc +
            _half +
            _exports;
        return Scaffold(
          appBar: AppBar(title: const Text('Место')),
          body: !_ready
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.only(bottom: 32),
                  children: [
                    ListTile(
                      title: Text('Занято ${formatSize(all)}'),
                      subtitle: _free == null
                          ? null
                          : Text('На телефоне свободно ${formatSize(_free!)}'),
                    ),
                    _head('В заметках'),
                    for (final (k, label, icon) in const [
                      ('video', 'Видео', Icons.movie_outlined),
                      ('image', 'Фото', Icons.photo_outlined),
                      ('audio', 'Звук', Icons.music_note),
                      ('file', 'Файлы', Icons.insert_drive_file_outlined),
                    ])
                      if (by[k] case (final count, final bytes))
                        ListTile(
                          key: Key('place_$k'),
                          leading: Icon(icon),
                          title: Text('$label · $count'),
                          subtitle: const Text('Показать самое большое'),
                          trailing: Text(formatSize(bytes)),
                          onTap: () => _go(BigFilesScreen(kind: k)),
                        ),
                    _head('Можно освободить'),
                    if (trash.isNotEmpty)
                      ListTile(
                        key: const Key('place_trash'),
                        leading: const Icon(Icons.delete_outline),
                        title: Text('Корзина · ${formatSize(trashed)}'),
                        subtitle: Text(
                          [
                            if (trash.length - files.length > 0)
                              'заметок и папок ${trash.length - files.length}',
                            if (files.isNotEmpty)
                              'фото и файлов ${files.length}',
                          ].join(', '),
                        ),
                        onTap: () => _go(
                          trash.length == files.length
                              ? const MediaTrashScreen()
                              : const TrashScreen(),
                        ),
                        trailing: _button(
                          'trash',
                          () => _clear(
                            'Очистить корзину?',
                            'Всё из неё удалится навсегда: '
                                '${formatSize(trashed)}.',
                            () async {
                              await vault.emptyTrash();
                              await vault.purgeMedia([...vault.media.trash]);
                            },
                          ),
                        ),
                      ),
                    if (_history > 0)
                      ListTile(
                        key: const Key('place_history'),
                        leading: const Icon(Icons.history),
                        title: Text(
                          'История заметок · ${formatSize(_history)}',
                        ),
                        subtitle: Text(
                          'Прошлые версии у $_histories '
                          '${manyWord(_histories, 'заметки', 'заметок', 'заметок')}',
                        ),
                        trailing: _button(
                          'history',
                          () => _clear(
                            'Удалить всю историю?',
                            'Прошлые версии всех заметок удалятся насовсем, '
                                'сами заметки останутся. Срок, после которого '
                                'это делается само, — в «Настройки → Заметки».',
                            () => vault.dropOldHistory(Duration.zero),
                          ),
                        ),
                      ),
                    if (voiced > 0)
                      ListTile(
                        key: const Key('place_voiced'),
                        leading: const Icon(Icons.headphones),
                        title: Text('Готовая озвучка · ${formatSize(voiced)}'),
                        subtitle: Text(
                          [
                            for (final (id, b) in _voiced.take(5))
                              '${vault.get(id)?.displayTitle}: ${formatSize(b)}',
                            if (_voiced.length > 5)
                              'и ещё ${_voiced.length - 5}',
                          ].join('\n'),
                        ),
                        trailing: _button(
                          'voiced',
                          () => _clear(
                            'Удалить готовую озвучку?',
                            'Рассказы останутся, слушать их можно и дальше. '
                                'Подготовить озвучку можно снова.',
                            () async {
                              for (final (id, _) in _voiced) {
                                await VoicedPack.drop(vault, id);
                              }
                            },
                          ),
                        ),
                      ),
                    if (_voices > 0)
                      ListTile(
                        key: const Key('place_voices'),
                        leading: const Icon(Icons.record_voice_over_outlined),
                        title: Text('Голоса · ${formatSize(_voices)}'),
                        subtitle: const Text('Убрать все или по одному'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _go(const VoicesScreen()),
                      ),
                    if (_speech > 0)
                      ListTile(
                        key: const Key('place_speech'),
                        leading: const Icon(Icons.hearing),
                        title: Text('Голос в текст · ${formatSize(_speech)}'),
                        subtitle: const Text('Потом можно скачать снова'),
                        trailing: _button(
                          'speech',
                          () => _clear(
                            'Удалить распознавание речи?',
                            'Записи и тексты останутся.',
                            () => SpeechStore.instance.remove(context.services),
                          ),
                        ),
                      ),
                    if (_copies > 0)
                      ListTile(
                        key: const Key('place_copies'),
                        leading: const Icon(Icons.backup_outlined),
                        title: Text('Автокопии · ${formatSize(_copies)}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _go(const BackupsScreen()),
                      ),
                    if (_exports > 0)
                      ListTile(
                        key: const Key('place_exports'),
                        leading: const Icon(Icons.outbox_outlined),
                        title: Text(
                          'Выгруженные файлы · ${formatSize(_exports)}',
                        ),
                        subtitle: const Text('Удалятся сами через день'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _go(const ExportsScreen()),
                      ),
                    if (_fromPc > 0)
                      ListTile(
                        key: const Key('place_pc'),
                        leading: const Icon(Icons.computer),
                        title: Text('С компьютера · ${formatSize(_fromPc)}'),
                        subtitle: const Text(
                          'Не разобранное удалится само через 2 недели',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _go(
                          context.app.isDecoy
                              ? const PcLinkScreen()
                              : const PcFilesScreen(),
                        ),
                      ),
                    if (_halves.isNotEmpty)
                      ListTile(
                        key: const Key('place_halves'),
                        leading: const Icon(Icons.downloading),
                        title: Text(
                          'Недогруженные папки · ${formatSize(_half)}',
                        ),
                        subtitle: const Text(
                          'Загрузите тот же файл — продолжится с места '
                          'обрыва. Удалится само через неделю',
                        ),
                        trailing: _button(
                          'halves',
                          () => _clear(
                            'Удалить начатое?',
                            'Загрузка этих папок начнётся заново.',
                            () async {
                              for (final h in _halves) {
                                await h.drop(vault);
                              }
                            },
                          ),
                        ),
                      ),
                    if (trash.isEmpty &&
                        _history +
                                voiced +
                                _voices +
                                _speech +
                                _copies +
                                _fromPc +
                                _halves.length +
                                _exports ==
                            0)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'Лишнего нет',
                          style: TextStyle(color: NColors.textDim),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }

  Widget _head(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      s,
      style: TextStyle(color: context.accent, fontWeight: FontWeight.w600),
    ),
  );

  Widget _button(String key, VoidCallback onPressed) => TextButton(
    key: Key('clear_$key'),
    onPressed: onPressed,
    child: const Text('ОЧИСТИТЬ'),
  );
}

String _kind(Attachment a) => switch (a.kind) {
  AttachmentKind.image => 'image',
  AttachmentKind.video => 'video',
  AttachmentKind.audio => 'audio',
  _ => 'file',
};

/// Files of one kind, the biggest first, each with its note.
class BigFilesScreen extends StatelessWidget {
  final String kind;
  const BigFilesScreen({super.key, required this.kind});

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final seen = <String>{};
        final list = <(Node, Attachment)>[
          for (final n in vault.all)
            if (!n.isTrashed && !vault.isHidden(n) && !vault.isBehindLock(n))
              for (final a in n.attachments)
                if (a.hasBlob && _kind(a) == kind && seen.add(a.id)) (n, a),
        ]..sort((a, b) => b.$2.size.compareTo(a.$2.size));
        return Scaffold(
          appBar: AppBar(title: const Text('Самое большое')),
          body: ListView.builder(
            itemCount: list.length.clamp(0, 200),
            itemBuilder: (context, i) {
              final (n, a) = list[i];
              return ListTile(
                title: Text(
                  n.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text(formatSize(a.size)),
                onTap: () => unawaited(openNode(context, n)),
              );
            },
          ),
        );
      },
    );
  }
}
