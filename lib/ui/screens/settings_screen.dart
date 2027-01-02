import 'dart:async';

import '../video_shrink.dart' show openShrink;
import '../widgets/gallery_home.dart' show allMedia;
import '../home_blocks.dart';
import '../menus.dart';
import '../../data/covers.dart';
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
import '../widgets/continue_strip.dart';
import '../widgets/update_section.dart';
import '../dialogs/compress_photos.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/poster_sources.dart';
import '../parts/join_flow.dart';
import '../parts/split_screen.dart';
import '../folder_pack_ui.dart';
import '../../data/copy_parts.dart';
import '../copy_choice.dart';
import 'backups_screen.dart';
import 'exports_screen.dart';
import '../library_refresh.dart';
import '../story/voices_screen.dart';
import '../trash_filter_ui.dart';
import '../../data/trash_rules.dart';
import '../pc_link_screen.dart';
import 'parts_screen.dart';
import 'place_screen.dart';
import '../../data/story.dart' show manyWord;
import '../../services/voice_store.dart';
import '../smart_choice.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'bodies/account_body.dart' show clipboardLabel;
import '../widgets/quiet_builder.dart';
import 'net_screen.dart';
import 'slow_screen.dart';
import '../ages/ages_screen.dart';
import '../ages/prove.dart';

