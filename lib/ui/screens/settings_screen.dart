import '../../data/recipe.dart';

import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../data/templates.dart';
import 'own_templates_screen.dart';
import '../../data/vault.dart';
import '../../app_state.dart';
import '../app_scope.dart';
import '../navigation.dart' show arrangeCreateOptions;
import '../drawer_items.dart';
import 'criteria_settings_screen.dart';
import 'drawer_settings_screen.dart';
import '../widgets/update_section.dart';
import '../dialogs/compress_photos.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/poster_sources.dart';
import '../folder_pack_ui.dart';
import 'exports_screen.dart';
import '../library_refresh.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'bodies/account_body.dart' show clipboardLabel;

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
    context.services
        .backupDir()
        .then((d) {
          if (mounted) setState(() => _backupDir = d.path);
        })
        .catchError((_) {});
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
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListenableBuilder(
        listenable: Listenable.merge([vault, app]),
        builder: (context, _) => _list(context, app, vault, vault.settings),
      ),
    );
  }

  Widget _list(
    BuildContext context,
    AppState app,
    Vault vault,
    AppSettings s,
  ) => ListView(
    children: [
      const _Header('Обновление'),
      const UpdateSection(),
      const _Header('Безопасность'),
      _Tile(
        title: 'Сменить мастер-пароль',
        subtitle: 'Заметки перешифровывать не нужно — это мгновенно',
        onTap: _changePassword,
      ),
      if (!app.isDecoy) const _DecoyTile(),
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
        key: const Key('autoLock'),
        title: const Text('Автоблокировка'),
        subtitle: Text(_lockLabel(s.autoLockSeconds)),
        onTap: _pickAutoLock,
      ),
      ListTile(
        key: const Key('secureMode'),
        title: const Text('Запрет скриншотов'),
        subtitle: Text(switch (s.secureMode) {
          SecureMode.sensitive => 'Только на экранах с секретами: учётки, карты, папки с паролем, экран входа',
          SecureMode.always => 'Везде',
          SecureMode.off => 'Нигде',
        }),
        onTap: _pickSecureMode,
      ),
      ListTile(
        key: const Key('clipboardClear'),
        title: const Text('Очищать буфер после копирования пароля'),
        subtitle: Text(
          '${clipboardLabel(s.clipboardSeconds)} · пароли, PIN, CVV, номер карты',
        ),
        onTap: _pickClipboard,
      ),
      const _Header('Внешний вид'),
      ListTile(
        title: const Text('Тема'),
        subtitle: Wrap(
          spacing: 8,
          children: [
            for (final (t, label) in const [
              (ThemeChoice.dark, 'Тёмная'),
              (ThemeChoice.light, 'Светлая'),
              (ThemeChoice.system, 'Как в телефоне'),
            ])
              ChoiceChip(
                key: Key('theme_${t.name}'),
                label: Text(label),
                selected: s.theme == t,
                onSelected: (_) =>
                    app.updateSettings(vault.settings.copyWith(theme: t)),
              ),
          ],
        ),
      ),
      ListTile(
        title: const Text('Размер текста'),
        subtitle: Wrap(
          spacing: 8,
          children: [
            for (final f in AppSettings.textScales)
              ChoiceChip(
                key: Key('textScale_$f'),
                label: Text('${(f * 100).round()}%'),
                selected: s.textScale == f,
                onSelected: (_) =>
                    app.updateSettings(vault.settings.copyWith(textScale: f)),
              ),
          ],
        ),
      ),
      ListTile(
        key: const Key('createMenuSettings'),
        title: const Text('Меню «+»'),
        subtitle: Text(
          'Сразу видно: ${arrangeCreateOptions(s.createItems, s.createMore).$1.length}'
          ' · остальное под «Ещё»',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CreateSettingsScreen()),
        ),
      ),
      ListTile(
        key: const Key('ownTemplates'),
        title: const Text('Свои шаблоны'),
        subtitle: Text(
          vault.ownTemplates.isEmpty
              ? 'Свои виды карточек со своими полями'
              : vault.ownTemplates.map((t) => t.name).join(', '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const OwnTemplatesScreen()),
        ),
      ),
      ListTile(
        key: const Key('drawerSettings'),
        title: const Text('Боковое меню'),
        subtitle: Text(
          'Пунктов: ${visibleDrawerItems(s.drawerItems).length} · '
          'убрать, добавить, поменять порядок',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DrawerSettingsScreen()),
        ),
      ),
      ListTile(
        key: const Key('criteriaSettings'),
        title: const Text('Критерии оценок'),
        subtitle: const Text(
          'Что оценивать у вайфу, злодеев, героев, аниме, манги…',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CriteriaSettingsScreen()),
        ),
      ),
      ListTile(
        title: const Text('Цвет акцента'),
        subtitle: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in accentChoices)
              InkWell(
                key: Key('accent_$c'),
                onTap: () =>
                    app.updateSettings(vault.settings.copyWith(accent: c)),
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: Color(c),
                  child: s.accent == c
                      ? const Icon(Icons.check, color: Colors.black, size: 18)
                      : null,
                ),
              ),
          ],
        ),
      ),
      SwitchListTile(
        title: const Text('Главная списком'),
        subtitle: const Text(
          'В каждой папке можно выбрать отдельно — кнопка сортировки внизу',
        ),
        value: s.rootList,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(rootList: v)),
      ),
      SwitchListTile(
        title: const Text('Открывать заметки в режиме просмотра'),
        subtitle: const Text('Изменить можно после нажатия на карандаш'),
        value: s.openInViewMode,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(openInViewMode: v)),
      ),
      SwitchListTile(
        key: const Key('reopenLast'),
        title: const Text('Открывать там, где остановились'),
        subtitle: const Text(
          'После входа — последняя открытая папка или заметка '
          '(папку с паролем спросит, когда зайдёте)',
        ),
        value: s.reopenLast,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(reopenLast: v)),
      ),
      SwitchListTile(
        key: const Key('hideSpoilers'),
        title: const Text('Скрывать то, что дальше моей серии'),
        subtitle: const Text(
          'Персонажи, бои, техники, у которых «Появляется с серии» дальше '
          'просмотренного в их тайтле, — размыты; нажатие открывает',
        ),
        value: s.hideSpoilers,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(hideSpoilers: v)),
      ),
      SwitchListTile(
        key: const Key('linkNames'),
        title: const Text('Имена в заметках серий — ссылками'),
        subtitle: const Text(
          'Под текстом серии — персонажи тайтла, которых он называет; '
          'находит и тех, кого добавите позже',
        ),
        value: s.linkNames,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(linkNames: v)),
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
              app.updateSettings(vault.settings.copyWith(gridColumns: v.first)),
        ),
      ),
      const _Header('Фото и место'),
      SwitchListTile(
        title: const Text('Сжимать фото'),
        subtitle: const Text(
          'WebP до 2048 px: обычно в 3–10 раз меньше места, на экране '
          'телефона разницы не видно. Уже маленькие фото остаются как есть.',
        ),
        value: s.compressImages,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(compressImages: v)),
      ),
      ListTile(
        key: const Key('compressExisting'),
        leading: const Icon(Icons.compress),
        title: const Text('Сжать уже добавленные фото'),
        subtitle: const Text('Освободить место, которое занимают старые фото'),
        onTap: () => compressExistingPhotos(context),
      ),
      ListTile(
        key: const Key('libraryRefresh'),
        leading: const Icon(Icons.sync),
        title: const Text('Обновить библиотеку из Shikimori'),
        subtitle: const Text(
          'Вся библиотека или одна папка: описания частей, постеры (где '
          'нет или мелкие), даты анонсов, сезоны и допы. Ваше — оценки, '
          'просмотры, свои фото и галочки — не меняется',
        ),
        onTap: () => pickLibraryRefresh(context),
      ),
      ListTile(
        key: const Key('posterSourcesTile'),
        leading: const Icon(Icons.image_search),
        title: const Text('Откуда постеры'),
        subtitle: Text(posterSourcesLabel(s)),
        onTap: () => pickPosterSources(context),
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
            await app.updateSettings(vault.settings.copyWith(trashDays: d));
          }
        },
      ),
      const _Header('Напоминания'),
      SwitchListTile(
        title: const Text('Дни рождения'),
        subtitle: const Text('Уведомление в 9:00 в день рождения человека'),
        value: s.birthdayReminders,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(birthdayReminders: v)),
      ),
      SwitchListTile(
        key: const Key('characterBirthdays'),
        title: const Text('Дни рождения персонажей'),
        subtitle: const Text('Из анкеты персонажа: «День рождения»'),
        value: s.characterBirthdays,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(characterBirthdays: v)),
      ),
      SwitchListTile(
        key: const Key('releaseBanner'),
        title: const Text('«Сегодня выходит»'),
        subtitle: const Text(
          'На главной — новые серии и анонсы, которые выходят сегодня и '
          'завтра; оттуда же можно добавить в календарь телефона',
        ),
        value: s.releaseBanner,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(releaseBanner: v)),
      ),
      SwitchListTile(
        title: const Text('Название заметки в уведомлении'),
        subtitle: const Text(
          'Если выключить — будет просто «Напоминание». '
          'На экране блокировки текст и так скрыт',
        ),
        value: s.notificationTitles,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(notificationTitles: v)),
      ),
      const _Header('История'),
      SwitchListTile(
        title: const Text('Хранить прошлые версии заметок'),
        subtitle: const Text('Зашифрованы. Меню ⋮ → «История версий»'),
        value: s.history,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(history: v)),
      ),
      ListTile(
        key: const Key('historyKeep'),
        enabled: s.history,
        title: const Text('Сколько версий хранить'),
        subtitle: const Text(
          'На каждую заметку. Лишние старые версии удалятся при следующем '
          'изменении заметки',
        ),
        trailing: PopupMenuButton<int>(
          enabled: s.history,
          initialValue: s.historyKeep,
          onSelected: (v) =>
              app.updateSettings(vault.settings.copyWith(historyKeep: v)),
          itemBuilder: (_) => [
            for (final k in AppSettings.historyKeeps)
              PopupMenuItem(
                key: Key('historyKeep_$k'),
                value: k,
                child: Text('$k'),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '${s.historyKeep} ▾',
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ),
      ),
      const _Header('Резервная копия'),
      ListTile(
        key: const Key('packImport'),
        leading: const Icon(Icons.download),
        title: const Text('Загрузить папку из файла'),
        subtitle: const Text(
          'Файл .notty, выгруженный из папки (удержание папки → «Выгрузить»)',
        ),
        onTap: () => importFolderFlow(context, null),
      ),
      ListTile(
        key: const Key('exportsList'),
        leading: const Icon(Icons.folder_zip),
        title: const Text('Выгруженные файлы'),
        subtitle: const Text(
          'Файлы папок за последние сутки: отправить или сохранить ещё раз',
        ),
        onTap: () => openExports(context),
      ),
      ListTile(
        key: const Key('autoBackup'),
        title: const Text('Автоматическая копия'),
        subtitle: Text(_autoBackupLabel(s)),
        onTap: _pickAutoBackup,
      ),
      if (s.autoBackupDays > 0)
        ListTile(
          title: const Text('Сколько копий хранить'),
          trailing: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1')),
              ButtonSegment(value: 3, label: Text('3')),
              ButtonSegment(value: 5, label: Text('5')),
            ],
            selected: {
              s.autoBackupKeep <= 1 ? 1 : (s.autoBackupKeep <= 3 ? 3 : 5),
            },
            onSelectionChanged: (v) => app.updateSettings(
              vault.settings.copyWith(autoBackupKeep: v.first),
            ),
          ),
        ),
      _Tile(
        title: app.backupRunning ? 'Делаю копию…' : 'Сделать автокопию сейчас',
        subtitle: _backupDir == null ? 'Папка для копий' : 'Папка: $_backupDir',
        onTap: () async {
          final f = await app.maybeAutoBackup(force: true);
          if (!context.mounted) return;
          showSnack(
            context,
            f != null
                ? 'Готово: ${f.uri.pathSegments.last}'
                : 'Не удалось: ${app.lastBackupError ?? 'неизвестно'}',
          );
        },
      ),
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
        subtitle: 'Папка «Примеры»: аниме, персонажи, рецепт и семья Учиха со связями',
        onTap: () async {
          await createSamples(context);
          if (context.mounted) {
            showSnack(context, 'Готово: папка «Примеры» на главной');
          }
        },
      ),
    ],
  );

  String? _backupDir;

  String _autoBackupLabel(AppSettings s) {
    if (s.autoBackupDays <= 0) return 'Выключена';
    final every = switch (s.autoBackupDays) {
      1 => 'Каждый день',
      7 => 'Раз в неделю',
      30 => 'Раз в месяц',
      _ => 'Раз в ${s.autoBackupDays} дн.',
    };
    final last = s.lastAutoBackup == 0
        ? 'ещё не было'
        : DateFormat(
            'd MMM, HH:mm',
            'ru',
          ).format(DateTime.fromMillisecondsSinceEpoch(s.lastAutoBackup));
    return '$every, при открытии приложения. Последняя: $last';
  }

  Future<void> _pickAutoBackup() async {
    final app = context.app;
    final v = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Автоматическая копия'),
        children: [
          for (final (d, label) in const [
            (1, 'Каждый день'),
            (7, 'Раз в неделю'),
            (30, 'Раз в месяц'),
            (0, 'Выключить'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, d),
              child: Text(label),
            ),
        ],
      ),
    );
    if (v != null) {
      await app.updateSettings(app.vault.settings.copyWith(autoBackupDays: v));
    }
  }

  Future<void> _pickSecureMode() async {
    final app = context.app;
    final v = await showDialog<SecureMode>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Запрещать скриншоты'),
        children: [
          for (final (m, label) in const [
            (
              SecureMode.sensitive,
              'Только где секреты (учётки, карты, папки с паролем)',
            ),
            (SecureMode.always, 'Везде'),
            (SecureMode.off, 'Нигде'),
          ])
            SimpleDialogOption(
              key: Key('secure_${m.name}'),
              onPressed: () => Navigator.pop(c, m),
              child: Text(label),
            ),
        ],
      ),
    );
    if (v != null) {
      await app.updateSettings(app.vault.settings.copyWith(secureMode: v));
    }
  }

  String _lockLabel(int sec) => switch (sec) {
    -1 => 'Никогда — без пароля, даже после перезапуска',
    0 => 'Сразу при сворачивании',
    < 60 => 'Через $sec с',
    _ => 'Через ${sec ~/ 60} мин',
  };

  Future<void> _pickClipboard() async {
    final app = context.app;
    final v = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Очищать буфер обмена'),
        children: [
          for (final o in const [30, 60, 120, 300, 0])
            SimpleDialogOption(
              key: Key('clip_$o'),
              onPressed: () => Navigator.pop(c, o),
              child: Text(clipboardLabel(o)),
            ),
        ],
      ),
    );
    if (v != null) {
      await app.updateSettings(
        app.vault.settings.copyWith(clipboardSeconds: v),
      );
    }
  }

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
              key: Key('lock_$o'),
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
      required: true,
      ok: 'ДАЛЕЕ',
    );
    if (old == null || !mounted) return;
    final n1 = await promptText(
      context,
      'Новый мастер-пароль',
      obscure: true,
      required: true,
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
      required: true,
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
    } on VaultException catch (e) {
      if (mounted) showSnack(context, e.message);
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
      required: true,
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
    'status': 'Завершено',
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
    'cuisine': 'Узбекская',
    'methods': ['Жарка', 'Тушение'],
    'prep': '20',
    'time': '100',
    'servings': '6',
    'kcal': '650',
    'difficulty': 'Средне',
    'ingredients': [
      Ingredient(name: 'Рис девзира', amount: 1, unit: 'кг').toJson(),
      Ingredient(name: 'Баранина', amount: 1, unit: 'кг').toJson(),
      Ingredient(
        name: 'Морковь',
        amount: 1,
        unit: 'кг',
        note: 'соломкой',
      ).toJson(),
      Ingredient(name: 'Лук', amount: 3, unit: 'шт').toJson(),
      Ingredient(name: 'Масло', amount: 200, unit: 'мл').toJson(),
      Ingredient(
        name: 'Чеснок',
        amount: 2,
        unit: 'шт',
        note: 'головки',
      ).toJson(),
      Ingredient(name: 'Зира', amount: 1, unit: 'ст. л.').toJson(),
      Ingredient(name: 'Соль', unit: 'по вкусу').toJson(),
    ],
    'steps': [
      CookStep(
        text: 'Раскалить масло, обжарить мясо до корочки',
        minutes: 10,
        mode: 'Сковорода: сильный огонь',
      ).toJson(),
      CookStep(text: 'Добавить лук, затем морковь', minutes: 10).toJson(),
      CookStep(
        text: 'Залить водой, добавить зиру и чеснок — зирвак',
        minutes: 40,
        mode: 'Кастрюля: слабый огонь',
      ).toJson(),
      CookStep(
        text: 'Засыпать рис, залить водой на 1,5 см, выпарить',
        minutes: 15,
        mode: 'Кастрюля: кипение',
      ).toJson(),
      CookStep(text: 'Собрать горкой, накрыть и томить', minutes: 25).toJson(),
    ],
    'rating': 8,
  });
  await v.save(r);
  await createLinkedSample(v, root.id);
}

