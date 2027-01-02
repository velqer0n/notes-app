import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto.dart';
import '../../data/backup_check.dart';
import '../../data/copy_parts.dart';
import '../../data/story.dart' show manyWord;
import '../../data/vault.dart' show VaultException;
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;

/// The automatic copies on this phone: when, how big; each can be checked,
/// brought back or sent somewhere safer.
class BackupsScreen extends StatefulWidget {
  const BackupsScreen({super.key});

  @override
  State<BackupsScreen> createState() => _BackupsScreenState();
}

class _BackupsScreenState extends State<BackupsScreen> {
  List<(File, DateTime, int)>? _files;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_files == null) unawaited(_load());
  }

  Future<void> _load() async {
    final copies = await context.app.autoBackups();
    final got = [
      for (final f in copies) (f, await f.lastModified(), await f.length()),
    ];
    if (mounted) setState(() => _files = got);
  }

  Future<void> _menu(File f, String when) async {
    final what = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text('Копия · $when')),
              for (final (id, icon, label) in const [
                ('check', Icons.fact_check_outlined, 'Проверить'),
                (
                  'share',
                  Icons.ios_share,
                  'Отправить (Google Диск, Telegram…)',
                ),
                (
                  'restore',
                  Icons.settings_backup_restore,
                  'Восстановить из неё',
                ),
              ])
                ListTile(
                  key: Key('copy_$id'),
                  leading: Icon(icon),
                  title: Text(label),
                  onTap: () => Navigator.pop(c, id),
                ),
            ],
          ),
        ),
      ),
    );
    if (what == null || !mounted) return;
    switch (what) {
      case 'check':
        await checkCopy(context, f);
      case 'share':
        await context.services.shareFile(f, text: 'Копия Notty');
      case 'restore':
        await restoreCopy(context, f);
    }
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    return Scaffold(
      appBar: AppBar(title: const Text('Мои копии')),
      body: SafeArea(
        child: files == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text(
                      files.isEmpty
                          ? 'Автокопий на телефоне пока нет'
                          : 'Автокопии лежат на этом же телефоне. Если он '
                                'потеряется, пропадут и они: иногда '
                                'отправляйте одну на Google Диск.',
                      style: TextStyle(color: NColors.textDim),
                    ),
                  ),
                  for (final (i, (f, at, size)) in files.indexed)
                    ListTile(
                      key: Key('copy_$i'),
                      leading: const Icon(Icons.inventory_2_outlined),
                      title: Text(DateFormat('d MMMM, HH:mm', 'ru').format(at)),
                      subtitle: Text(formatSize(size)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _menu(
                        f,
                        DateFormat('d MMMM, HH:mm', 'ru').format(at),
                      ),
                    ),
                  const Divider(),
                  ListTile(
                    key: const Key('copyFromFile'),
                    leading: const Icon(Icons.folder_open),
                    title: const Text('Проверить копию из файла'),
                    subtitle: const Text(
                      'Ту, что лежит в Telegram или на Google Диске',
                    ),
                    onTap: () async {
                      final f = await context.services.pickBackup();
                      if (f != null && context.mounted) {
                        await checkCopy(context, f);
                      }
                    },
                  ),
                ],
              ),
      ),
    );
  }
}

/// Reads the copy [f] through and says whether all of it opens.
Future<void> checkCopy(BuildContext context, File f) async {
  final app = context.app;
  String? password;
  while (true) {
    if (!context.mounted) return;
    final got = await _watch(
      context,
      'Проверяю копию',
      (onPart) => checkBackup(
        f,
        key: app.vault.rawKey,
        password: password,
        onPart: onPart,
      ),
    );
    if (got == null || !context.mounted) return;
    final (report, error) = got;
    if (error is WrongPasswordException) {
      password = await promptText(
        context,
        'Пароль от этой копии',
        obscure: true,
        required: true,
        ok: 'ПРОВЕРИТЬ',
        check: (s) async => await backupOpens(f, s) ? null : 'Неверный пароль',
      );
      if (password == null || !context.mounted) return;
      continue;
    }
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('copyReport'),
        title: Text(
          report == null
              ? 'Копия не открывается'
              : report.ok
              ? 'Копия в порядке'
              : 'В копии есть потери',
        ),
        content: SingleChildScrollView(
          child: Text(report == null ? _why(error!) : copyReportText(report)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('ПОНЯТНО'),
          ),
        ],
      ),
    );
    return;
  }
}

