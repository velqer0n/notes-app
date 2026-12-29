import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/boxes.dart';
import '../../data/file_place.dart';
import '../../data/manga.dart';
import '../../data/models.dart';
import '../../data/pdf_pages.dart' show isPdf;
import '../../data/phone_folder.dart';
import '../../data/story.dart';
import '../../data/table_file.dart';
import '../../data/vault.dart';
import '../../data/book_reader.dart' show looksLikeBook;
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/chapters_screen.dart' show chaptersWord;
import '../manga/manga_reader.dart';
import '../navigation.dart';
import '../share_in.dart' show receiveShared;
import '../story/reader_screen.dart';
import '../story/story_add.dart' show bookInto;
import '../theme.dart';
import '../widgets/attachments_view.dart';
import '../widgets/note_media.dart';
import '../widgets/now_playing.dart';

/// Files opened with Notty: shown at once, kept only when the user says so.
///
/// [of]: a file of a note, whose place is kept.
Future<void> openGuest(
  BuildContext context,
  SharedData d, {
  (Node, Attachment)? of,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => GuestScreen(d, of: of)),
);

/// A book lying in a note as a file, read without making a story of it.
/// It goes on from where it was left when its note is told.
Future<void> readOnce(BuildContext context, Attachment a, [Node? node]) async {
  final f = await decryptToTemp(context, a);
  final copy = await f.copy('${f.path}.look');
  if (!context.mounted) return;
  await openGuest(
    context,
    SharedData(
      files: [SharedFile(copy.path, a.name, 'application/octet-stream')],
      view: true,
    ),
    of: node == null || context.vault.isGuest(node) ? null : (node, a),
  );
}

/// Files of these kinds are plain words.
const _words = {
  'log', 'json', 'xml', 'srt', 'vtt', 'ass', 'ssa', 'lrc', 'ini', 'yaml', //
  'yml', 'toml', 'conf', 'cfg', 'properties', 'sql', 'gpx', 'ics', 'vcf', //
  'css', 'js', 'py', 'java', 'kt', 'dart', 'c', 'cpp', 'h', 'sh', 'bat', //
};
bool isWordsFile(String name) =>
    _words.contains(name.toLowerCase().split('.').last);

const _byMime = {
  'application/pdf': 'pdf',
  'application/epub+zip': 'epub',
  'application/zip': 'zip',
  'application/vnd.rar': 'rar',
  'application/x-rar-compressed': 'rar',
  'application/x-7z-compressed': '7z',
  'application/x-fictionbook+xml': 'fb2',
  'application/vnd.oasis.opendocument.text': 'odt',
  'application/vnd.oasis.opendocument.spreadsheet': 'ods',
  'application/vnd.oasis.opendocument.presentation': 'odp',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation':
      'pptx',
  'application/vnd.ms-powerpoint': 'ppt',
  'application/x-mobipocket-ebook': 'mobi',
  'application/vnd.amazon.ebook': 'azw3',
  'application/vnd.amazon.mobi8-ebook': 'azw3',
  'application/xapk-package-archive': 'xapk',
  'text/csv': 'csv',
  'text/html': 'html',
};

/// Some apps give a file without the end of its name.
String nameWithType(SharedFile f) {
  if (p.extension(f.name).length > 1) return f.name;
  final t = _byMime[f.mime] ?? (f.mime.startsWith('text/') ? 'txt' : null);
  return t == null ? f.name : '${f.name}.$t';
}

class GuestScreen extends StatefulWidget {
  final SharedData data;

  /// The file of a note it was opened from: its place is kept.
  final (Node, Attachment)? of;
  const GuestScreen(this.data, {super.key, this.of});

  @override
  State<GuestScreen> createState() => _GuestScreenState();
}

class _GuestScreenState extends State<GuestScreen> {
  late final Vault _vault = context.vault;
  late final PlatformServices _services = context.services;
  late final Node _node = _vault.addGuest(
    p.basenameWithoutExtension(widget.data.files.first.name),
  );
  bool _started = false, _ready = false, _kept = false;