/// A small universe with family, clan and organisation links, so the
/// graph and the family tree can be seen right away.
Future<void> createLinkedSample(Vault v, String? parentId) async {
  final dir = await v.createFolder(parentId, 'Наруто', emblem: 'fire');
  final title = await v.createNode(
    NodeType.note,
    dir.id,
    title: 'Наруто',
    template: 'title',
  );
  title.data.addAll({
    'kind': 'Аниме',
    'status': 'В процессе',
    'rating': 9,
    'count': '220',
    'progress': 135,
    'genres': ['Экшен', 'Приключения', 'Сёнэн'],
  });
  await v.save(title);
  Future<Node> make(
    String name,
    String template, [
    Map<String, Object>? data,
  ]) async {
    final n = await v.createNode(
      NodeType.note,
      dir.id,
      title: name,
      template: template,
    );
    n.data['sourceId'] = title.id;
    if (data != null) n.data.addAll(data);
    await v.save(n);
    return n;
  }

  final itachi = await make('Итачи Учиха', 'character', {
    'rating': 10,
    'ratings': {'Внешность': 10, 'Характер': 10, 'История': 10, 'Сила': 9},
    'role': 'Антигерой',
  });
  final sasuke = await make('Саске Учиха', 'character', {
    'rating': 9,
    'role': 'Главный герой',
  });
  final fugaku = await make('Фугаку Учиха', 'character', {
    'role': 'Второстепенный',
  });
  final mikoto = await make('Микото Учиха', 'character', {
    'role': 'Второстепенный',
  });
  final clan = await make('Клан Учиха', 'group', {'kind': 'Клан'});
  final akatsuki = await make('Акацуки', 'group', {'kind': 'Организация'});
  final anbu = await make('АНБУ', 'group', {'kind': 'Организация'});
  final s = itachi.sections;
  for (final sec in s) {
    if (sec.title == 'Способности') {
      sec.text =
          'Один из сильнейших в гендзюцу. Мангекё Шаринган: '
          'Цукуёми, Аматэрасу, Сусаноо. Смотри также [[Саске Учиха]].';
    }
    if (sec.title == 'История') {
      sec.text =
          'Родился в клане Учиха, бывший капитан АНБУ, позже — член Акацуки.';
    }
  }
  itachi.sections = s;
  await v.save(itachi);
  await v.addRelation(itachi, 'parent', fugaku);
  await v.addRelation(itachi, 'parent', mikoto);
  await v.addRelation(sasuke, 'parent', fugaku);
  await v.addRelation(sasuke, 'parent', mikoto);
  await v.addRelation(itachi, 'sibling', sasuke, note: 'старший брат');
  await v.addRelation(fugaku, 'spouse', mikoto);
  await v.addRelation(itachi, 'member', clan);
  await v.addRelation(sasuke, 'member', clan);
  await v.addRelation(fugaku, 'leads', clan);
  await v.addRelation(mikoto, 'member', clan);
  await v.addRelation(itachi, 'member', akatsuki);
  await v.addRelation(itachi, 'member', anbu, note: 'бывший капитан');
  await v.addRelation(sasuke, 'rival', itachi);
  // Techniques and places.
  final susanoo = await make('Сусаноо', 'technique', {
    'kind': 'Додзюцу',
    'rank': 'S',
  });
  susanoo.sections = [
    Section(
      title: 'Описание',
      text: 'Огромный воин из чакры. Нужен Вечный или Мангекё Шаринган.',
    ),
    Section(title: 'Слабости', text: 'Сильно истощает тело и глаза.'),
  ];
  await v.save(susanoo);
  final amaterasu = await make('Аматэрасу', 'technique', {
    'kind': 'Додзюцу',
    'rank': 'S',
    'element': 'Огонь',
  });
  await v.addRelation(itachi, 'technique', susanoo);
  await v.addRelation(itachi, 'technique', amaterasu);
  await v.addRelation(sasuke, 'technique', susanoo);
  final fire = await make('Страна Огня', 'location', {'kind': 'Страна'});
  final leaf = await make('Деревня Листа', 'location', {
    'kind': 'Город / деревня',
    'partOf': fire.id,
  });
  for (final c in [itachi, sasuke, fugaku, mikoto]) {
    await v.addRelation(c, 'livesIn', leaf);
  }
  final tier = await v.createNode(
    NodeType.note,
    dir.id,
    title: 'Тир-лист по силе — Наруто',
    template: 'tier',
  );
  tier.data['category'] = 'Персонажи';
  tier.data['sourceId'] = title.id;
  final rows = defaultTiers();
  rows[0].items.add(RankEntry(text: itachi.title, targetId: itachi.id));
  rows[1].items.add(RankEntry(text: sasuke.title, targetId: sasuke.id));
  rows[2].items.add(RankEntry(text: fugaku.title, targetId: fugaku.id));
  setTiers(tier, rows, [RankEntry(text: mikoto.title, targetId: mikoto.id)]);
  await v.save(tier);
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
      style: TextStyle(color: NColors.textDim),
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
      subtitle: Text(subtitle, style: TextStyle(color: NColors.textDim)),
      onTap: onTap,
    ),
  );
}

