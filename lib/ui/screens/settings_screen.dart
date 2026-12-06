import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto.dart';
import '../../data/models.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool? _bioAvailable;
  int? _storageBytes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.services.biometricsAvailable().then((v) {
      if (mounted) setState(() => _bioAvailable = v);
    });
    _measure();
  }

  Future<void> _measure() async {
    var total = 0;
    final root = context.app.store.root;
    try {
      await for (final e in root.list(recursive: true)) {
        if (e is File) total += await e.length();
      }
    } catch (_) {}
    if (mounted) setState(() => _storageBytes = total);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final vault = app.vault;
    final s = vault.settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListenableBuilder(
        listenable: vault,
        builder: (context, _) => ListView(
          children: [
            const _Header('Безопасность'),
            _Tile(
              title: 'Сменить мастер-пароль',
              subtitle: 'Заметки перешифровывать не нужно — это мгновенно',
              onTap: _changePassword,
            ),
            SwitchListTile(
              title: const Text('Вход по отпечатку'),
              subtitle: Text(
                _bioAvailable == false ? 'На телефоне не настроен отпечаток' : 'Пароль всё равно нужно помнить: он понадобится после восстановления из копии',
              ),
              value: s.biometrics && app.biometricsReady,
              onChanged: _bioAvailable == false
                  ? null
                  : (v) async {
                      final ok = await app.setBiometrics(v);
                      if (!ok && context.mounted) {
                        showSnack(context, 'Отпечаток не подтверждён');
                      }
                      setState(() {});
                    },
            ),
            ListTile(
              title: const Text('Автоблокировка'),
              subtitle: Text(_lockLabel(s.autoLockSeconds)),
              onTap: _pickAutoLock,
            ),
            SwitchListTile(
              title: const Text('Запретить скриншоты'),
              subtitle: const Text(
                'И скрывать содержимое в списке недавних приложений',
              ),
              value: s.secureScreen,
              onChanged: (v) => app.updateSettings(s.copyWith(secureScreen: v)),
            ),
            const _Header('Внешний вид'),
            SwitchListTile(
              title: const Text('Открывать заметки в режиме просмотра'),
              subtitle: const Text('Изменить можно после нажатия на карандаш'),
              value: s.openInViewMode,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(openInViewMode: v)),
            ),
            ListTile(
              title: const Text('Колонок в сетке'),
              trailing: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 3, label: Text('3')),
                  ButtonSegment(value: 4, label: Text('4')),
                  ButtonSegment(value: 5, label: Text('5')),
                ],
                selected: {s.gridColumns.clamp(3, 5)},
                onSelectionChanged: (v) =>
                    app.updateSettings(s.copyWith(gridColumns: v.first)),
              ),
            ),
            SwitchListTile(
              title: const Text('Сжимать фото'),
              subtitle: const Text(
                '≈ в 10 раз меньше места, качество для экрана телефона то же',
              ),
              value: s.compressImages,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(compressImages: v)),
            ),
            ListTile(
              title: const Text('Хранить удалённое в корзине'),
              subtitle: Text('${s.trashDays} дней'),
              onTap: () async {
                final r = await promptText(
                  context,
                  'Сколько дней хранить',
                  initial: '${s.trashDays}',
                  keyboard: TextInputType.number,
                );
                final d = int.tryParse(r ?? '');
                if (d != null && d > 0) {
                  await app.updateSettings(s.copyWith(trashDays: d));
                }
              },
            ),
            const _Header('Резервная копия'),
            _Tile(
              title: 'Создать резервную копию',
              subtitle:
                  'Один зашифрованный файл. Сохраните его на Google Диск или в Telegram. '
                  'Открыть его можно только текущим мастер-паролем.',
              onTap: _export,
            ),
            _Tile(
              title: 'Восстановить из копии',
              subtitle: 'Текущие данные будут заменены данными из файла',
              onTap: _import,
            ),
            const _Header('О приложении'),
            ListTile(
              title: const Text('Notty'),
              subtitle: Text(
                'Записей: ${vault.all.where((n) => !n.isFolder).length}, '
                'папок: ${vault.all.where((n) => n.isFolder).length}'
                '${_storageBytes == null ? '' : ', занято ${formatSize(_storageBytes!)}'}'
                '${vault.broken.isEmpty ? '' : '\nПовреждённых файлов: ${vault.broken.length}'}',
              ),
            ),
            _Tile(
              title: 'Создать примеры шаблонов',
              subtitle: 'Папка «Примеры» с аниме, персонажем и рецептом',
              onTap: () async {
                await createSamples(context);
                if (context.mounted) {
                  showSnack(context, 'Готово: папка «Примеры» на главной');
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  String _lockLabel(int sec) => switch (sec) {
    -1 => 'Никогда',
    0 => 'Сразу при сворачивании',
    < 60 => 'Через $sec с',
    _ => 'Через ${sec ~/ 60} мин',
  };

  Future<void> _pickAutoLock() async {
    final app = context.app;
    final options = [0, 30, 60, 300, 900, -1];
    final v = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Блокировать, если приложение свёрнуто'),
        children: [
          for (final o in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, o),
              child: Text(_lockLabel(o)),
            ),
        ],
      ),
    );
    if (v != null) {
      await app.updateSettings(app.vault.settings.copyWith(autoLockSeconds: v));
    }
  }

  Future<void> _changePassword() async {
    final app = context.app;
    final old = await promptText(
      context,
      'Текущий мастер-пароль',
      obscure: true,
      ok: 'ДАЛЕЕ',
    );
    if (old == null || !mounted) return;
    final n1 = await promptText(
      context,
      'Новый мастер-пароль',
      obscure: true,
      ok: 'ДАЛЕЕ',
    );
    if (n1 == null || !mounted) return;
    if (n1.length < 4) {
      showSnack(context, 'Минимум 4 символа');
      return;
    }
    final n2 = await promptText(
      context,
      'Повторите новый пароль',
      obscure: true,
    );
    if (n2 == null || !mounted) return;
    if (n1 != n2) {
      showSnack(context, 'Пароли не совпадают');
      return;
    }
    try {
      await app.changePassword(old, n1);
      if (mounted) showSnack(context, 'Мастер-пароль изменён');
    } on WrongPasswordException {
      if (mounted) showSnack(context, 'Текущий пароль неверный');
    }
  }

  Future<void> _export() async {
    final app = context.app;
    final services = context.services;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 16),
            Expanded(child: Text('Готовлю копию…')),
          ],
        ),
      ),
    );
    try {
      await app.vault.flush();
      final dir = await services.tempDir();
      final name =
          'notty-backup-${DateFormat('yyyy-MM-dd_HH-mm').format(DateTime.now())}.zip';
      final f = await app.store.exportBackup(File('${dir.path}/$name'));
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      await services.shareFile(f, text: 'Резервная копия Notty');
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        showSnack(context, 'Не удалось: $e');
      }
    }
  }

  Future<void> _import() async {
    final app = context.app;
    final f = await context.services.pickBackup();
    if (f == null || !mounted) return;
    final ok = await confirm(
      context,
      'Заменить все данные?',
      message:
          'Все текущие заметки будут заменены содержимым копии. '
          'Лучше сначала сделайте копию текущих данных.',
      ok: 'ЗАМЕНИТЬ',
      danger: true,
    );
    if (!ok || !mounted) return;
    final pw = await promptText(
      context,
      'Пароль от этой копии',
      obscure: true,
      ok: 'ВОССТАНОВИТЬ',
    );
    if (pw == null || !mounted) return;
    try {
      await app.restoreBackup(f, pw);
    } on WrongPasswordException {
      if (mounted) showSnack(context, 'Неверный пароль от копии');
    } on CorruptDataException catch (e) {
      if (mounted) showSnack(context, e.toString());
    } catch (e) {
      if (mounted) showSnack(context, 'Не удалось: $e');
    }
  }
}