/// [work] with its share done on the screen; null: stopped.
Future<(BackupReport?, Object?)?> _watch(
  BuildContext context,
  String title,
  Future<BackupReport> Function(bool Function(double) onPart) work,
) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final part = ValueNotifier<double>(0);
  var stop = false;
  // «Отмена» closes at once; the work stops by itself a little later.
  final left = Completer<(BackupReport?, Object?)?>();
  final dialog = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title),
        content: ValueListenableBuilder(
          valueListenable: part,
          builder: (_, v, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: v),
              const SizedBox(height: 8),
              Text(
                '${(v * 100).floor().clamp(0, 100)}% · открываю каждую запись '
                'и файл',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('copyStop'),
            onPressed: () {
              stop = true;
              if (!left.isCompleted) left.complete(null);
            },
            child: const Text('ОТМЕНА'),
          ),
        ],
      ),
    ),
  );
  unawaited(nav.push(dialog));
  unawaited(
    Future(
      () => work((v) {
        if (!stop) part.value = v;
        return !stop && dialog.isActive;
      }),
    ).then(
      (r) {
        if (!left.isCompleted) left.complete((r, null));
      },
      onError: (Object e) {
        if (left.isCompleted) return;
        left.complete(e is FileStoppedException ? null : (null, e));
      },
    ),
  );
  final got = await left.future;
  if (dialog.isActive) nav.removeRoute(dialog);
  return got;
}

/// Opens every photo and file of the notes themselves, as asked.
Future<void> checkPhone(BuildContext context) async {
  final vault = context.vault;
  final got = await _watch(
    context,
    'Проверяю записи и файлы',
    (onPart) => checkFiles(vault, onPart: onPart),
  );
  if (got == null || !context.mounted) return;
  final (report, error) = got;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const Key('filesReport'),
      title: Text(
        report == null
            ? 'Проверить не вышло'
            : report.ok
            ? 'Всё на месте'
            : 'Есть потери',
      ),
      content: SingleChildScrollView(
        child: Text(
          report == null
              ? _why(error!)
              : [
                  copyReportText(report, onPhone: true),
                  if (!report.ok)
                    'Они могли остаться в копии: проверьте её в «Мои копии», '
                        'прежде чем восстанавливать.',
                ].join('\n\n'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('ПОНЯТНО'),
        ),
      ],
    ),
  );
}

String _why(Object e) => switch (e) {
  CorruptDataException() => '$e',
  FileSystemException() => 'Файл не читается',
  _ => 'Не удалось: $e',
};

String copyReportText(BackupReport r, {bool onPhone = false}) {
  String some(List<String> names) => [
    for (final n in names.take(10)) '• $n',
    if (names.length > 10) '…и ещё ${names.length - 10}',
  ].join('\n');
  return [
    'Открываются: ${r.notes} ${manyWord(r.notes, 'запись', 'записи', 'записей')} '
        'и ${r.files} ${manyWord(r.files, 'файл', 'файла', 'файлов')}.',
    if (r.without.isNotEmpty)
      'В копии: ${copyWords({...r.without.keys}).toLowerCase()}.',
    if (r.without.values.any((n) => n > 0))
      'Только на телефоне:\n${some([for (final MapEntry(:key, :value) in r.without.entries)
        if (value > 0) '${key.label}: $value'])}',
    if (r.badNotes > 0) 'Не открываются записи: ${r.badNotes}.',
    if (r.badFiles.isNotEmpty) 'Не открываются файлы:\n${some(r.badFiles)}',
    if (r.lost.isNotEmpty)
      'Нет ${onPhone ? 'на телефоне' : 'в копии'}:\n${some(r.lost)}',
  ].join('\n\n');
}

/// Puts the copy [f] in place of everything, asked for twice.
Future<void> restoreCopy(BuildContext context, File f) async {
  final app = context.app;
  final ok = await confirm(
    context,
    'Заменить все данные?',
    message:
        'Все текущие заметки будут заменены содержимым копии. '
        'Лучше сначала сделайте копию текущих данных.\n\n'
        'Фото, видео и файлы, которых в копии нет, останутся, если они ещё '
        'есть на этом телефоне.',
    ok: 'ЗАМЕНИТЬ',
    danger: true,
  );
  if (!ok || !context.mounted) return;
  final pw = await promptText(
    context,
    'Пароль от этой копии',
    obscure: true,
    required: true,
    ok: 'ВОССТАНОВИТЬ',
    check: (s) async => await backupOpens(f, s) ? null : 'Неверный пароль',
  );
  if (pw == null || !context.mounted) return;
  String? said;
  try {
    await app.restoreBackup(f, pw);
  } on WrongPasswordException {
    said = 'Неверный пароль от копии';
  } on CorruptDataException catch (e) {
    said = '$e';
  } on VaultException catch (e) {
    said = e.message;
  } catch (e) {
    said = 'Не удалось: $e';
  }
  if (said != null && context.mounted) showSnack(context, said);
}