/// "Ложный пароль": another password that opens an empty notebook instead
/// of the real one (when someone makes you unlock the phone).
class _DecoyTile extends StatefulWidget {
  const _DecoyTile();
  @override
  State<_DecoyTile> createState() => _DecoyTileState();
}

class _DecoyTileState extends State<_DecoyTile> {
  bool? _set;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_set == null) _refresh();
  }

  Future<void> _refresh() async {
    final v = await context.app.hasDecoy();
    if (mounted) setState(() => _set = v);
  }

  Future<void> _tap() async {
    final app = context.app;
    if (_set == true) {
      final r = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                key: const Key('decoyChange'),
                leading: const Icon(Icons.password),
                title: const Text('Задать другой ложный пароль'),
                subtitle: const Text('Ложный блокнот начнётся заново, пустым'),
                onTap: () => Navigator.pop(c, 'change'),
              ),
              ListTile(
                key: const Key('decoyRemove'),
                leading: const Icon(Icons.delete_outline),
                title: const Text('Убрать ложный пароль'),
                subtitle: const Text('Ложный блокнот будет удалён'),
                onTap: () => Navigator.pop(c, 'remove'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || r == null) return;
      if (r == 'remove') {
        await app.removeDecoy();
        await _refresh();
        if (mounted) showSnack(context, 'Ложный пароль убран');
        return;
      }
    }
    if (!mounted) return;
    final p1 = await promptText(
      context,
      'Ложный пароль',
      hint: 'не такой, как настоящий',
      obscure: true,
      required: true,
      ok: 'ДАЛЕЕ',
    );
    if (p1 == null || !mounted) return;
    if (p1.length < 4) {
      showSnack(context, 'Минимум 4 символа');
      return;
    }
    final p2 = await promptText(
      context,
      'Повторите ложный пароль',
      obscure: true,
      required: true,
      ok: 'СОХРАНИТЬ',
    );
    if (p2 == null || !mounted) return;
    if (p1 != p2) {
      showSnack(context, 'Пароли не совпадают');
      return;
    }
    try {
      await app.setDecoy(p1);
      await _refresh();
      if (mounted) {
        showSnack(context, 'Готово: этот пароль откроет пустой блокнот');
      }
    } on VaultException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    color: NColors.panel,
    margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: ListTile(
      key: const Key('decoyPassword'),
      title: const Text('Ложный пароль'),
      subtitle: Text(
        _set == true
            ? 'Задан: при входе с ним откроется отдельный пустой блокнот, '
                  'настоящих заметок там не видно'
            : 'Если заставят открыть: другой пароль покажет пустой блокнот',
        style: TextStyle(color: NColors.textDim),
      ),
      onTap: _tap,
    ),
  );
}