/// Small demo content so the templates can be seen right away.
Future<void> createSamples(BuildContext context) async {
  final v = context.vault;
  final root = await v.createFolder(null, 'Примеры', emblem: 'star');
  final anime = await v.createFolder(root.id, 'Аниме', emblem: 'anime');
  final t = await v.createNode(NodeType.note, anime.id, title: 'Атака титанов');
  t.data.addAll({
    'template': 'title',
    'kind': 'Аниме',
    'genres': ['Экшен', 'Драма', 'Фэнтези'],
    'status': 'Просмотрено',
    'rating': 9,
    'year': '2013',
    'count': '87',
    'author': 'Wit Studio / MAPPA',
  });
  t.text = 'Сильный сюжет, последний сезон спорный.';
  await v.save(t);
  final heroes = await v.createFolder(root.id, 'Персонажи', emblem: 'person');
  final c = await v.createNode(
    NodeType.note,
    heroes.id,
    title: 'Леви Аккерман',
    template: 'character',
  );
  c.data.addAll({'sourceId': t.id, 'role': 'Второстепенный', 'rating': 10});
  c.sections = [
    Section(
      title: 'Характер',
      text: 'Холодный, чистоплотный, заботится о своих.',
    ),
    Section(
      title: 'Способности',
      text: 'Лучший боец разведкорпуса, мастер УПМ.',
    ),
    Section(title: 'Внешность', text: 'Невысокий, чёрные волосы, андеркат.'),
  ];
  await v.save(c);
  final food = await v.createFolder(root.id, 'Рецепты', emblem: 'food');
  final r = await v.createNode(NodeType.note, food.id, title: 'Плов');
  r.data.addAll({
    'template': 'recipe',
    'category': 'Второе',
    'time': '120',
    'servings': '6',
    'difficulty': 'Средне',
    'ingredients': [
      ChecklistItem(text: 'Рис — 1 кг').toJson(),
      ChecklistItem(text: 'Мясо — 1 кг').toJson(),
      ChecklistItem(text: 'Морковь — 1 кг').toJson(),
      ChecklistItem(text: 'Лук — 3 шт').toJson(),
    ],
    'steps': [
      'Обжарить мясо',
      'Добавить лук и морковь',
      'Засыпать рис, залить водой',
      'Томить 40 минут',
    ],
    'rating': 8,
  });
  await v.save(r);
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(color: NColors.textDim),
    ),
  );
}

class _Tile extends StatelessWidget {
  final String title, subtitle;
  final VoidCallback onTap;
  const _Tile({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => Card(
    color: NColors.panel,
    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: ListTile(
      title: Text(title),
      subtitle: Text(subtitle, style: const TextStyle(color: NColors.textDim)),
      onTap: onTap,
    ),
  );
}