/// Settings, in sections: the first screen lists them (with what is set
/// now) and finds any setting by its words; [section] shows one.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.section});
  final SettingsSection? section;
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

  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final vault = app.vault;
    final section = widget.section;
    return Scaffold(
      appBar: AppBar(title: Text(section?.label ?? 'Настройки')),
      body: QuietBuilder(
        listenable: Listenable.merge([vault, app, _query]),
        builder: (context, _) {
          final s = vault.settings;
          final items = _items(context, app, vault, s);
          if (section != null) {
            return ListView(
              children: [
                for (final g in _groupsOf(section, items)) ...[
                  if (g.isNotEmpty) _Header(g),
                  _Sheet([
                    for (final i in items)
                      if (i.sec == section && i.group == g) _Line(i),
                  ]),
                ],
                const SizedBox(height: 20),
              ],
            );
          }
          final q = _query.text.trim().toLowerCase();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  key: const Key('settingsSearch'),
                  controller: _query,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Найти настройку',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    suffixIcon: q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: _query.clear,
                          ),
                  ),
                ),
              ),
              Expanded(
                child: q.isEmpty
                    ? ListView(
                        children: [
                          for (final part in _parts)
                            _Sheet([
                              for (final sec in part)
                                _section(sec, _summary(sec, app, vault, s)),
                            ]),
                          const SizedBox(height: 20),
                        ],
                      )
                    : _found(items, q),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Sections that are near each other stand on one sheet.
  static const _parts = [
    [SettingsSection.look, SettingsSection.menus, SettingsSection.notes],
    [SettingsSection.anime, SettingsSection.photos, SettingsSection.voices],
    [
      SettingsSection.security,
      SettingsSection.backup,
      SettingsSection.storage,
      SettingsSection.reminders,
    ],
    [SettingsSection.about],
  ];

  Widget _section(SettingsSection sec, String now) => ListTile(
    key: Key('section_${sec.name}'),
    dense: true,
    contentPadding: const EdgeInsets.only(left: 12, right: 10),
    horizontalTitleGap: 12,
    leading: CircleAvatar(
      radius: 17,
      backgroundColor: context.accent.withValues(alpha: 0.16),
      child: Icon(sec.icon, size: 19, color: context.accent),
    ),
    title: Text(sec.label, style: const TextStyle(fontSize: 15.5)),
    subtitle: Text(
      now,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 13, color: NColors.textDim),
    ),
    trailing: Icon(Icons.chevron_right, color: NColors.textDim),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => SettingsScreen(section: sec)),
    ),
  );

  /// The headings of [sec]: what stands without one goes first.
  List<String> _groupsOf(SettingsSection sec, List<_I> items) {
    final had = {
      for (final i in items)
        if (i.sec == sec) i.group,
    };
    final order = switch (sec) {
      SettingsSection.look => const ['', 'Заметки и папки'],
      SettingsSection.menus => const ['Главная', 'Меню'],
      SettingsSection.notes => const ['Как открывать', 'Что в заметке'],
      SettingsSection.security => const [
        'Вход',
        'Что видят другие',
        'Интернет',
      ],
      SettingsSection.backup => const ['Копии', 'Перенос'],
      SettingsSection.storage => const ['Место', 'Корзина', 'История версий'],
      _ => const [''],
    };
    return [
      ...order.where(had.contains),
      ...had.difference({...order}),
    ];
  }

  /// Settings whose words have every word of [q], under their sections.
  Widget _found(List<_I> items, String q) {
    final parts = q.split(RegExp(r'\s+'));
    final hits = [
      for (final i in items)
        if (parts.every(
          (p) => '${i.sec.label} ${i.text}'.toLowerCase().contains(p),
        ))
          i,
    ];
    if (hits.isEmpty) {
      return const Center(child: Text('Ничего не нашлось'));
    }
    return ListView(
      children: [
        for (final sec in SettingsSection.values)
          if (hits.any((i) => i.sec == sec)) ...[
            _Header(sec.label),
            _Sheet([
              for (final i in hits)
                if (i.sec == sec) _Line(i),
            ]),
          ],
      ],
    );
  }

  /// After how many days without edits the versions of a note go: any
  /// number; what goes now is told before.
  Future<void> _historyDays(int now) async {
    final app = context.app;
    final vault = app.vault;
    final days = await showDialog<int>(
      context: context,
      builder: (_) => _DaysDialog(now),
    );
    if (days == null || !mounted) return;
    if (days > 0) {
      final (notes, bytes) = await vault.dropOldHistory(
        Duration(days: days),
        count: true,
      );
      if (!mounted) return;
      if (notes > 0) {
        final ok = await confirm(
          context,
          'Очистить историю сейчас?',
          message:
              'Не менялись ${daysLabel(days)} и дольше: $notes '
              '${manyWord(notes, 'заметка', 'заметки', 'заметок')}. Их прошлые '
              'версии (${formatSize(bytes)}) удалятся насовсем, сами заметки '
              'останутся. Дальше это будет делаться само',
          ok: 'Очистить',
          danger: true,
        );
        if (!ok) return;
        await vault.dropOldHistory(Duration(days: days));
      }
    }
    await app.updateSettings(vault.settings.copyWith(historyDays: days));
  }

  /// What is set now, for a section's line on the first screen.
  String _summary(
    SettingsSection sec,
    AppState app,
    Vault vault,
    AppSettings s,
  ) {
    String on(bool v) => v ? 'вкл' : 'выкл';
    return switch (sec) {
      SettingsSection.look =>
        '${switch (s.theme) {
              ThemeChoice.dark => 'Тёмная',
              ThemeChoice.light => 'Светлая',
              ThemeChoice.system => 'Как в телефоне',
            }} тема · текст ${(s.textScale * 100).round()}% · '
            '${s.gridColumns} колонки',
      SettingsSection.menus => 'Блоки Главной, меню «+», боковое меню',
      SettingsSection.notes =>
        'Просмотр при открытии ${on(s.openInViewMode)} · кнопки, '
            'свои шаблоны (${vault.ownTemplates.length}), критерии оценок',
      SettingsSection.anime =>
        'Постеры: ${posterSourcesLabel(s)} · '
            'спойлеры ${s.hideSpoilers ? 'скрыты' : 'видны'}',
      SettingsSection.photos =>
        'Сжатие фото ${on(s.compressImages)} · выбор, дата, '
            'сжать уже добавленные',
      SettingsSection.voices =>
        'Языки перевода, голоса, текст с фото и другие части',
      SettingsSection.storage =>
        '${_storageBytes == null ? '' : 'Занято ${formatSize(_storageBytes!)} · '}'
            'корзина ${s.trashDays} дн. · '
            'версий ${s.history ? 'по ${s.historyKeep}' : 'не храню'}',
      SettingsSection.reminders =>
        'Дни рождения ${on(s.birthdayReminders)} · '
            'персонажей ${on(s.characterBirthdays)}',
      SettingsSection.security =>
        'Отпечаток ${on(s.biometrics && app.biometricsReady)} · '
            '${_lockLabel(s.autoLockSeconds).toLowerCase()}',
      SettingsSection.backup => 'Автокопия: ${_autoBackupLabel(s)}',
      SettingsSection.about =>
        'Записей: ${vault.all.where((n) => !n.isFolder).length} · '
            'обновление приложения',
    };
  }

  /// Photos, videos, sounds and files in notes, by kind.
  String _storageLabel(Vault vault) {
    final by = <AttachmentKind, int>{};
    for (final n in vault.all) {
      for (final a in n.attachments) {
        by[a.kind] = (by[a.kind] ?? 0) + a.size;
      }
    }
    final parts = [
      for (final (k, label) in const [
        (AttachmentKind.image, 'фото'),
        (AttachmentKind.video, 'видео'),
        (AttachmentKind.audio, 'звук'),
        (AttachmentKind.file, 'файлы'),
      ])
        if ((by[k] ?? 0) > 0) '$label ${formatSize(by[k]!)}',
    ];
    final all = _storageBytes == null
        ? ''
        : 'Всего ${formatSize(_storageBytes!)}';
    if (parts.isEmpty) return all.isEmpty ? 'Вложений нет' : all;
    return [if (all.isNotEmpty) all, parts.join(', ')].join(': ');
  }

  List<_I> _items(
    BuildContext context,
    AppState app,
    Vault vault,
    AppSettings s,
  ) => [
    _I(
      _Sec.storage,
      icon: Icons.pie_chart_outline,
      group: 'Место',
      ListTile(
        key: const Key('place'),
        title: const Text('Что сколько занимает'),
        subtitle: Text(
          '${_storageLabel(vault)} · видео, корзина, история, голоса, копии — и очистить',
        ),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const PlaceScreen()),
        ),
      ),
      words: 'Место память занимает очистить освободить размер фото видео звук',
    ),
    _I(
      _Sec.look,
      icon: Icons.brightness_6_outlined,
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
                showCheckmark: false,
                selected: s.theme == t,
                onSelected: (_) =>
                    app.updateSettings(vault.settings.copyWith(theme: t)),
              ),
          ],
        ),
      ),
    ),
    _I(
      _Sec.look,
      icon: Icons.format_size,
      ListTile(
        title: const Text('Размер текста'),
        subtitle: Wrap(
          spacing: 8,
          children: [
            for (final f in AppSettings.textScales)
              ChoiceChip(
                key: Key('textScale_$f'),
                label: Text('${(f * 100).round()}%'),
                showCheckmark: false,
                selected: s.textScale == f,
                onSelected: (_) =>
                    app.updateSettings(vault.settings.copyWith(textScale: f)),
              ),
          ],
        ),
      ),
    ),
    _I(
      _Sec.look,
      icon: Icons.color_lens_outlined,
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
    ),
    _I(
      _Sec.menus,
      icon: Icons.view_list_outlined,
      group: 'Главная',
      SwitchListTile(
        title: const Text('Главная списком'),
        subtitle: const Text('Для папок — отдельно, кнопкой сортировки внизу'),
        value: s.rootList,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(rootList: v)),
      ),
    ),
    _I(
      _Sec.look,
      icon: Icons.image_outlined,
      group: 'Заметки и папки',
      ListTile(
        key: const Key('noteCovers'),
        title: const Text('Обложка заметок'),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: 'first',
                label: FittedBox(child: Text('Первое фото')),
              ),
              ButtonSegment(
                value: 'last',
                label: FittedBox(child: Text('Последнее')),
              ),
              ButtonSegment(value: 'none', label: Text('Нет')),
            ],
            selected: {s.views[noteCoversKey] as String? ?? 'first'},
            onSelectionChanged: (v) => app.keepView(noteCoversKey, v.first),
          ),
        ),
      ),
      words: 'обложка фото значок листок превью',
    ),
    _I(
      _Sec.look,
      icon: Icons.folder_special_outlined,
      group: 'Заметки и папки',
      SwitchListTile(
        key: const Key('folderCovers'),
        title: const Text('Картинки на папках'),
        subtitle: const Text(
          'До двух обложек изнутри, на папках с паролем никогда',
        ),
        value: s.views[folderCoversKey] != false,
        onChanged: (v) => app.keepView(folderCoversKey, v),
      ),
      words: 'обложка папка превью',
    ),
    _I(
      _Sec.look,
      icon: Icons.grid_view,
      group: 'Заметки и папки',
      ListTile(
        title: const Text('Колонок в сетке'),
        subtitle: const Text('Или щипком в папке'),
        trailing: SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 3, label: Text('3')),
            ButtonSegment(value: 4, label: Text('4')),
            ButtonSegment(value: 5, label: Text('5')),
          ],
          showSelectedIcon: false,
          selected: {s.gridColumns.clamp(3, 5)},
          onSelectionChanged: (v) =>
              app.updateSettings(vault.settings.copyWith(gridColumns: v.first)),
        ),
      ),
    ),
    _I(
      _Sec.menus,
      icon: Icons.add_box_outlined,
      group: 'Меню',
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
    ),
    _I(
      _Sec.notes,
      icon: Icons.dashboard_customize_outlined,
      group: 'Что в заметке',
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
    ),
    _I(
      _Sec.menus,
      icon: Icons.menu_open,
      group: 'Меню',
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
    ),
    _I(
      _Sec.menus,
      icon: Icons.view_agenda_outlined,
      group: 'Главная',
      ListTile(
        key: const Key('homeBlocks'),
        title: const Text('Блоки Главной'),
        subtitle: Text(
          [
            for (final (b, on) in homeBlocks(s))
              if (on) b.label,
          ].join(', '),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const HomeBlocksScreen()),
        ),
      ),
      words: 'главная порядок продолжить сегодня выходит напоминания недавнее',
    ),
    _I(
      _Sec.notes,
      icon: Icons.smart_button_outlined,
      group: 'Что в заметке',
      ListTile(
        key: const Key('noteQuickSet'),
        title: const Text('Кнопки в заметке'),
        subtitle: Text(switch (quickLines(s)) {
          [] => 'Свои 4–5 частых под названием. Сейчас нет',
          final l => l.map((x) => x.label).join(', '),
        }),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openQuickButtons(context),
      ),
      words: 'кнопки заметка панель свои быстрые',
    ),
    for (final m in OwnMenu.values)
      _I(
        _Sec.notes,
        icon: Icons.more_vert,
        group: 'Что в заметке',
        ListTile(
          key: Key(m.key),
          title: Text(m.title),
          subtitle: const Text('Что видно сразу, а что под «Ещё»'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openMenuOrder(context, m),
        ),
        words: 'меню пункты порядок ещё',
      ),
    _I(
      _Sec.notes,
      icon: Icons.star_half,
      group: 'Что в заметке',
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
    ),
    _I(
      _Sec.notes,
      icon: Icons.visibility_outlined,
      group: 'Как открывать',
      SwitchListTile(
        title: const Text('Открывать заметки в режиме просмотра'),
        subtitle: const Text('Изменить можно после нажатия на карандаш'),
        value: s.openInViewMode,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(openInViewMode: v)),
      ),
    ),
    _I(
      _Sec.notes,
      icon: Icons.history,
      group: 'Как открывать',
      SwitchListTile(
        key: const Key('reopenLast'),
        title: const Text('Открывать там, где остановились'),
        subtitle: const Text(
          'Папка или заметка, которая была открыта последней',
        ),
        value: s.reopenLast,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(reopenLast: v)),
      ),
    ),
    _I(
      _Sec.anime,
      icon: Icons.link,
      SwitchListTile(
        key: const Key('linkNames'),
        title: const Text('Имена в заметках серий — ссылками'),
        subtitle: const Text(
          'Под текстом серии — персонажи, которых он называет',
        ),
        value: s.linkNames,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(linkNames: v)),
      ),
    ),
    _I(
      _Sec.storage,
      icon: Icons.delete_outline,
      group: 'Корзина',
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
    ),
    _I(
      _Sec.storage,
      icon: Icons.rule,
      group: 'Корзина',
      ListTile(
        key: const Key('trashRules'),
        title: const Text('Правила корзины'),
        subtitle: Text(switch (trashRules(s).where((r) => r.on).length) {
          0 =>
            'Свой срок для видео, больших фото, заметок — по типу, '
                'размеру, названию',
          final n => '$n ${manyWord(n, 'правило', 'правила', 'правил')}',
        }),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const TrashRulesScreen()),
        ),
      ),
      words: 'Правила корзины фильтр срок удалять видео фото размер',
    ),
    _I(
      _Sec.storage,
      icon: Icons.restore_page_outlined,
      group: 'История версий',
      SwitchListTile(
        title: const Text('Хранить прошлые версии заметок'),
        subtitle: const Text('Зашифрованы. Меню ⋮ → «История версий»'),
        value: s.history,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(history: v)),
      ),
    ),
    _I(
      _Sec.storage,
      icon: Icons.format_list_numbered,
      group: 'История версий',
      ListTile(
        key: const Key('historyKeep'),
        enabled: s.history,
        title: const Text('Сколько версий хранить'),
        subtitle: const Text(
          'На каждую заметку, лишние удалятся при её изменении',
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
    ),
    if (s.history)
      _I(
        _Sec.storage,
        icon: Icons.difference_outlined,
        group: 'История версий',
        SwitchListTile(
          key: const Key('showChanges'),
          title: const Text('Показывать, что изменилось'),
          subtitle: const Text('Полоска вверху заметки, один раз на изменение'),
          value: s.showChanges,
          onChanged: (v) => context.app.updateSettings(
            context.vault.settings.copyWith(showChanges: v),
          ),
        ),
      ),
    _I(
      _Sec.storage,
      icon: Icons.auto_delete_outlined,
      group: 'История версий',
      ListTile(
        key: const Key('historyDays'),
        title: const Text('Удалять старую историю сама'),
        subtitle: Text(
          s.historyDays == 0
              ? 'Нет: версии хранятся всегда'
              : 'У заметок, которые не меняли ${daysLabel(s.historyDays)}. '
                    'Сами заметки остаются',
        ),
        onTap: () => _historyDays(s.historyDays),
      ),
    ),
    if (context.services.smartTranslator != null)
      _I(
        _Sec.voices,
        icon: Icons.translate,
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Кто переводит', style: TextStyle(fontSize: 15.5)),
              const SizedBox(height: 6),
              SmartChoice(onChanged: () => setState(() {})),
            ],
          ),
        ),
        words: 'переводчик лёгкий умный разговорный яндекс перевод',
      ),
    _I(
      _Sec.voices,
      icon: Icons.extension_outlined,
      ListTile(
        key: const Key('extraParts'),
        title: const Text('Дополнительные части'),
        subtitle: const Text(
          'Голоса, узнавание персонажей, текст с фото, вырезание фигур: '
          'скачать или удалить',
        ),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const PartsScreen()),
        ),
      ),
      words:
          'Дополнительные части скачать удалить модели нейросеть место '
          'голоса речь персонажи текст фото вырезать',
    ),
    _I(
      _Sec.voices,
      icon: Icons.record_voice_over_outlined,
      ListTile(
        key: const Key('voices'),
        title: const Text('Голоса для чтения вслух'),
        subtitle: Text(
          VoiceStore.instance.ready
              ? 'На телефоне: ${VoiceStore.instance.have.length}. Словарь '
                    'произношения, качество'
              : 'Рассказы голосом, без интернета. Скачать, послушать',
        ),
        onTap: () async {
          await Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const VoicesScreen()),
          );
          if (mounted) setState(() {});
        },
      ),
      words: 'Голоса для чтения вслух озвучка рассказы слушать словарь',
    ),
    _I(
      _Sec.anime,
      icon: Icons.visibility_off_outlined,
      SwitchListTile(
        key: const Key('hideSpoilers'),
        title: const Text('Скрывать то, что дальше моей серии'),
        subtitle: const Text(
          'Персонажи, бои и техники оттуда размыты, нажатие открывает',
        ),
        value: s.hideSpoilers,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(hideSpoilers: v)),
      ),
    ),
    _I(
      _Sec.anime,
      icon: Icons.sync,
      ListTile(
        key: const Key('libraryRefresh'),
        title: const Text('Обновить библиотеку из Shikimori'),
        subtitle: const Text(
          'Описания, постеры, даты, сезоны. Ваши оценки, просмотры и фото '
          'не меняются',
        ),
        onTap: () => pickLibraryRefresh(context),
      ),
    ),
    _I(
      _Sec.anime,
      icon: Icons.image_search,
      ListTile(
        key: const Key('posterSourcesTile'),
        title: const Text('Откуда постеры'),
        subtitle: Text(posterSourcesLabel(s)),
        onTap: () => pickPosterSources(context),
      ),
    ),
    _I(
      _Sec.anime,
      icon: Icons.key_outlined,
      ListTile(
        key: const Key('tmdbKeyTile'),
        title: const Text('Ключ TMDB'),
        subtitle: Text(
          s.tmdbKey.isEmpty
              ? 'Нет. Бесплатный ключ — на themoviedb.org, раздел API'
              : 'Есть (…${s.tmdbKey.substring(s.tmdbKey.length - 4)}). '
                    'TMDB — в «Откуда постеры», порядок там же',
        ),
        onTap: () => pickTmdbKey(context),
      ),
      words: 'ключ TMDB api постеры',
    ),
    _I(
      _Sec.menus,
      icon: Icons.translate,
      group: 'Главная',
      SwitchListTile(
        key: const Key('homeTranslateOn'),
        title: const Text('Значок переводчика на главной'),
        subtitle: const Text('Сверху, рядом с фильтром'),
        value: s.views['homeTranslate'] != false,
        onChanged: (v) => app.keepView('homeTranslate', v),
      ),
      words: 'переводчик перевод главная значок',
    ),
    _I(
      _Sec.menus,
      icon: Icons.play_circle_outline,
      group: 'Главная',
      SwitchListTile(
        key: const Key('homeNext'),
        title: const Text('«Продолжить» на главной'),
        subtitle: const Text(
          'Тайтлы, комиксы, рассказы и видео, оставленные на середине',
        ),
        value: stripShown(context),
        onChanged: (v) => app.keepView('homeNext', v),
      ),
      words: 'продолжить смотреть читать главная убрать',
    ),
    if (offHomeForGood(vault.allNotes()) case final off when off.isNotEmpty)
      _I(
        _Sec.menus,
        icon: Icons.undo,
        group: 'Главная',
        ListTile(
          key: const Key('homeBack'),
          title: Text('Вернуть в «Продолжить»: ${off.length}'),
          subtitle: Text(
            off.map((n) => n.displayTitle).join(', '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => backOnHome(context, off),
        ),
        words: 'продолжить убранные главная',
      ),
    _I(
      _Sec.reminders,
      icon: Icons.new_releases_outlined,
      SwitchListTile(
        key: const Key('releaseBanner'),
        title: const Text('«Сегодня выходит»'),
        subtitle: const Text('На главной — серии и анонсы на сегодня и завтра'),
        value: s.releaseBanner,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(releaseBanner: v)),
      ),
    ),
    _I(
      _Sec.photos,
      icon: Icons.photo_size_select_large,
      SwitchListTile(
        title: const Text('Сжимать фото'),
        subtitle: const Text(
          'В 3–10 раз меньше места, на экране телефона разницы не видно',
        ),
        value: s.compressImages,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(compressImages: v)),
      ),
    ),
    _I(
      _Sec.photos,
      icon: Icons.photo_library_outlined,
      SwitchListTile(
        key: const Key('ownPicker'),
        title: const Text('Выбирать фото в окне Notty'),
        subtitle: const Text('Выключено: откроется галерея телефона'),
        value: s.ownPicker,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(ownPicker: v)),
      ),
    ),
    _I(
      _Sec.photos,
      icon: Icons.event_outlined,
      SwitchListTile(
        key: const Key('keepFileDate'),
        title: const Text('Скачивать с прежней датой'),
        subtitle: const Text(
          'В галерее встанет на свой день. Выключено: на сегодня',
        ),
        value: s.keepFileDate,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(keepFileDate: v)),
      ),
      words: 'сохранить на телефон дата время скриншот галерея сегодня',
    ),
    _I(
      _Sec.photos,
      icon: Icons.compress,
      ListTile(
        key: const Key('compressExisting'),
        title: const Text('Сжать уже добавленные фото'),
        subtitle: const Text('Освободить место, которое занимают старые фото'),
        onTap: () => compressExistingPhotos(context),
      ),
    ),
    _I(
      _Sec.photos,
      icon: Icons.video_settings,
      ListTile(
        key: const Key('shrinkExisting'),
        title: const Text('Сжать уже добавленные видео'),
        subtitle: const Text(
          'Сначала видно, сколько освободится. Закрытые папки не показаны',
        ),
        onTap: () => openShrink(context, allMedia(context.vault)),
      ),
    ),
    _I(
      _Sec.storage,
      icon: Icons.folder_zip,
      group: 'Место',
      ListTile(
        key: const Key('exportsList'),
        title: const Text('Выгруженные файлы'),
        subtitle: const Text(
          'Файлы папок за последние сутки: отправить или сохранить ещё раз',
        ),
        onTap: () => openExports(context),
      ),
    ),
    _I(
      _Sec.reminders,
      icon: Icons.cake_outlined,
      SwitchListTile(
        title: const Text('Дни рождения'),
        subtitle: const Text('Уведомление в 9:00 в день рождения человека'),
        value: s.birthdayReminders,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(birthdayReminders: v)),
      ),
    ),
    _I(
      _Sec.reminders,
      icon: Icons.celebration_outlined,
      SwitchListTile(
        key: const Key('characterBirthdays'),
        title: const Text('Дни рождения персонажей'),
        subtitle: const Text('Из анкеты персонажа: «День рождения»'),
        value: s.characterBirthdays,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(characterBirthdays: v)),
      ),
    ),
    _I(
      _Sec.reminders,
      icon: Icons.title,
      SwitchListTile(
        title: const Text('Название заметки в уведомлении'),
        subtitle: const Text(
          'Выключено: просто «Напоминание». Для папок с паролем и скрытого '
          'по возрасту так всегда',
        ),
        value: s.notificationTitles,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(notificationTitles: v)),
      ),
    ),
    _I(
      _Sec.security,
      icon: Icons.public_off,
      group: 'Интернет',
      SwitchListTile(
        key: const Key('offline'),

        title: const Text('Без интернета'),
        subtitle: const Text(
          'Ни постеров, ни обновлений, ни скачивания. Ссылки откроет браузер '
          'телефона',
        ),
        value: s.offline,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(offline: v)),
      ),
      words: 'Интернет сеть связь офлайн запретить данные отправка',
    ),
    // In the decoy it would tell of the real one.
    if (!app.isDecoy)
      _I(
        _Sec.security,
        icon: Icons.travel_explore,
        group: 'Интернет',
        ListTile(
          key: const Key('netLog'),
          title: const Text('Куда обращалось приложение'),
          subtitle: const Text('Какие сайты, зачем и когда'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const NetScreen()),
          ),
        ),
        words: 'Интернет сайты журнал связь данные отправка',
      ),
    _I(
      _Sec.security,
      icon: Icons.password,
      group: 'Вход',
      _Tile(
        title: 'Сменить мастер-пароль',
        subtitle: 'Заметки перешифровывать не нужно — это мгновенно',
        onTap: _changePassword,
      ),
    ),
    if (!app.isDecoy)
      _I(
        _Sec.security,
        icon: Icons.theater_comedy_outlined,
        group: 'Вход',
        const _DecoyTile(),
        words: 'Ложный пароль второй блокнот',
      ),
    _I(
      _Sec.security,
      icon: Icons.fingerprint,
      group: 'Вход',
      SwitchListTile(
        title: const Text('Вход по отпечатку'),
        subtitle: Text(
          _bioAvailable == false
              ? 'На телефоне не настроен отпечаток'
              : 'Пароль всё равно помните: он нужен после восстановления',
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
    ),
    _I(
      _Sec.security,
      icon: Icons.lock_clock_outlined,
      group: 'Вход',
      ListTile(
        key: const Key('autoLock'),
        title: const Text('Автоблокировка'),
        subtitle: Text(_lockLabel(s.autoLockSeconds)),
        onTap: _pickAutoLock,
      ),
    ),
    _I(
      _Sec.security,
      icon: Icons.folder_off_outlined,
      group: 'Что видят другие',
      SwitchListTile(
        key: const Key('relockOnLeave'),
        title: const Text('Закрывать папку при выходе'),
        subtitle: const Text(
          'Выключено: папка с паролем открыта, пока открыто приложение',
        ),
        value: s.relockOnLeave,
        onChanged: (v) =>
            app.updateSettings(vault.settings.copyWith(relockOnLeave: v)),
      ),
      words: 'папка пароль закрыть выход блокировка',
    ),
    _I(
      _Sec.security,
      icon: Icons.screenshot_outlined,
      group: 'Что видят другие',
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
    ),
    _I(
      _Sec.security,
      icon: Icons.content_paste_off,
      group: 'Что видят другие',
      ListTile(
        key: const Key('clipboardClear'),
        title: const Text('Очищать буфер после копирования пароля'),
        subtitle: Text(
          '${clipboardLabel(s.clipboardSeconds)} · пароли, PIN, CVV, номер карты',
        ),
        onTap: _pickClipboard,
      ),
    ),
    _I(
      _Sec.security,
      icon: Icons.verified_user_outlined,
      group: 'Вход',
      _Tile(
        title: 'Где спрашивать отпечаток или пароль',
        subtitle: 'Папки, скрытое, удаление навсегда, выгрузка',
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const AskAtScreen()),
        ),
      ),
      words: 'лицо палец подтверждение',
    ),
    _I(
      _Sec.security,
      icon: Icons.eighteen_up_rating_outlined,
      group: 'Что видят другие',
      _Tile(
        title: 'Что показывать',
        subtitle: 'Обычное, 16+, 18+ и «Показать другому»',
        onTap: () => openAges(context),
      ),
      words: 'фильтр возраст скрыть взрослое',
    ),
    _I(
      _Sec.backup,
      icon: Icons.computer,
      group: 'Перенос',
      ListTile(
        key: const Key('pcLink'),
        title: const Text('Связь с компьютером'),
        subtitle: const Text(
          'Файлы туда и обратно по Wi-Fi, без кабеля и интернета',
        ),
        onTap: () => Navigator.push<void>(
          context,
          MaterialPageRoute(builder: (_) => const PcLinkScreen()),
        ),
      ),
      words: 'ноутбук передать принять файлы wi-fi вайфай кабель',
    ),
    _I(
      _Sec.backup,
      icon: Icons.download,
      group: 'Перенос',
      ListTile(
        key: const Key('packImport'),
        title: const Text('Загрузить папку из файла'),
        subtitle: const Text(
          'Файл .notty, выгруженный из папки (удержание папки → «Выгрузить»)',
        ),
        onTap: () => importFolderFlow(context, null),
      ),
    ),
    _I(
      _Sec.backup,
      icon: Icons.call_split,
      group: 'Перенос',
      ListTile(
        key: const Key('splitBig'),
        title: const Text('Разделить большой файл'),
        subtitle: const Text(
          'На части до 2 или 4 ГБ: .notty, архив, комикс, видео, любой файл',
        ),
        onTap: () => splitPicked(context),
      ),
      words: 'телеграм telegram части куски apk архив большой',
    ),
    _I(
      _Sec.backup,
      icon: Icons.join_full,
      group: 'Перенос',
      ListTile(
        key: const Key('joinParts'),
        title: const Text('Собрать из частей'),
        subtitle: const Text('Выберите все части сразу: выйдет целый файл'),
        onTap: () => joinPartsFlow(context),
      ),
      words: 'склеить объединить куски',
    ),
    _I(
      _Sec.backup,
      icon: Icons.backup_outlined,
      group: 'Копии',
      ListTile(
        key: const Key('autoBackup'),
        title: const Text('Автоматическая копия'),
        subtitle: Text(_autoBackupLabel(s)),
        onTap: _pickAutoBackup,
      ),
    ),
    if (s.autoBackupDays > 0)
      _I(
        _Sec.backup,
        icon: Icons.filter_none,
        group: 'Копии',
        ListTile(
          title: const Text('Сколько копий хранить'),
          trailing: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('1')),
              ButtonSegment(value: 3, label: Text('3')),
              ButtonSegment(value: 5, label: Text('5')),
            ],
            showSelectedIcon: false,
            selected: {
              s.autoBackupKeep <= 1 ? 1 : (s.autoBackupKeep <= 3 ? 3 : 5),
            },
            onSelectionChanged: (v) => app.updateSettings(
              vault.settings.copyWith(autoBackupKeep: v.first),
            ),
          ),
        ),
      ),
    _I(
      _Sec.backup,
      icon: Icons.checklist,
      group: 'Копии',
      ListTile(
        key: const Key('autoCopyParts'),
        title: const Text('Что класть в автокопию'),
        subtitle: Text(copyWords(s.autoCopySkip)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final skip = await chooseCopyParts(
            context,
            skip: s.autoCopySkip,
            title: 'Что класть в автокопию',
            ok: 'ГОТОВО',
          );
          if (skip == null || !context.mounted) return;
          await app.updateSettings(
            app.vault.settings.copyWith(autoCopySkip: skip),
          );
        },
      ),
      words: 'видео и главы манги фото файлы без вложений только записи',
    ),
    _I(
      _Sec.backup,
      icon: Icons.inventory_2_outlined,
      group: 'Копии',
      ListTile(
        key: const Key('copies'),
        title: const Text('Мои копии'),
        subtitle: const Text(
          'Проверить, открывается ли копия, отправить или восстановить',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const BackupsScreen()),
        ),
      ),
      words: 'проверка резервная копия целая',
    ),
    _I(
      _Sec.backup,
      icon: Icons.fact_check_outlined,
      group: 'Копии',
      ListTile(
        key: const Key('checkFiles'),
        title: const Text('Проверить фото и файлы'),
        subtitle: const Text(
          'Открывается ли каждое фото, видео и файл в заметках',
        ),
        onTap: () => checkPhone(context),
      ),
      words: 'целые пропали недоступны изображения проверка сохранность',
    ),
    _I(
      _Sec.backup,
      icon: Icons.play_for_work,
      group: 'Копии',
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
    ),
    _I(
      _Sec.backup,
      icon: Icons.save_alt,
      group: 'Копии',
      _Tile(
        title: 'Создать резервную копию',
        subtitle: 'Один зашифрованный файл, откроется текущим мастер-паролем',
        onTap: _export,
      ),
    ),
    _I(
      _Sec.backup,
      icon: Icons.settings_backup_restore,
      group: 'Копии',
      _Tile(
        title: 'Восстановить из копии',
        subtitle: 'Текущие данные будут заменены данными из файла',
        onTap: _import,
      ),
    ),
    _I(
      _Sec.about,
      const UpdateSection(),
      words: 'Обновление приложения версия скачать установить',
    ),
    if (entryWords(context.app.entry) case final t when t.isNotEmpty)
      _I(
        _Sec.about,
        icon: Icons.timer_outlined,
        ListTile(
          key: const Key('entryTimes'),
          title: const Text('Сколько занял вход'),
          subtitle: Text(t),
        ),
        words: 'Скорость входа запуск долго открывается секунды',
      ),
    // In the decoy it would tell of the real one.
    if (!context.app.isDecoy)
      _I(
        _Sec.about,
        icon: Icons.speed,
        ListTile(
          key: const Key('slowLog'),
          title: const Text('Где притормаживает'),
          subtitle: const Text('Какие экраны замирали и насколько'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(builder: (_) => const SlowScreen()),
          ),
        ),
        words: 'Тормозит лагает зависает медленно скорость задержки журнал',
      ),
    _I(
      _Sec.about,
      icon: Icons.info_outline,
      ListTile(
        title: const Text('Notty'),
        subtitle: Text(
          'Записей: ${vault.all.where((n) => !n.isFolder).length}, '
          'папок: ${vault.all.where((n) => n.isFolder).length}'
          '${_storageBytes == null ? '' : ', занято ${formatSize(_storageBytes!)}'}'
          '${vault.broken.isEmpty ? '' : '\nПовреждённых файлов: ${vault.broken.length}'}',
        ),
      ),
    ),
    _I(
      _Sec.about,
      icon: Icons.auto_stories_outlined,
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
    ),
  ];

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
    final bad = context.app.lastBackupError;
    return '$every, при открытии приложения. Последняя: $last'
        '${bad == null ? '' : '\nСейчас не удалась: $bad'}';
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
      check: (s) async =>
          await app.isPassword(s) ? null : 'Текущий пароль неверный',
    );
    if (old == null || !mounted) return;
    final now = await askNewPassword(
      context,
      'Новый мастер-пароль',
      again: 'Повторите новый пароль',
      check: (s) async =>
          shortPassword(s) ??
          (await app.isDecoyPassword(s)
              ? 'Этот пароль уже стоит как ложный — выберите другой'
              : null),
    );
    if (now == null || !mounted) return;
    try {
      await app.changePassword(old, now);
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
    final skip = await chooseCopyParts(
      context,
      skip: app.vault.settings.copySkip,
      title: 'Что положить в копию',
      ok: 'СОЗДАТЬ КОПИЮ',
    );
    if (skip == null || !mounted) return;
    unawaited(app.updateSettings(app.vault.settings.copyWith(copySkip: skip)));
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
      final f = await app.store.exportBackup(
        File('${dir.path}/$name'),
        without: app.vault.filesOf(skip),
        skipped: skip,
      );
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
    final f = await context.services.pickBackup();
    if (f != null && mounted) await restoreCopy(context, f);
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
    padding: const EdgeInsets.fromLTRB(22, 14, 16, 4),
    child: Text(
      text,
      style: TextStyle(
        color: context.accent,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// Rows that belong together, on one sheet with thin lines between.
class _Sheet extends StatelessWidget {
  final List<Widget> rows;
  const _Sheet(this.rows);
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(10, 6, 10, 6),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: NColors.panel,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 50,
                color: NColors.textDim.withValues(alpha: 0.18),
              ),
            r,
          ],
        ],
      ),
    ),
  );
}

