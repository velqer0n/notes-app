/// «Скачать»: chosen chapters of a comic or parts of a book saved into the
/// phone's Download/Notty, each by itself or all in one file.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../data/epub_write.dart';
import '../data/manga.dart';
import '../data/manga_archive.dart' show safeFileName;
import '../data/models.dart';
import '../data/page_fix.dart' show chapterFile;
import '../data/page_zip.dart';
import '../data/phone_folder.dart' show sealed;
import '../data/story.dart';
import '../data/vault.dart';
import '../data/translate_text.dart' show translateLangs;
import '../services/background_work.dart';
import '../services/burn_words.dart';
import '../services/platform_services.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'pdf_export.dart';
import 'theme.dart';
import 'widgets/attachments_view.dart' show formatSize;

/// «Кит — Глава 3.cbz»; the end is never the part that is cut off.
String chapterFileName(String title, String label, String ext) {
  final t = safeFileName(title), l = safeFileName(label);
  final short = t.length > 50 ? t.substring(0, 50).trim() : t;
  return '${[short, l].where((x) => x.isNotEmpty).join(' — ')}$ext';
}

/// Names that are taken already get a number.
String _own(String name, Set<String> taken) {
  final dot = name.lastIndexOf('.');
  var out = name;
  for (var i = 2; !taken.add(out.toLowerCase()); i++) {
    out = '${name.substring(0, dot)} ($i)${name.substring(dot)}';
  }
  return out;
}

class _Stopped implements Exception {
  const _Stopped();
}

/// One after another in the background; the note may be left.
Future<void> _save(
  PlatformServices s,
  Vault v,
  String title,
  int count,
  Future<SavedFile> Function(int i, void Function(String line) say) one,
) async {
  var stop = false;
  final work = BackgroundWork.instance;
  final t = work.start(s, title, onStop: () => stop = true);
  final done = <SavedFile>[];
  var failed = 0, stopped = false;
  String? why;
  for (var i = 0; i < count; i++) {
    if (stop || v.isDisposed) {
      stopped = true;
      break;
    }
    void say(String line) {
      if (stop) throw const _Stopped();
      work.update(
        t,
        line: count > 1 ? '${i + 1} из $count · $line' : line,
        progress: count > 1 ? i / count : null,
      );
    }

    try {
      done.add(await one(i, say));
    } on _Stopped {
      stopped = true;
      break;
    } on SaveError catch (e) {
      failed++;
      why ??= e.message;
    } catch (_) {
      failed++;
      why ??= 'файл не записался';
    }
  }
  final first = done.firstOrNull;
  if (first != null && first.uri.isNotEmpty) {
    t.actionLabel = 'ОТКРЫТЬ';
    t.action = (_) => unawaited(s.openSaved(first));
  }
  work.finish(
    t,
    result: [
      if (done.length == 1)
        'Сохранено «${first!.name}»'
      else if (done.isNotEmpty)
        'Сохранено файлов: ${done.length}',
      if (first != null) 'Где: ${first.place}',
      if (failed > 0) 'Не сохранилось: $failed ($why)',
      if (stopped) 'Остановлено',
    ].join('\n'),
    failed: failed > 0,
  );
}

Future<void> _room(PlatformServices s, int need) async {
  final free = await s.freeSpace();
  if (free != null && free < need + (50 << 20)) {
    throw SaveError(
      'мало места: нужно ${formatSize(need)}, свободно ${formatSize(free)}',
    );
  }
}

/// Makes a file aside, saves it and takes it away.
Future<SavedFile> _made(
  PlatformServices s,
  String name,
  Future<void> Function(File f) make,
) async {
  final f = File('${(await s.tempDir()).path}/save_${newId()}');
  try {
    await make(f);
    return await s.saveToDevice(f, name, image: false);
  } finally {
    if (await f.exists()) await f.delete();
  }
}

// ------------------------------------------------------------------- comics

