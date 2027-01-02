/// «Голос в текст»: a new record straight into the note, and the words of a
/// sound or a video that is in it already.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/lyrics.dart';
import '../data/models.dart';
import '../data/speech_text.dart';
import '../data/translate_text.dart' show translateLangs;
import '../services/background_work.dart';
import '../services/speech_store.dart';
import 'app_scope.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';
import 'ocr.dart' show appendToNote, showFoundText;
import 'widgets/attachments_view.dart' show decryptToTemp, formatSize;

/// Whether the network is on the phone; offers to get it when it is not.
Future<bool> speechReady(BuildContext context, [String lang = 'ru']) async {
  final services = context.services;
  final store = SpeechStore.of(lang);
  await store.look(services);
  if (store.ready) return true;
  if (!context.mounted) return false;
  if (store.loading) {
    showSnack(context, 'Ещё скачивается, внизу видно сколько осталось');
    return false;
  }
  final ok = await confirm(
    context,
    'Скачать распознавание?',
    message:
        '${store.title}: один раз, ${formatSize(store.bytes)}. Дальше '
        'работает без интернета, записи никуда не отправляются. Знаки '
        'ставит само. Другие языки скачивать не нужно.',
    ok: 'СКАЧАТЬ',
    no: 'НЕТ',
  );
  if (ok) unawaited(store.install(services));
  return false;
}

/// A record just made: its words, to look over and put into the note.
Future<void> recordToNote(BuildContext context, Node node, File record) async {
  final r = await listenTo(context, record);
  if (r != null && context.mounted) await _offer(context, node, r);
}

/// The words of [a], waited for; null: none, stopped or not possible yet.
Future<List<Spoken>?> hearWords(BuildContext context, Attachment a) async {
  final lang = await _whatTongue(context);
  if (lang == null || !context.mounted) return null;
  if (!await speechReady(context, lang) || !context.mounted) return null;
  final f = await decryptToTemp(context, a);
  if (!context.mounted) return null;
  final r = await listenTo(context, f, lang: lang);
  if (r != null && r.isEmpty && context.mounted) {
    showSnack(context, 'Слов не слышно');
    return null;
  }
  return r;
}

/// What is spoken in a sound that came from somewhere; null: changed my mind.
/// What was chosen last is first, and it is seen what is on the phone.
Future<String?> _whatTongue(BuildContext context) async {
  final services = context.services, app = context.app;
  final last = context.vault.settings.views['tongue'];
  for (final s in SpeechStore.all) {
    await s.look(services);
  }
  if (!context.mounted) return null;
  final langs = translateLangs.keys.toList()
    ..sort((a, b) => (a == last ? 0 : 1) - (b == last ? 0 : 1));
  final got = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('На каком языке говорят?')),
            for (final l in langs)
              ListTile(
                key: Key('tongue_$l'),
                leading: const Icon(Icons.record_voice_over_outlined),
                title: Text(translateLangs[l]!),
                subtitle: SpeechStore.of(l).ready
                    ? null
                    : Text('Скачать ${formatSize(SpeechStore.of(l).bytes)}'),
                trailing: SpeechStore.of(l).ready
                    ? Icon(Icons.check, color: c.accent)
                    : const Icon(Icons.download),
                onTap: () => Navigator.pop(c, l),
              ),
          ],
        ),
      ),
    ),
  );
  if (got != null) app.keepView('tongue', got);
  return got;
}

/// The words of [sound], waited for under a window.
Future<List<Spoken>?> listenTo(
  BuildContext context,
  File sound, {
  String lang = 'ru',
}) async {
  final services = context.services;
  final at = ValueNotifier(0.0);
  var stop = false;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          key: const Key('hearing'),
          title: const Text('Перевожу в текст'),
          content: ValueListenableBuilder(
            valueListenable: at,
            builder: (_, v, _) =>
                LinearProgressIndicator(value: v == 0 ? null : v),
          ),
          actions: [
            TextButton(onPressed: () => stop = true, child: const Text('СТОП')),
          ],
        ),
      ),
    ),
  );
  List<Spoken>? r;
  String? why;
  try {
    r = await SpeechStore.of(lang).hear(
      services,
      sound,
      lang: lang,
      progress: (v) => at.value = v,
      stopped: () => stop,
    );
  } catch (e) {
    why = 'Не получилось: $e';
  }
  if (!context.mounted) return null;
  Navigator.of(context, rootNavigator: true).pop();
  if (r == null) {
    showSnack(context, why ?? (stop ? 'Остановлено' : 'В файле нет звука'));
  }
  return r;
}

Future<void> _offer(BuildContext context, Node node, List<Spoken> r) async {
  final text = await showFoundText(
    context,
    spokenText(r),
    none: 'Слов не слышно. Попробуйте говорить ближе к телефону.',
  );
  if (text == null || text.isEmpty || !context.mounted) return;
  await appendToNote(context, node, text);
  if (context.mounted) showSnack(context, 'Текст добавлен в заметку');
}

/// The words of a sound or a video of the note. It may be long, so it goes
/// on behind while other things are done; the words of a sound are also kept
/// with it, line by line in time.
Future<void> attachmentToText(
  BuildContext context,
  Node node,
  Attachment a,
) async {
  final lang = await _whatTongue(context);
  if (lang == null || !context.mounted) return;
  if (!await speechReady(context, lang) || !context.mounted) return;
  final vault = context.vault;
  final services = context.services;
  final work = BackgroundWork.instance;
  if (work.tasks.any((t) => t.running && t.title.startsWith(_title))) {
    showSnack(context, 'Сначала закончу с предыдущей записью');
    return;
  }
  var stop = false;
  final t = work.start(
    services,
    '$_title: ${a.name}',
    onStop: () => stop = true,
  );
  try {
    final f = await decryptToTemp(context, a);
    final r = await SpeechStore.of(lang).hear(
      services,
      f,
      lang: lang,
      progress: (v) =>
          work.update(t, line: '${(v * 100).round()} %', progress: v),
      stopped: () => stop || vault.isDisposed,
    );
    if (r == null) {
      work.finish(
        t,
        result: stop ? 'Остановлено' : 'В файле нет звука',
        failed: !stop,
      );
      return;
    }
    if (r.isEmpty) {
      work.finish(t, result: 'Слов не слышно');
      return;
    }
    final n = vault.isDisposed ? null : vault.get(node.id);
    final own = n?.attachments.where((x) => x.id == a.id).firstOrNull;
    if (n != null &&
        own != null &&
        own.kind == AttachmentKind.audio &&
        lyricsFileOf(n, own) == null) {
      await vault.saveLyrics(n, own, spokenLrc(r));
    }
    t.actionLabel = 'ПОКАЗАТЬ';
    t.action = (c) {
      final now = vault.isDisposed ? null : vault.get(node.id);
      if (now != null) unawaited(_offer(c, now, r));
    };
    work.finish(t, result: 'Готово');
  } catch (e) {
    work.finish(t, result: 'Не получилось: $e', failed: true);
  }
}

const _title = 'Голос в текст';