/// One setting with its picture at the left; what opens something has an
/// arrow.
class _Line extends StatelessWidget {
  final _I item;
  const _Line(this.item);
  @override
  Widget build(BuildContext context) {
    final child = item.child;
    final words = Theme.of(context).textTheme;
    final opens = switch (child) {
      ListTile(:final onTap, :final trailing) =>
        onTap != null && trailing == null,
      _Tile() || _DecoyTile() => true,
      _ => false,
    };
    if (item.icon == null) return child;
    return Row(
      children: [
        const SizedBox(width: 14),
        Icon(item.icon, size: 22, color: NColors.textDim),
        Expanded(
          child: ListTileTheme.merge(
            contentPadding: EdgeInsets.only(left: 14, right: opens ? 4 : 12),
            titleTextStyle: words.bodyLarge!.copyWith(
              fontSize: 15.5,
              color: NColors.text,
            ),
            subtitleTextStyle: words.bodyMedium!.copyWith(
              fontSize: 13,
              color: NColors.textDim,
            ),
            child: child,
          ),
        ),
        if (opens)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Icon(Icons.chevron_right, color: NColors.textDim),
          ),
      ],
    );
  }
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
  Widget build(BuildContext context) =>
      ListTile(title: Text(title), subtitle: Text(subtitle), onTap: onTap);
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
        isScrollControlled: true,
        useSafeArea: true,
        builder: (c) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  key: const Key('decoyChange'),
                  leading: const Icon(Icons.password),
                  title: const Text('Задать другой ложный пароль'),
                  subtitle: const Text(
                    'Ложный блокнот начнётся заново, пустым',
                  ),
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
    final p1 = await askNewPassword(
      context,
      'Ложный пароль',
      hint: 'не такой, как настоящий',
      again: 'Повторите ложный пароль',
      check: (s) async =>
          shortPassword(s) ??
          (await app.isPassword(s)
              ? 'Это пароль от настоящего блокнота'
              : null),
    );
    if (p1 == null || !mounted) return;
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
  Widget build(BuildContext context) => ListTile(
    key: const Key('decoyPassword'),
    title: const Text('Ложный пароль'),
    subtitle: Text(
      _set == true
          ? 'Задан: при входе с ним откроется отдельный пустой блокнот'
          : 'Если заставят открыть: другой пароль покажет пустой блокнот',
    ),
    onTap: _tap,
  );
}

