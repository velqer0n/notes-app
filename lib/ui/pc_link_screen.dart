import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/exported_packs.dart';
import '../data/folder_pack.dart' show packExtension;
import '../data/models.dart';
import '../data/page_zip.dart' show FileSource, SealedSource;
import '../editor/video_pick.dart' show pickOwnMedia;
import '../services/pc_link.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'folder_pack_ui.dart';
import 'media_add.dart' show kindOfFile;
import 'manga/phone_folder_screen.dart' show pickFromPhone;
import 'pc_files_screen.dart';
import 'share_in.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize, forPhone;

/// «Связь с компьютером»: the address and the code for the computer's
/// browser, what came from it and what is given to it.
class PcLinkScreen extends StatefulWidget {
  /// Offered to the computer as soon as the link is on.
  final List<Attachment> give;
  const PcLinkScreen({super.key, this.give = const []});

  @override
  State<PcLinkScreen> createState() => _PcLinkScreenState();
}

class _PcLinkScreenState extends State<PcLinkScreen> {
  final _link = PcLink.instance;
  late PlatformServices _services;
  bool _asked = false, _starting = false;
  String? _why;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _services = context.services;
    // The decoy notebook must not read or show the real one's incoming files.
    if (!context.app.isDecoy) unawaited(_link.look(_services));
    // The Wi-Fi sleeps with the screen on many phones.
    unawaited(_services.keepScreenOn(true));
    if (_link.on) unawaited(_giveOwn(widget.give));
  }

  @override
  void dispose() {
    unawaited(_services.keepScreenOn(false));
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_link.on) return _link.stop();
    setState(() => _starting = true);
    String? why;
    try {
      why = await _link.start(_services, context.vault);
    } catch (e) {
      why = 'Не удалось: $e';
    }
    if (!mounted) return;
    setState(() {
      _starting = false;
      _why = why;
    });
    if (_link.on) await _giveOwn(widget.give);
  }

  /// Files of the notes, unlocked on the way out only.
  Future<void> _giveOwn(List<Attachment> files) async {
    if (files.isEmpty) return;
    final vault = context.vault;
    final out = <Outgoing>[];
    for (final a in files) {
      if (_link.outgoing.any((o) => o.name == a.name)) continue;
      final s = SealedSource(vault.cipher, vault.store.attachmentFile(a.id));
      out.add(Outgoing(a.name, await s.length(), s));
    }
    if (_link.on) _link.offer(out);
  }

  // ---------------------------------------------------------- from the PC

  bool _isPack(Incoming f) => f.name.toLowerCase().endsWith('.$packExtension');

  Future<void> _take(Incoming f) async {
    if (_isPack(f)) {
      await importFolderFlow(
        context,
        null,
        given: PickedFile(f.file, () async {}),
        whenIn: () => _link.remove(f),
      );
      return;
    }
    await _toNotes([f]);
  }

  Future<void> _toNotes(List<Incoming> files) =>
      receiveShared(context, ReceivedFromPc.of(files));

  Future<void> _save(Incoming f) async {
    try {
      final (ready, name) = await forPhone(_services, f.file, f.name);
      final r = await _services.saveToDevice(
        ready,
        name,
        image: kindOfFile(f.name) == AttachmentKind.image,
      );
      await _link.remove(f);
      if (mounted) showSnack(context, 'Сохранено: ${r.place}');
    } catch (e) {
      if (mounted) showSnack(context, 'Не удалось: $e');
    }
  }

  Future<void> _delete(Incoming f) async {
    if (!await confirm(
      context,
      'Удалить «${f.name}» с телефона?',
      message: 'На компьютере файл останется.',
      ok: 'Удалить',
      danger: true,
    )) {
      return;
    }
    await _link.remove(f);
  }

  // ------------------------------------------------------------ to the PC

  Future<void> _give() async {
    final r = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('pcGiveMedia'),
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Фото, видео и звуки из заметок'),
                onTap: () => Navigator.pop(c, 'media'),
              ),
              ListTile(
                key: const Key('pcGivePacks'),
                leading: const Icon(Icons.folder_zip_outlined),
                title: const Text('Выгруженные папки Notty'),
                subtitle: const Text(
                  'Удержать папку → «Выгрузить в файл», файл хранится день',
                ),
                onTap: () => Navigator.pop(c, 'packs'),
              ),
              ListTile(
                key: const Key('pcGiveFiles'),
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: const Text('Файлы с телефона'),
                onTap: () => Navigator.pop(c, 'files'),
              ),
            ],
          ),
        ),
      ),
    );
    if (r == null || !mounted) return;
    final out = <Outgoing>[];
    if (r == 'media') {
      final got = await pickOwnMedia(
        context,
        Node(id: '', type: NodeType.note),
      );
      return _giveOwn(got ?? const []);
    } else if (r == 'packs') {
      final all = await listExports(await _services.appDir());
      for (final e in all) {
        if (_link.outgoing.any((o) => o.name == e.name)) continue;
        out.add(Outgoing(e.name, await e.file.length(), FileSource(e.file)));
      }
      if (all.isEmpty && mounted) {
        showSnack(context, 'Выгруженных папок сейчас нет');
      }
    } else {
      if (!mounted) return;
      final files = await pickFromPhone(context);
      for (final f in files) {
        out.add(
          Outgoing(
            f.uri.pathSegments.last,
            await f.length(),
            FileSource(File(f.path)),
          ),
        );
      }
    }
    if (_link.on) _link.offer(out);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Связь с компьютером')),
    body: ListenableBuilder(
      listenable: _link,
      builder: (context, _) {
        // In the decoy notebook the real session's incoming files stay hidden.
        final incoming = context.app.isDecoy
            ? const <Incoming>[]
            : _link.incoming;
        final loose = incoming.where((f) => f.whole && !_isPack(f)).toList();
        return ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            _link.on ? _address() : _off(),
            if (incoming.isNotEmpty) _head('С компьютера'),
            if (incoming.any((f) => f.whole))
              ListTile(
                key: const Key('pcFolder'),
                leading: Icon(Icons.folder, color: context.accent),
                title: const Text('Открыть папку «С компьютера»'),
                subtitle: Text(
                  '${incoming.where((f) => f.whole).length} шт. · '
                  '${formatSize(incoming.fold(0, (a, f) => a + f.have))}. '
                  'Там их удобно отмечать сразу много',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(builder: (_) => const PcFilesScreen()),
                ),
              ),
            // On their way, and a few of the rest: all are in the folder.
            for (final f in incoming.where((f) => !f.whole).take(5))
              _incoming(f),
            for (final f in incoming.where((f) => f.whole).take(5))
              _incoming(f),
            if (incoming.length > 5)
              _hint('Показаны последние, остальные — в папке.'),
            if (loose.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: OutlinedButton(
                  key: const Key('pcTakeAll'),
                  onPressed: () => _toNotes(loose),
                  child: Text('В ЗАМЕТКУ ВСЕ (${loose.length})'),
                ),
              ),
            if (incoming.isNotEmpty)
              _hint('Не разобранное удалится само через 2 недели.'),
            if (_link.on) ...[
              _head('На компьютер'),
              for (final f in _link.outgoing)
                ListTile(
                  title: Text(f.name),
                  subtitle: Text(formatSize(f.size)),
                  trailing: IconButton(
                    tooltip: 'Убрать',
                    icon: const Icon(Icons.close),
                    onPressed: () => _link.withdraw(f),
                  ),
                ),
              ListTile(
                key: const Key('pcGive'),
                leading: const Icon(Icons.upload),
                title: const Text('Отдать на компьютер…'),
                subtitle: const Text('появится на странице в браузере'),
                onTap: _give,
              ),
            ],
          ],
        );
      },
    ),
  );

  Widget _off() => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Файлы идут прямо между телефоном и компьютером по домашнему '
          'Wi-Fi, без кабеля и интернета. На компьютер ничего ставить не '
          'нужно, только браузер.',
        ),
        if (_why case final why?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(why, style: const TextStyle(color: NColors.danger)),
          ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('pcStart'),
          onPressed: _starting ? null : _toggle,
          child: const Text('ОТКРЫТЬ СВЯЗЬ'),
        ),
      ],
    ),
  );

  Widget _address() => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '1. На компьютере в том же Wi-Fi откройте в браузере:',
          style: TextStyle(color: NColors.textDim),
        ),
        FittedBox(
          child: SelectableText(
            _link.address ?? '',
            key: const Key('pcAddress'),
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w600,
              color: context.accent,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('2. Введите там код:', style: TextStyle(color: NColors.textDim)),
        Text(
          '${_link.code.substring(0, 3)} ${_link.code.substring(3)}',
          key: const Key('pcCode'),
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(
              _link.joined ? Icons.check_circle : Icons.hourglass_empty,
              size: 20,
              color: _link.joined ? context.accent : NColors.textDim,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _link.joined ? 'Компьютер подключён' : 'Жду компьютер',
              ),
            ),
            TextButton(
              key: const Key('pcStop'),
              onPressed: _toggle,
              child: const Text('ЗАКРЫТЬ СВЯЗЬ'),
            ),
          ],
        ),
        Text(
          _link.joined
              ? 'Не блокируйте Notty, пока идёт передача.'
              : 'Страница не открывается? Выключите VPN на телефоне и на '
                    'компьютере и проверьте, что Wi-Fi один и тот же. '
                    'Открывайте только в своей сети, не в кафе.',
          style: TextStyle(color: NColors.textDim, fontSize: 13),
        ),
      ],
    ),
  );

  Widget _incoming(Incoming f) {
    if (!f.whole) {
      final v = _link.speed;
      final left = v > 0 ? (f.size - f.have) / v : null;
      return ListTile(
        title: Text(f.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${formatSize(f.have)} из ${formatSize(f.size)}'
              '${left == null ? '. Продолжится, когда файл снова выберут на компьютере' : ' · ${formatSize(v.round())}/с · осталось ${left < 60 ? 'меньше минуты' : '${(left / 60).ceil()} мин'}'}',
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: f.have / f.size),
          ],
        ),
        trailing: _more(f),
      );
    }
    return ListTile(
      key: Key('pcIn_${f.name}'),
      title: Text(f.name),
      subtitle: Text(formatSize(f.size)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            key: Key('pcTake_${f.name}'),
            onPressed: () => _take(f),
            child: Text(_isPack(f) ? 'ЗАГРУЗИТЬ' : 'В ЗАМЕТКУ'),
          ),
          _more(f),
        ],
      ),
    );
  }

  Widget _more(Incoming f) => PopupMenuButton<String>(
    tooltip: 'Ещё',
    onSelected: (r) => r == 'save' ? _save(f) : _delete(f),
    itemBuilder: (_) => [
      if (f.whole)
        const PopupMenuItem(value: 'save', child: Text('Сохранить на телефон')),
      const PopupMenuItem(value: 'delete', child: Text('Удалить')),
    ],
  );

  Widget _head(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(
      s,
      style: TextStyle(color: context.accent, fontWeight: FontWeight.w600),
    ),
  );

  Widget _hint(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(s, style: TextStyle(color: NColors.textDim, fontSize: 13)),
  );
}

/// Closing the "where to put" sheet must not delete what took minutes to
/// come: it waits on the screen. Taken files go with the import.
class ReceivedFromPc extends SharedData {
  final List<Incoming> from;
  const ReceivedFromPc(this.from, List<SharedFile> files) : super(files: files);

  @override
  Future<void> giveUp() async {}

  @override
  bool get stays => true;

  @override
  Future<void> taken(File f) async {
    final i = from.where((i) => i.file.path == f.path).firstOrNull;
    if (i != null) await PcLink.instance.remove(i);
  }

  factory ReceivedFromPc.of(List<Incoming> files) => ReceivedFromPc(files, [
    for (final f in files)
      SharedFile(f.file.path, f.name, switch (kindOfFile(f.name)) {
        AttachmentKind.image => 'image/*',
        AttachmentKind.audio => 'audio/*',
        AttachmentKind.video => 'video/*',
        _ => 'application/octet-stream',
      }),
  ]);

  @override
  Future<void> discard() async {
    for (final f in from) {
      await PcLink.instance.remove(f);
    }
  }
}
