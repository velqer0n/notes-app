import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/image_size.dart';
import '../data/models.dart';
import '../data/page_words.dart';
import '../data/pdf_pages.dart' show jpegPage;
import '../data/translate_text.dart';
import '../data/vault.dart';
import '../services/background_work.dart';
import '../services/burn_words.dart';
import '../services/comic_words.dart';
import '../services/extra_part.dart';
import '../services/light_translator.dart' show LightPart;
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'manga/comic_words_ui.dart' show photoWords;
import 'manga/page_words_screen.dart';
import 'parts.dart';
import 'smart_choice.dart';
import 'theme.dart';
import 'widgets/media_grid.dart' show MediaItem;
import 'widgets/picture_file.dart';

/// One photo to translate. [node]: the note it lies in; the result is kept
/// beside it.
class PhotoIn {
  final String name;
  final Future<Uint8List> Function() bytes;
  final Node? node;
  PhotoIn(this.name, this.bytes, {this.node});

  PhotoState state = PhotoState.waits;
  List<PageBubble> words = const [];
  String lang = '';

  /// With the translation drawn in, .jpg.
  Uint8List? made;

  /// The attachment the result lies in, beside the original.
  String? kept;
}

enum PhotoState {
  waits('ждёт'),
  works('перевожу…'),
  done('переведено'),
  empty('надписей не нашлось'),
  same('уже на этом языке'),
  lacks('нет файлов этого языка'),
  bad('не открылось');

  final String label;
  const PhotoState(this.label);
}

/// Translates photos one after another, on the phone alone.
class PhotosJob extends ChangeNotifier {
  final Vault vault;
  final PlatformServices services;
  final List<PhotoIn> photos;

  /// '' = by the letters of each photo.
  String from, to;
  bool smart;
  PhotosJob(
    this.vault,
    this.services,
    this.photos, {
    required this.from,
    required this.to,
    required this.smart,
  });

  WorkTask? _task;
  bool _stop = false;
  bool get running => _task?.running ?? false;
  void stop() => _stop = true;

  /// The language whose files are to be got, if any.
  String? get lacks => photos
      .where((x) => x.state == PhotoState.lacks)
      .map((x) => x.lang)
      .firstOrNull;

  Future<void> run({bool anew = false}) async {
    if (running) return;
    _stop = false;
    for (final x in photos) {
      if (anew || x.state != PhotoState.done) x.state = PhotoState.waits;
    }
    final work = BackgroundWork.instance;
    final t = _task = work.start(services, 'Перевожу фото', onStop: stop);
    notifyListeners();
    WordsMaker? m;
    try {
      await work.turn(t);
      m = WordsMaker.open(services)
          ?.on(services, vault.settings.views['translator']);
      for (final (i, x) in photos.indexed) {
        if (_stop || vault.isDisposed || m == null) break;
        if (x.state != PhotoState.waits) continue;
        x.state = PhotoState.works;
        work.update(
          t,
          line: '${i + 1} из ${photos.length}',
          progress: i / photos.length,
        );
        notifyListeners();
        try {
          await _one(m, x);
        } catch (_) {
          x.state = PhotoState.bad;
        }
        if (x.state == PhotoState.works) x.state = PhotoState.waits;
        notifyListeners();
      }
    } finally {
      await m?.close();
      final done = photos.where((x) => x.state == PhotoState.done).length;
      work.finish(
        t,
        result: [
          if (_stop) 'Остановлено.',
          'Переведено фото: $done из ${photos.length}',
          if (photos.any((x) => x.kept != null)) '— лежат в тех же заметках',
          if (lacks case final l?)
            '. Не скачан перевод: ${translateLangs[l]?.toLowerCase() ?? l}',
        ].join(' '),
      );
      notifyListeners();
    }
  }

  Future<void> _one(WordsMaker m, PhotoIn x) async {
    final b = await x.bytes();
    final small = await _plain(b);
    final page = await readable(small, imageSize(small)!);
    if (page == null) {
      x.state = PhotoState.bad;
      return;
    }
    final l = await m.read(page, from: from.isEmpty ? null : from);
    if (_stop) return;
    if (l.isEmpty) {
      x.state = PhotoState.empty;
      return;
    }
    x.lang = from.isNotEmpty ? from : WordsMaker.langOf(l) ?? 'en';
    if (x.lang == to) {
      x.state = PhotoState.same;
      return;
    }
    if (!smart) {
      final part = LightPart.of(x.lang, to);
      await part.look(services);
      if (!part.ready) {
        x.state = PhotoState.lacks;
        return;
      }
    }
    await m.translate(l, from: x.lang, to: to, smart: smart, stop: () => _stop);
    if (_stop) return;
    x.words = l;
    await draw(x, small);
    x.state = PhotoState.done;
    if (x.node != null) await keep(x);
  }

  /// The photo upright and of a common kind: an .avif or a photo lying on
  /// its side would come out other than its words.
  static Future<Uint8List> _plain(Uint8List b) async =>
      (await jpegPage(b, side: 4096)).bytes;