/// The sections of the settings.
String daysLabel(int n) => '$n ${manyWord(n, 'день', 'дня', 'дней')}';

/// A number of days: typed, or one of the usual ones.
class _DaysDialog extends StatefulWidget {
  final int now;
  const _DaysDialog(this.now);

  @override
  State<_DaysDialog> createState() => _DaysDialogState();
}

class _DaysDialogState extends State<_DaysDialog> {
  late final _c = TextEditingController(
    text: widget.now == 0 ? '' : '${widget.now}',
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = int.tryParse(_c.text.trim());
    return AlertDialog(
      title: const Text('Удалять историю'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Если заметку не меняли столько дней:'),
            TextField(
              key: const Key('daysText'),
              controller: _c,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                hintText: 'Любое число',
                suffixText: 'дней',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final (d, label) in const [
                  (1, 'День'),
                  (3, '3 дня'),
                  (7, 'Неделя'),
                  (30, 'Месяц'),
                  (365, 'Год'),
                ])
                  ActionChip(
                    key: Key('days_$d'),
                    label: Text(label),
                    onPressed: () => setState(() => _c.text = '$d'),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('daysNever'),
          onPressed: () => Navigator.pop(context, 0),
          child: const Text('НЕ УДАЛЯТЬ'),
        ),
        TextButton(
          key: const Key('daysOk'),
          onPressed: n == null || n < 1 || n > 36500
              ? null
              : () => Navigator.pop(context, n),
          child: const Text('ГОТОВО'),
        ),
      ],
    );
  }
}