  /// The files go on to be kept another way.
  bool _handed = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_fill());
  }

  @override
  void dispose() {
    if (!_kept) {
      final np = NowPlaying.instance;
      if (_node.attachments.any((a) => a.id == np.current?.id)) {
        unawaited(np.stop());
      }
      unawaited(_vault.dropGuest(_node));
    }
    doneReadingFile(_node);
    if (!_handed) unawaited(widget.data.discard());
    super.dispose();
  }

  Future<void> _fill() async {
    try {
      for (final f in widget.data.files) {
        await _put(f);
      }
    } on FileSystemException catch (e) {
      _error = e.osError?.errorCode == 28
          ? 'На телефоне не хватает места'
          : 'Файл не читается';
    } catch (_) {
      _error = 'Файл не читается';
    }
    if (!mounted) {
      // Left while it was being read: what came after goes too.
      if (!_kept) await _drop();
      return;
    }
    final of = widget.of;
    if (of != null && isStory(_node)) readingFile(_node, of.$1, of.$2.id);
    setState(() => _ready = true);
    if (_error == null && widget.data.files.length == 1) _open();
  }

  Future<void> _drop() async {
    for (final a in [..._node.attachments]) {
      await _vault.store.deleteAttachment(a.id);
    }
  }

  Future<void> _put(SharedFile s) async {
    final f = File(s.path);
    final name = nameWithType(s);
    final media = s.isImage || s.isVideo || s.isAudio;
    final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
    if (!media && looksLikeBox(name) && !looksLikeBook(name)) {
      if (await _comic(f, name)) return;
    } else if (!media &&
        !looksLikeTable(name) &&
        (looksLikeBook(name) ||
            _words.contains(ext) ||
            s.mime.startsWith('text/'))) {
      if (!mounted) return;
      if (await bookInto(
        context,
        _node,
        f,
        looksLikeBook(name) ? name : '$name.txt',
      )) {
        return;
      }
    }
    await _vault.addFileAttachment(
      _node,
      f,
      kind: s.isImage
          ? AttachmentKind.image
          : s.isVideo
          ? AttachmentKind.video
          : s.isAudio
          ? AttachmentKind.audio
          : kindOfName(name),
      name: name,
    );
  }

  /// Pages in an archive: chapters to read. False = it is not a comic.
  Future<bool> _comic(File f, String name) async {
    final temp = await _services.tempDir();
    final boxes = unboxer(_services, temp);
    final found = await scanFolder(temp, given: [(f, name)], boxes: boxes);
    if (found == null ||
        found.groups.any((g) => g.kind != FoundKind.chapters)) {
      return false;
    }
    if (found.groups.isEmpty) return false;
    final title = found.groups.first.title;
    await takeIn(_vault, found, null, temp, title: _node, boxes: boxes);
    if (chaptersOf(_node).isEmpty) return false;
    _node.data['template'] = 'title';
    if (title.trim().isNotEmpty) _node.title = title;
    return true;
  }

  bool get _comics => chaptersOf(_node).isNotEmpty;

  void _open() {
    if (_comics) {
      unawaited(readManga(context, _node));
    } else if (isStory(_node)) {
      unawaited(openReader(context, _node));
    } else if (_node.attachments.firstOrNull case final a?) {
      if (_canShow(a)) _show(a);
    }
  }

  bool _canShow(Attachment a) =>
      a.kind != AttachmentKind.file ||
      isPdf(a) ||
      looksLikeTable(a.name) ||
      looksLikeBox(a.name);

  void _show(Attachment a) => openAnyMedia(
    context,
    [for (final x in _node.attachments) (_node, x)],
    (_node, a),
  );

  Future<void> _keep() async {
    final r = await pickFolder(context, _vault, title: 'Куда сохранить?');
    if (r == null || !r.$1 || !mounted) return;
    _kept = true;
    await _vault.keepGuest(_node, r.$2);
    if (!mounted) return;
    final nav = Navigator.of(context);
    final top = nav.context;
    nav.pop();
    if (top.mounted) await openNode(top, _node);
  }

  Future<void> _elsewhere() async {
    _handed = true;
    final d = SharedData(
      files: [
        for (final f in widget.data.files)
          SharedFile(f.path, nameWithType(f), f.mime),
      ],
    );
    final nav = Navigator.of(context);
    final top = nav.context;
    nav.pop();
    if (top.mounted) await receiveShared(top, d);
  }

  @override
  Widget build(BuildContext context) {
    final files = _node.attachments;
    final whole = _comics || isStory(_node);
    return Scaffold(
      appBar: AppBar(title: const Text('Просмотр')),
      body: !_ready
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Открываю…'),
                ],
              ),
            )
          : ListView(
              children: [
                ListTile(
                  leading: Icon(Icons.info_outline, color: context.accent),
                  title: Text(_error ?? 'В Notty пока не сохранено'),
                  subtitle: Text(
                    _error == null
                        ? 'Закроете это окно — здесь ничего не останется, '
                              'сам файл лежит, где лежал'
                        : 'Можно попробовать сохранить его как файл',
                  ),
                ),
                if (whole)
                  ListTile(
                    key: const Key('guestRead'),
                    leading: const Icon(Icons.auto_stories),
                    title: Text(_node.displayTitle),
                    subtitle: Text(
                      _comics
                          ? chaptersWord(chaptersOf(_node).length)
                          : 'открыть и читать дальше',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _open,
                  )
                else
                  for (final a in files)
                    ListTile(
                      key: Key('guestFile_${a.id}'),
                      leading: Icon(iconOf(a)),
                      title: Text(a.name),
                      subtitle: Text(
                        '${formatSize(a.size)}'
                        '${_canShow(a) ? '' : ' · здесь такой не читается, откроется в другом приложении'}',
                      ),
                      onTap: () => _show(a),
                    ),
              ],
            ),
      bottomNavigationBar: !_ready
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('guestElse'),
                        onPressed: _elsewhere,
                        child: const Text('В заметку…'),
                      ),
                    ),
                    if (_error == null) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('guestKeep'),
                          icon: const Icon(Icons.save_alt),
                          label: const Text('Сохранить'),
                          onPressed: _keep,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}
