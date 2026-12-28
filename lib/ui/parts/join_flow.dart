import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/natural_sort.dart';
import '../../data/models.dart' show AttachmentKind;
import '../../data/pack_parts.dart';
import '../../data/parts.dart';
import '../../data/phone_folder.dart' show kindOfName;
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../folder_pack_ui.dart' show importFolderFlow;
import '../widgets/attachments_view.dart' show formatSize;
import 'made_file.dart';
import 'split_source.dart' show pollVideo;

/// Whether [files] are parts made by «Разделить»: by their names and ends.
Future<bool> areParts(List<(String name, File file)> files) async {
  var some = false;
  for (final (name, f) in files) {
    if (name.toLowerCase().endsWith('.txt')) continue;
    if (pieceOf(name) == null && await PartMark.ofFile(f) == null) {
      return false;
    }
    some = true;
  }
  return some;
}

/// «Собрать из частей»: what is picked says itself what it is.
Future<void> joinPartsFlow(
  BuildContext context, {
  List<PickedFile>? given,
}) async {
  final services = context.services;
  final files = given ?? await services.pickBig();
  if (files.isEmpty) return;
  var handed = false;
  Future<void> release() async {
    for (final f in files) {
      await f.release();
    }
  }

  try {
    final marks = [for (final f in files) await PartMark.ofFile(f.file)];
    if (!context.mounted) return;
    final Future<File> Function(
      File out,
      void Function(int)? onBytes,
      bool Function()? stopped,
    )
    join;
    final String name;
    final int size;
    var sure = true;
    if (marks.any((m) => m != null)) {
      final set = await PartSet.open([
        for (final (i, f) in files.indexed)
          if (marks[i] != null || !f.name.toLowerCase().endsWith('.txt'))
            f.file,
      ]);
      if (!context.mounted) return;
      final m = set.mark;
      if (m.kind == 'pack') {
        final r = await _packChoice(context, set);
        if (r == null || !context.mounted) return;
        if (r == 'load') {
          handed = true;
          await importFolderFlow(context, null, picked: files);
          return;
        }
      } else if (set.missing.isNotEmpty) {
        throw PartsException('Не хватает: ${set.missingWords}');
      }
      // Rar and 7z come back as zip: these are not made here.
      final was = p.extension(m.name).toLowerCase();
      name = switch (was) {
        '.rar' ||
        '.7z' ||
        '.tar' ||
        '.gz' ||
        '.tgz' ||
        '.bz2' ||
        '.xz' => '${p.basenameWithoutExtension(m.name)}.zip',
        '.cbr' || '.cb7' => '${p.basenameWithoutExtension(m.name)}.cbz',
        _ => m.name,
      };
      size = set.bytes;
      join = (out, onBytes, stopped) => m.kind == 'pack'
          ? joinPack(set, out, onBytes: onBytes, stopped: stopped)
          : set.join(out, onBytes: onBytes, stopped: stopped);
    } else if (files.any((f) => pieceOf(f.name) != null)) {
      final set = await PieceSet.of([for (final f in files) (f.name, f.file)]);
      name = set.name;
      size = set.size;
      sure = set.info != null;
      join = (out, onBytes, stopped) =>
          set.join(out, onBytes: onBytes, stopped: stopped);
    } else if (files.length > 1 &&
        files.every((f) => kindOfName(f.name) == AttachmentKind.video)) {
      files.sort((a, b) => naturalCompare(a.name, b.name));
      if (!await confirm(
        context,
        'Склеить видео в таком порядке?',
        message: [for (final (i, f) in files.indexed) '${i + 1}. ${f.name}']
            .join('\n'),
        ok: 'СКЛЕИТЬ',
      )) {
        return;
      }
      var all = 0;
      for (final f in files) {
        all += await f.file.length();
      }
      name =
          '${p.basenameWithoutExtension(files.first.name).replaceFirst(RegExp(r' - \d+ из \d+$'), '')}.mp4';
      size = all;
      join = (out, onBytes, stopped) async {
        final r = await pollVideo(
          services,
          onBytes,
          stopped,
          () => services.videoJoin([for (final f in files) f.file.path], out),
        );
        if (r == 'ok') return out;
        if (r == 'stopped') throw const PartsStopped();
        throw PartsException(
          r == 'differ'
              ? 'Это видео разного вида: без пересжатия не склеить. Можно в '
                    'редакторе видео'
              : 'Телефон не смог склеить эти видео',
        );
      };
    } else {
      throw const PartsException(
        'Это не части. Выберите все части одного файла сразу',
      );
    }
    if (!context.mounted || !await roomFor(context, size)) return;
    if (!context.mounted) return;
    handed = true;
    final nav = Navigator.of(context);
    unawaited(() async {
      try {
        final f = await partsWork(
          services,
          'Собираю «$name»',
          // Videos are not read back.
          size * 2,
          (tell, stopped) async {
            final dir = await madeFolder(services);
            return join(
              File(p.join(dir.path, safeName(name))),
              (n) => tell('Копирую и сверяю', n),
              stopped,
            );
          },
          said: (_) => sure
              ? 'Собрано: «$name»'
              : 'Собрано: «$name». Подсказки .txt среди частей не было: '
                    'сверить с исходным нельзя',
          after: (task, f) {
            task.actionLabel = 'ЧТО ДЕЛАТЬ';
            task.action = (c) => unawaited(showMade(c, f));
          },
        );
        if (f != null && nav.mounted && BackgroundWork.instance.inFront) {
          await showMade(nav.context, f);
        }
      } finally {
        await release();
      }
    }());
  } on PartsException catch (e) {
    if (context.mounted) showSnack(context, e.message);
  } catch (e) {
    if (context.mounted) showSnack(context, 'Не получилось: $e');
  } finally {
    if (!handed) await release();
  }
}

Future<String?> _packChoice(BuildContext context, PartSet set) {
  final m = set.mark;
  final whole = set.missing.isEmpty;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(m.name),
            subtitle: Text(
              whole
                  ? 'Все части здесь: ${m.of} · ${formatSize(set.bytes)}'
                  : 'Есть ${set.have.length} из ${m.of}. Не хватает: '
                        '${set.missingWords}',
            ),
          ),
          ListTile(
            key: const Key('joinLoad'),
            leading: const Icon(Icons.download),
            title: const Text('Загрузить в Notty'),
            subtitle: whole
                ? null
                : const Text('остальные части можно догрузить потом'),
            onTap: () => Navigator.pop(c, 'load'),
          ),
          ListTile(
            key: const Key('joinOne'),
            enabled: whole,
            leading: const Icon(Icons.join_full),
            title: const Text('Собрать в один файл .notty'),
            subtitle: whole ? null : const Text('нужны все части'),
            onTap: () => Navigator.pop(c, 'one'),
          ),
        ],
      ),
    ),
  );
}