enum SettingsSection {
  look('Вид', Icons.palette_outlined),
  menus('Главная и меню', Icons.home_outlined),
  notes('Заметки', Icons.notes),
  anime('Аниме, комиксы, тайтлы', Icons.movie_outlined),
  photos('Фото и видео', Icons.photo_library_outlined),
  voices('Переводчик и голоса', Icons.translate),
  reminders('Уведомления', Icons.notifications_none),
  security('Безопасность', Icons.lock_outline),
  backup('Копии и перенос', Icons.backup_outlined),
  storage('Место, корзина, история', Icons.pie_chart_outline),
  about('О приложении и обновление', Icons.info_outline);

  const SettingsSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

typedef _Sec = SettingsSection;

/// One setting: its section and the words search finds it by.
class _I {
  _I(this.sec, this.child, {String? words, this.group = '', this.icon})
    : text = words ?? _words(child);
  final SettingsSection sec;

  /// The heading it stands under in its section.
  final String group;
  final Widget child;
  final String text;
  final IconData? icon;

  static String _words(Widget w) {
    String t(Widget? x) => x is Text ? (x.data ?? '') : '';
    return switch (w) {
      SwitchListTile(:final title, :final subtitle) =>
        '${t(title)} ${t(subtitle)}',
      ListTile(:final title, :final subtitle) => '${t(title)} ${t(subtitle)}',
      _Tile(:final title, :final subtitle) => '$title $subtitle',
      _ => '',
    };
  }
}

/// «до экрана входа 0,4 с · пароль 0,3 с · 1200 записей 1,1 с».
String entryWords(EntryTimes e) {
  String s(Duration d) =>
      '${(d.inMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} с';
  return [
    if (e.start case final d?) 'до первого экрана ${s(d)}',
    if (e.password case final d?) 'проверка пароля ${s(d)}',
    if (e.notes case final d?) 'чтение записей (${e.count}) ${s(d)}',
    if (e.steps.isNotEmpty)
      '· ${[for (final (what, d) in e.steps) '$what ${s(d)}'].join(', ')}',
  ].join('\n');
}