  Future<void> draw(PhotoIn x, [Uint8List? plain]) async {
    final b = plain ?? await _plain(await x.bytes());
    x.made = await pageWithWords(b, imageSize(b)!, x.words);
  }

  /// Beside the original, once; put right later, it is the same file anew.
  Future<void> keep(PhotoIn x) async {
    final n = vault.isDisposed ? null : vault.get(x.node!.id);
    if (n == null || x.made == null) return;
    final f = File('${(await services.tempDir()).path}/made_${newId()}.jpg');
    try {
      await f.writeAsBytes(x.made!);
      final was = x.kept;
      if (was != null && await vault.replaceAttachmentFile(n, was, f)) return;
      x.kept = (await vault.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.image,
        name: madeName(x.name),
      )).id;
    } finally {
      if (await f.exists()) await f.delete();
    }
  }
}

String madeName(String name) =>
    '${p.basenameWithoutExtension(name)}, перевод.jpg';

/// «Перевести с фото» of the translator: a photo of the phone or of the
/// camera, one or several.
Future<void> translateFromPhone(
  BuildContext context, {
  String from = '',
  String to = 'ru',
}) async {
  final camera = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('Перевод с фото'),
            subtitle: Text(
              'Читает и переводит прямо на телефоне, без интернета. '
              'Фото никуда не отправляется',
            ),
          ),
          ListTile(
            key: const Key('trGallery'),
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Из галереи телефона'),
            subtitle: const Text('Можно несколько сразу'),
            onTap: () => Navigator.pop(c, false),
          ),
          ListTile(
            key: const Key('trCamera'),
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Снять'),
            onTap: () => Navigator.pop(c, true),
          ),
        ],
      ),
    ),
  );
  if (camera == null || !context.mounted) return;
  final s = context.services;
  final files = camera
      ? [?await s.pickImage(camera: true, compress: false)]
      : await s.pickImages(compress: false);
  if (files.isEmpty || !context.mounted) return;
  if (files.length == 1) {
    await photoWords(
      context,
      files.single.readAsBytes,
      from: from,
      to: to,
      onPicture: (png) => savePhotos(s, [(madeName(files.single.path), png)]),
    );
    return;
  }
  await translatePhotos(
    context,
    [for (final f in files) PhotoIn(p.basename(f.path), f.readAsBytes)],
    from: from,
    to: to,
  );
}

/// The chosen photos of the gallery: each result lies beside its original.
Future<void> translateMedia(BuildContext context, List<MediaItem> l) {
  final v = context.vault;
  return translatePhotos(context, [
    for (final (n, a) in l)
      PhotoIn(a.name, () => v.readAttachment(a.id), node: n),
  ]);
}

Future<void> translatePhotos(
  BuildContext context,
  List<PhotoIn> photos, {
  String from = '',
  String to = 'ru',
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) => PhotosWordsScreen(photos, from: from, to: to),
  ),
);

/// Into the gallery of the phone.
/// False: not all of them.
Future<bool> savePhotos(PlatformServices s, List<(String, Uint8List)> l) async {
  var done = 0;
  String? place;
  try {
    for (final (name, b) in l) {
      final f = File('${(await s.tempDir()).path}/out_${newId()}.jpg');
      try {
        await f.writeAsBytes(b);
        place = (await s.saveToDevice(f, name, image: true)).place;
        done++;
      } finally {
        if (await f.exists()) await f.delete();
      }
    }
    Toasts.instance.show(
      done == 1 ? 'Сохранено: $place' : 'Сохранено фото: $done. $place',
    );
    return true;
  } catch (e) {
    Toasts.instance.show('Сохранено фото: $done, дальше не вышло: $e');
    return false;
  }
}

class PhotosWordsScreen extends StatefulWidget {
  final List<PhotoIn> photos;
  final String from, to;
  const PhotosWordsScreen(
    this.photos, {
    super.key,
    this.from = '',
    this.to = 'ru',
  });

  @override
  State<PhotosWordsScreen> createState() => _PhotosWordsScreenState();
}

class _PhotosWordsScreenState extends State<PhotosWordsScreen> {
  late final _job = PhotosJob(
    context.vault,
    context.services,
    widget.photos,
    from: widget.from,
    to: widget.to,
    smart: smartOn(context, from: widget.from, to: widget.to),
  );
  late final _bytes = [for (final x in widget.photos) x.bytes()];

  /// Those of the phone are kept nowhere until they are downloaded.
  bool _saved = false;
  bool get _own => widget.photos.any((x) => x.node != null);

  @override
  void dispose() {
    // Of the phone, there is nowhere to keep them: with the screen closed
    // nobody would see the rest. Those of notes go on by themselves.
    if (!_own) _job.stop();
    super.dispose();
  }

