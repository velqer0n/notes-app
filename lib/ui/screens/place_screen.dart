import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/exported_packs.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/pack_parts.dart';
import '../../data/pack_resume.dart';
import '../../data/story.dart' show manyWord;
import '../../data/trash_rules.dart';
import '../../data/vault.dart';
import '../../services/pc_link.dart';
import '../../services/speech_store.dart';
import '../../services/voice_store.dart';
import '../../services/voiced_store.dart';
import '../app_scope.dart';
import '../folder_pack_ui.dart' show importFolderFlow;
import '../dialogs/dialogs.dart';
import '../manga/manga_reader.dart' show readManga;
import '../navigation.dart';
import '../pc_files_screen.dart';
import '../pc_link_screen.dart';
import 'parts_screen.dart';
import '../story/voices_screen.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart';
import '../widgets/gallery_home.dart' show MediaTrashScreen;
import '../widgets/media_grid.dart';
import '../widgets/media_notes.dart';
import '../widgets/note_media.dart';
import '../widgets/video_view.dart' show VideoStill;
import 'backups_screen.dart';
import 'exports_screen.dart';
import 'trash_screen.dart';
import '../widgets/quiet_builder.dart';
import '../widgets/up_button.dart';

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
  int _voices = 0,
      _speech = 0,
      _parts = 0,
      _copies = 0,
      _exports = 0,
      _fromPc = 0;
  List<PackResume> _halves = const [];

  /// Folders loaded in part: the other parts are waited for.
  List<PackWaiting> _waiting = const [];
  int _stills = 0;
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
    var speech = 0;
    for (final x in SpeechStore.all) {
      await x.look(services);
      speech += await x.size();
    }
    var parts = 0;
    for (final d in ['drawn', 'parts']) {
      final dir = Directory('${(await services.appDir()).path}/$d');
      if (!await dir.exists()) continue;
      await for (final f in dir.list(recursive: true)) {
        if (f is File) parts += await f.length();
      }
    }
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
      for (final f in await listMade(await services.appDir())) {
        exports += await f.length();
      }
      await PcLink.instance.look(services);
    }
    final fromPc = decoy
        ? 0
        : PcLink.instance.incoming.fold(0, (a, f) => a + f.have);
    final halves = await PackResume.all(vault);
    final waiting = decoy
        ? const <PackWaiting>[]
        : await PackWaiting.all(vault);
    final stills = await vault.store.stillsSize();
    if (!mounted) return;
    setState(() {
      _fromPc = fromPc;
      _halves = halves;
      _waiting = waiting;
      _free = free;
      _history = history;
      _histories = histories;
      _voices = voices;
      _speech = speech;
      _parts = parts;
      _voiced = voiced;
      _stills = stills;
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
            _parts +
            voiced +
            _copies +
            _fromPc +
            _half +
            _stills +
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
                              await vault.purgeTrashed(trash);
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
                                'это делается само, — в «Настройки → Место, корзина, история».',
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
                              '${vault.nameOf(id)}: ${formatSize(b)}',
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
                    if (_stills > 0)
                      ListTile(
                        key: const Key('place_stills'),
                        leading: const Icon(Icons.photo_size_select_small),
                        title: Text(
                          'Маленькие копии и превью · ${formatSize(_stills)}',
                        ),
                        subtitle: const Text(
                          'С ними галерея листается быстро. Делаются сами, '
                          'в резервные копии не входят',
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
                            () async {
                              final s = context.services;
                              for (final x in SpeechStore.all) {
                                await x.remove(s);
                              }
                            },
                          ),
                        ),
                      ),
                    if (_parts > 0)
                      ListTile(
                        key: const Key('place_parts'),
                        leading: const Icon(Icons.extension_outlined),
                        title: Text(
                          'Дополнительные части · ${formatSize(_parts)}',
                        ),
                        subtitle: const Text(
                          'Узнавание персонажей, текст с фото, вырезание',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _go(const PartsScreen()),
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
                        title: Text(
                          '${PcLink.instance.placeName} · ${formatSize(_fromPc)}',
                        ),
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
                    for (final w in _waiting)
                      if (vault.get(w.root) case final n?
                          when !vault.isHidden(n))
                        ListTile(
                          key: Key('place_waiting_${w.root}'),
                          leading: const Icon(Icons.join_full),
                          title: Text('«${n.displayTitle}»: ждёт части'),
                          subtitle: Text(
                            [
                              for (final e in w.from.entries)
                                'часть ${e.key}'
                                    '${w.labels.length >= e.key && w.labels[e.key - 1].isNotEmpty ? ' («${w.labels[e.key - 1]}»)' : ''}'
                                    ': файлов ${e.value}',
                            ].join('\n'),
                          ),
                          isThreeLine: w.from.length > 1,
                          trailing: TextButton(
                            key: Key('place_more_${w.root}'),
                            onPressed: () => importFolderFlow(context, null),
                            child: const Text('ЗАГРУЗИТЬ'),
                          ),
                          onLongPress: () => _clear(
                            'Больше не ждать?',
                            'Записи останутся, а недостающих фото и файлов '
                                'в них не будет.',
                            w.drop,
                          ),
                        ),
                    if (trash.isEmpty &&
                        _waiting.isEmpty &&
                        _history +
                                voiced +
                                _voices +
                                _speech +
                                _parts +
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

/// Files of one kind, the biggest first: each opens itself. Or the notes by
/// how much of it all is in them.
class BigFilesScreen extends StatefulWidget {
  final String kind;

  /// Only the files of this note.
  final String? noteId;
  const BigFilesScreen({super.key, required this.kind, this.noteId});

  @override
  State<BigFilesScreen> createState() => _BigFilesScreenState();
}

class _BigFilesScreenState extends State<BigFilesScreen> {
  bool _byNotes = false;
  static const _most = 200;

  String get _word => switch (widget.kind) {
    'image' => 'фото',
    'video' => 'видео',
    'audio' => 'звуки',
    _ => 'файлы',
  };

  void _open(List<MediaItem> list, MediaItem it) {
    final (n, a) = it;
    final c = chaptersOf(n).where((c) => c.att == a.id).firstOrNull;
    c == null
        ? openAnyMedia(context, list, it)
        : unawaited(readManga(context, n, c));
  }

  Widget _file(Vault vault, List<MediaItem> list, MediaItem it) {
    final (n, a) = it;
    // Its pages are deleted in the list of chapters, with its line.
    final chapter = chapterFiles(n).contains(a.id);
    final more = openNotesWith(vault, a).length - 1;
    return ListTile(
      key: Key('big_${a.id}'),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 56,
          height: 56,
          color: NColors.panel,
          child: switch (a.kind) {
            AttachmentKind.image => EncryptedImage(
              attachmentId: a.id,
              cacheWidth: 180,
            ),
            AttachmentKind.video => VideoStill(attachment: a),
            _ => Icon(
              chapter ? Icons.auto_stories : iconOf(a),
              color: context.accent,
            ),
          },
        ),
      ),
      title: Text(a.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          formatSize(a.size),
          if (widget.noteId == null) 'в заметке «${n.displayTitle}»',
          if (more > 0) 'и ещё в $more',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: PopupMenuButton<String>(
        key: Key('bigMenu_${a.id}'),
        onSelected: (v) => unawaited(switch (v) {
          'note' => openNode(context, n, card: true),
          _ => trashFromGallery(context, [it]),
        }),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'note', child: Text('Открыть заметку')),
          if (!chapter)
            PopupMenuItem(
              value: 'trash',
              child: Text('В корзину', style: TextStyle(color: NColors.danger)),
            ),
        ],
      ),
      onTap: () => _open(list, it),
      onLongPress: () => unawaited(openNode(context, n, card: true)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.vault;
    return QuietBuilder(
      listenable: vault,
      builder: (context, _) {
        final seen = <String>{};
        final only = widget.noteId;
        final notes = <Node, (int, int)>{};
        final list = <MediaItem>[];
        for (final n in vault.all) {
          if (n.isTrashed || vault.isHidden(n) || vault.isClosed(n)) {
            continue;
          }
          if (only != null && n.id != only) continue;
          for (final a in n.attachments) {
            if (!a.hasBlob || _kind(a) != widget.kind) continue;
            final (count, bytes) = notes[n] ?? (0, 0);
            notes[n] = (count + 1, bytes + a.size);
            if (seen.add(a.id)) list.add((n, a));
          }
        }
        list.sort((a, b) => b.$2.size.compareTo(a.$2.size));
        final shown = list.take(_most).toList();
        final whole = notes.entries.toList()
          ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
        final here = vault.get(only);
        return Scaffold(
          appBar: AppBar(
            title: Text(here?.displayTitle ?? 'Самое большое'),
            actions: [
              if (here != null)
                IconButton(
                  key: const Key('bigNote'),
                  tooltip: 'Открыть заметку',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: () => unawaited(openNode(context, here)),
                ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (only == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        key: const Key('bigFiles'),
                        label: const Text('Отдельные файлы'),
                        selected: !_byNotes,
                        onSelected: (_) => setState(() => _byNotes = false),
                      ),

                      ChoiceChip(
                        key: const Key('bigNotes'),
                        label: const Text('Заметки'),
                        selected: _byNotes,
                        onSelected: (_) => setState(() => _byNotes = true),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  _byNotes
                      ? 'Сколько занимают все $_word заметки вместе'
                      : 'Размер одного файла. Нажмите, чтобы открыть его',
                  style: TextStyle(color: NColors.textDim, fontSize: 13),
                ),
              ),
              Expanded(
                child: _byNotes
                    ? ListView.builder(
                        key: const Key('bigNotesList'),
                        itemCount: whole.length,
                        itemBuilder: (_, i) {
                          final MapEntry(key: n, value: (count, bytes)) =
                              whole[i];
                          return ListTile(
                            key: Key('bigNote_${n.id}'),
                            title: Text(
                              n.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text('$_word: $count'),
                            trailing: Text(formatSize(bytes)),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => BigFilesScreen(
                                  kind: widget.kind,
                                  noteId: n.id,
                                ),
                              ),
                            ),
                          );
                        },
                      )
                    : UpButton(
                        child: ListView.builder(
                          key: const Key('bigFilesList'),
                          itemCount: shown.length,
                          itemBuilder: (_, i) => _file(vault, shown, shown[i]),
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