/// Whether each goes by itself, and the language of the translation to be
/// drawn in; null: thought better of it.
Future<({bool apart, String? words})?> _how(
  BuildContext context,
  int count,
  int bytes,
  String? lang,
) {
  var words = false;
  return showModalBottomSheet<({bool apart, String? words})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: StatefulBuilder(
          builder: (c, set) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('Скачать: ${chapterCount(count)}'),
                subtitle: Text(formatSize(bytes)),
              ),
              if (lang != null)
                SwitchListTile(
                  key: const Key('saveWords'),
                  title: const Text('С переводом на страницах'),
                  subtitle: Text(
                    '${translateLangs[lang]}, как в читалке. Это дольше, а '
                    'страницы с надписями станут JPEG',
                  ),
                  value: words,
                  onChanged: (on) => set(() => words = on),
                ),
              ListTile(
                key: const Key('saveApart'),
                leading: const Icon(Icons.file_copy_outlined),
                title: Text(count == 1 ? 'Файлом' : 'Каждую отдельным файлом'),
                subtitle: const Text('.cbz — открывается в любой читалке'),
                onTap: () =>
                    Navigator.pop(c, (apart: true, words: words ? lang : null)),
              ),
              if (count > 1)
                ListTile(
                  key: const Key('saveTogether'),
                  leading: const Icon(Icons.folder_zip_outlined),
                  title: const Text('Одним архивом'),
                  subtitle: const Text('.zip, внутри главы по порядку'),
                  onTap: () => Navigator.pop(c, (
                    apart: false,
                    words: words ? lang : null,
                  )),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

String chapterCount(int n) => '$n ${manyWord(n, 'глава', 'главы', 'глав')}';

Future<void> saveChapters(
  BuildContext context,
  Node n,
  List<Chapter> chosen,
) async {
  final v = context.vault;
  final s = context.services;
  final l = [
    for (final c in chosen)
      if (chapterFile(n, c) case final a?) (c, a),
  ];
  if (l.isEmpty) {
    showSnack(context, 'Страниц этих глав нет на телефоне: они в архиве');
    return;
  }
  final bytes = l.fold(0, (x, c) => x + c.$2.size);
  // The one shown, or any there is.
  final shown = n.data['wordsLang'];
  bool has(String x) => l.any((c) => c.$1.words.containsKey(x));
  final lang = shown is String && has(shown)
      ? shown
      : translateLangs.keys.where(has).firstOrNull;
  final how = l.length == 1 && lang == null
      ? (apart: true, words: null)
      : await _how(context, l.length, bytes, lang);
  if (how == null) return;
  final (:apart, :words) = how;
  final title = n.displayTitle;
  final taken = <String>{};
  final names = [
    for (final (c, _) in l)
      _own(chapterFileName(title, c.label, '.cbz'), taken),
  ];
  if (apart) {
    await _save(s, v, 'Скачиваю главы', l.length, (i, say) async {
      final a = l[i].$2;
      say('«${l[i].$1.label}»');
      await _room(s, a.size);
      if (words != null && l[i].$1.words.containsKey(words)) {
        return _made(
          s,
          names[i],
          (f) => chapterWithWords(
            v,
            l[i].$1,
            words,
            f,
            step: (p, of) => say('«${l[i].$1.label}» · страница $p из $of'),
          ),
        );
      }
      return await s.saveSealed(
            v.store.attachmentFile(a.id),
            v.rawKey,
            names[i],
          ) ??
          await _made(s, names[i], (f) => v.exportAttachment(a.id, f));
    });
    return;
  }
  await _save(s, v, 'Скачиваю главы', 1, (_, say) async {
    say('собираю архив');
    // The archive lies here whole before it is copied out.
    await _room(s, bytes * 2);
    final name = chapterFileName(title, chapterCount(l.length), '.zip');
    return _made(s, name, (f) async {
      final z = await ZipOut.create(f);
      final wide = '${l.length}'.length;
      var whole = false;
      try {
        for (final (i, (c, a)) in l.indexed) {
          say('${i + 1} из ${l.length} · «${c.label}»');
          final entry =
              '${'${i + 1}'.padLeft(wide, '0')} ${safeFileName(c.label)}.cbz';
          if (words != null && c.words.containsKey(words)) {
            final t = File('${f.path}_$i');
            try {
              await chapterWithWords(
                v,
                c,
                words,
                t,
                step: (p, of) => say(
                  '${i + 1} из ${l.length} · «${c.label}» · страница $p из $of',
                ),
              );
              await z.addFile(entry, t);
            } finally {
              if (await t.exists()) await t.delete();
            }
            continue;
          }
          final src = sealed(v, a.id);
          final size = await src.length();
          Stream<Uint8List> pieces() async* {
            for (var at = 0; at < size; at += 1 << 20) {
              yield await src.read(at, 1 << 20);
            }
          }

          await z.addStream(ZipEntry(entry, 0, size, size, 0, false), pieces());
        }
        whole = true;
      } finally {
        await z.close(whole: whole);
        SealedSource.forget();
      }
      say('сохраняю архив');
    });
  });
}

/// Gives the chapters to another app, each a file of its own.
Future<void> shareChapters(
  BuildContext context,
  Node n,
  List<Chapter> chosen,
) async {
  final v = context.vault;
  final s = context.services;
  final l = [
    for (final c in chosen)
      if (chapterFile(n, c) case final a?) (c, a),
  ];
  if (l.isEmpty) {
    showSnack(context, 'Страниц этих глав нет на телефоне: они в архиве');
    return;
  }
  final bytes = l.fold(0, (x, c) => x + c.$2.size);
  if (bytes > 200 << 20) {
    Toasts.instance.show('Готовлю ${formatSize(bytes)}, подождите');
  }
  try {
    await _room(s, bytes);
    final dir = await s.tempDir();
    final taken = <String>{};
    final files = <File>[];
    for (final (c, a) in l) {
      final name = _own(
        chapterFileName(n.displayTitle, c.label, '.cbz'),
        taken,
      );
      final f = File('${dir.path}/$name');
      await v.exportAttachment(a.id, f);
      files.add(f);
    }
    await (files.length == 1 ? s.shareFile(files.single) : s.shareFiles(files));
  } on SaveError catch (e) {
    Toasts.instance.show('Не поделиться: ${e.message}');
  }
}

// -------------------------------------------------------------------- books

enum _Kind {
  epub('EPUB', 'книга с картинками, для любой читалки'),
  txt('TXT', 'только текст'),
  pdf('PDF', 'с картинками, для печати');

  final String title, about;
  const _Kind(this.title, this.about);
}

/// The parts of a story to be saved; [on]: ticked already.
class SavePartsScreen extends StatefulWidget {
  final Node node;
  final Set<String> on;
  const SavePartsScreen(this.node, {super.key, this.on = const {}});

  @override
  State<SavePartsScreen> createState() => _SavePartsScreenState();
}

Future<void> openSaveParts(
  BuildContext context,
  Node node, {
  Set<String> on = const {},
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(builder: (_) => SavePartsScreen(node, on: on)),
);

class _SavePartsScreenState extends State<SavePartsScreen> {
  // Kept while the app runs.
  static _Kind _kind = _Kind.epub;
  static bool _together = true;
  late final _parts = storyParts(widget.node);
  late final _vols = {for (final v in volumesOf(widget.node)) v.id: v.name};
  late final _on = {...widget.on};

  void _flip(Iterable<String> ids) => setState(
    () => _on.containsAll(ids) ? _on.removeAll(ids) : _on.addAll(ids),
  );

  /// From the first ticked to the last.
  void _between() => setState(() {
    final a = _parts.indexWhere((s) => _on.contains(s.id));
    final b = _parts.lastIndexWhere((s) => _on.contains(s.id));
    _on.addAll([for (final s in _parts.sublist(a, b + 1)) s.id]);
  });

  bool get _gap {
    final a = _parts.indexWhere((s) => _on.contains(s.id));
    final b = _parts.lastIndexWhere((s) => _on.contains(s.id));
    return a >= 0 && b - a + 1 > _on.length;
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    var vol = '';
    for (final (i, s) in _parts.indexed) {
      if (s.vol != vol) {
        vol = s.vol;
        final ids = [
          for (final x in _parts)
            if (x.vol == s.vol) x.id,
        ];
        final n = ids.where(_on.contains).length;
        if (_vols[vol] case final name?) {
          rows.add(
            CheckboxListTile(
              key: Key('saveVol_$vol'),
              controlAffinity: ListTileControlAffinity.leading,
              tristate: true,
              value: n == 0
                  ? false
                  : n == ids.length
                  ? true
                  : null,
              onChanged: (_) => _flip(ids),
              title: Text(
                name,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          );
        }
      }
      rows.add(
        CheckboxListTile(
          key: Key('savePart_$i'),
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
          value: _on.contains(s.id),
          onChanged: (_) => _flip([s.id]),
          title: Text(partName(i, s)),
          subtitle: Text(s.isBlank ? 'пусто' : wordsLabel(s.words)),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Скачать главы'),
        actions: [
          IconButton(
            key: const Key('savePartsAll'),
            tooltip: _on.length == _parts.length
                ? 'Снять выделение'
                : 'Выбрать все',
            icon: Icon(
              _on.length == _parts.length ? Icons.deselect : Icons.select_all,
            ),
            onPressed: () => _flip([for (final s in _parts) s.id]),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (_, i) => rows[i],
            ),
          ),
          Material(
            color: NColors.panel,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_gap)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          key: const Key('savePartsBetween'),
                          onPressed: _between,
                          child: const Text('ВЫБРАТЬ ВСЁ МЕЖДУ'),
                        ),
                      ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final k in _Kind.values)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                key: Key('saveKind_${k.name}'),
                                label: Text(k.title),
                                selected: _kind == k,
                                onSelected: (_) => setState(() => _kind = k),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      _kind.about,
                      style: TextStyle(color: NColors.textDim, fontSize: 13),
                    ),
                    if (_on.length > 1)
                      SwitchListTile(
                        key: const Key('savePartsTogether'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Всё в одном файле'),
                        subtitle: Text(
                          _together
                              ? _kind == _Kind.epub
                                    ? 'с оглавлением по главам'
                                    : 'главы идут подряд'
                              : 'сейчас у каждой главы будет свой файл',
                        ),
                        value: _together,
                        onChanged: (x) => setState(() => _together = x),
                      ),
                    const SizedBox(height: 4),
                    FilledButton.icon(
                      key: const Key('savePartsGo'),
                      icon: const Icon(Icons.download),
                      label: Text(
                        _on.isEmpty
                            ? 'Выберите главы'
                            : 'Скачать: ${chapterCount(_on.length)}',
                      ),
                      onPressed: _on.isEmpty ? null : _go,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _go() {
    unawaited(
      saveParts(
        context.vault,
        context.services,
        widget.node,
        _on,
        kind: _kind.name,
        together: _together,
      ),
    );
    Navigator.pop(context);
  }
}

/// [kind]: epub, txt or pdf.
Future<void> saveParts(
  Vault v,
  PlatformServices s,
  Node node,
  Set<String> ids, {
  required String kind,
  required bool together,
}) async {
  final title = node.displayTitle;
  final all = storyParts(node);
  // Ready for a file: names given, no marks in the text.
  final parts = [
    for (final x in storyForExport(node).sections)
      if (ids.contains(x.id)) x,
  ];
  if (parts.isEmpty) return;
  // A volume is named over the first chosen part of it, chosen or not was
  // the one it begins with.
  final names = {for (final x in volumesOf(node)) x.id: x.name};
  var vol = '';
  for (final x in parts) {
    final own = x.title.split('\n').last;
    final head = x.vol != vol && names[x.vol] != null;
    vol = x.vol;
    x.title = head ? '${names[vol]}\n$own' : own;
  }
  String label(Section x) {
    final i = all.indexWhere((y) => y.id == x.id);
    // By the number they lie in their order in the folder too.
    final no = '${i + 1}'.padLeft('${all.length}'.length, '0');
    final name = partName(i, all[i]);
    return RegExp(r'\d').hasMatch(name) ? name : '$no $name';
  }

  Future<SavedFile> one(String name, String head, List<Section> l) =>
      _made(s, '$name.$kind', (f) async {
        switch (kind) {
          case 'txt':
            await f.writeAsString(
              [
                if (l.length > 1) title,
                for (final x in l)
                  [
                    x.title,
                    x.text.trim(),
                  ].where((t) => t.isNotEmpty).join('\n\n'),
              ].join('\n\n\n'),
            );
          case 'pdf':
            final n = node.clone()
              ..title = head
              ..text = ''
              ..sections = l;
            n.data.remove('vols');
            await buildPdf(
              v,
              [('', n)],
              f,
              title: head,
              fonts: await PdfFonts.load(),
            );
          default:
            await writeEpub(
              f,
              title: head,
              id: 'notty-${node.id}-${l.first.id}-${l.length}',
              parts: l,
              picture: (ref) async {
                try {
                  return await v.readAttachment(ref);
                } catch (_) {
                  return null;
                }
              },
            );
        }
      });

  if (parts.length == 1 || !together) {
    final taken = <String>{};
    await _save(s, v, 'Скачиваю главы', parts.length, (i, say) {
      final x = parts[i];
      final l = label(x);
      say('«$l»');
      // Its volume stood over the first of them only.
      x.title = x.title.split('\n').last;
      final name = _own(chapterFileName(title, l, '.$kind'), taken);
      return one(
        name.substring(0, name.length - kind.length - 1),
        '$title — ${x.title}',
        [x],
      );
    });
    return;
  }
  await _save(s, v, 'Скачиваю главы', 1, (_, say) {
    say('собираю файл: ${chapterCount(parts.length)}');
    final name = parts.length == all.length
        ? chapterFileName(title, '', '')
        : chapterFileName(title, chapterCount(parts.length), '');
    return one(name, title, parts);
  });
}