  Future<void> _go() async {
    _job.smart = smartOn(context, from: _job.from, to: _job.to);
    if (context.services.lightTranslator == null) {
      showSnack(context, 'Работает только на телефоне с Android');
      return;
    }
    if (!await partReady(context, ExtraPart.pages) || !mounted) return;
    if (_job.from.isNotEmpty || _job.smart) {
      final ok = _job.smart
          ? await partReady(context, smartPart(context))
          : await translatorReady(context, from: _job.from, to: _job.to);
      if (!ok || !mounted) return;
    }
    _saved = false;
    await _job.run();
    // Which language it is is known only now.
    final lang = _job.lacks;
    if (lang == null || !mounted) return;
    if (await translatorReady(context, from: lang, to: _job.to) && mounted) {
      unawaited(_go());
    }
  }

  Future<void> _save(List<PhotoIn> made) async {
    final ok = await savePhotos(context.services, [
      for (final x in made) (madeName(x.name), x.made!),
    ]);
    if (ok && mounted) setState(() => _saved = true);
  }

  Future<void> _open(PhotoIn x) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PageWordsScreen(
          title: 'Перевод с картинки',
          bytes: x.bytes,
          words: x.words.isEmpty ? null : x.words,
          from: _job.from,
          to: _job.to,
          onSave: (words, from, _) async {
            x
              ..words = words
              ..lang = from
              ..state = words.isEmpty ? PhotoState.empty : PhotoState.done;
            await _job.draw(x);
            _saved = false;
            if (x.node != null) await _job.keep(x);
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _job,
    builder: (context, _) {
      final l = widget.photos;
      final made = [
        for (final x in l)
          if (x.made != null) x,
      ];
      final left = l.where(
        (x) => x.state == PhotoState.waits || x.state == PhotoState.lacks,
      );
      return PopScope(
        canPop: _own || _saved || (made.isEmpty && !_job.running),
        onPopInvokedWithResult: (did, _) async {
          if (did) return;
          if (await confirm(
                context,
                'Закрыть без скачивания?',
                message: 'Переводы этих фото нигде не сохранены',
                ok: 'Закрыть',
                danger: true,
              ) &&
              context.mounted) {
            Navigator.pop(context);
          }
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text('Перевод фото: ${l.length}'),
            actions: [
              if (made.isNotEmpty)
                IconButton(
                  key: const Key('photosSave'),
                  tooltip: 'Скачать переводы на телефон',
                  icon: const Icon(Icons.download),
                  onPressed: () => unawaited(_save(made)),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              if (!_job.running) ...[
                LangLine(
                  'С какого',
                  _job.from,
                  (v) => setState(() => _job.from = v),
                  any: true,
                ),
                LangLine(
                  'На какой',
                  _job.to,
                  (v) => setState(() => _job.to = v),
                ),
                SmartChoice(onChanged: () => mounted ? setState(() {}) : null),
              ],
              if (_own)
                Text(
                  'Перевод ляжет в ту же заметку рядом с оригиналом. Оригинал '
                  'не изменится. Экран можно закрыть',
                  style: TextStyle(color: NColors.textDim),
                ),
              const SizedBox(height: 8),
              if (_job.running)
                OutlinedButton(
                  key: const Key('photosStop'),
                  onPressed: _job.stop,
                  child: const Text('ОСТАНОВИТЬ'),
                )
              else if (left.isNotEmpty)
                FilledButton(
                  key: const Key('photosGo'),
                  onPressed: () => unawaited(_go()),
                  child: Text(
                    left.length == l.length
                        ? 'ПЕРЕВЕСТИ'
                        : 'ПЕРЕВЕСТИ ОСТАЛЬНЫЕ',
                  ),
                ),
              for (final (i, x) in l.indexed) ...[
                const SizedBox(height: 16),
                _photo(i, x),
              ],
            ],
          ),
        ),
      );
    },
  );

  Widget _photo(int i, PhotoIn x) => InkWell(
    key: Key('photo_$i'),
    onTap: _job.running ? null : () => unawaited(_open(x)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${i + 1}. ${x.state.label}',
                style: TextStyle(color: NColors.textDim),
              ),
            ),
            if (x.state == PhotoState.works)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (x.made case final b?)
          pictureOf(b, cacheWidth: 1080, gaplessPlayback: true)
        else
          SizedBox(
            height: 160,
            width: double.infinity,
            child: FutureBuilder(
              future: _bytes[i],
              builder: (_, s) =>
                  s.data == null ? const SizedBox() : _Small(s.data!),
            ),
          ),
      ],
    ),
  );
}

/// The original while it waits, of whatever kind.
class _Small extends StatefulWidget {
  final Uint8List bytes;
  const _Small(this.bytes);

  @override
  State<_Small> createState() => _SmallState();
}

class _SmallState extends State<_Small> {
  late final _made = jpegPage(widget.bytes, side: 700);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _made,
    builder: (_, s) => s.hasError
        ? const Align(
            alignment: Alignment.centerLeft,
            child: Icon(Icons.broken_image_outlined),
          )
        : s.data == null
        ? const SizedBox()
        : Align(
            alignment: Alignment.centerLeft,
            child: Opacity(opacity: 0.6, child: pictureOf(s.data!.bytes)),
          ),
  );
}
