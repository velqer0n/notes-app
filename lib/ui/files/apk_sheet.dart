/// An app's file (.apk): what it is, whether it is on the phone already and
/// will go onto it; installed, opened or looked into from here.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/attachments_view.dart' show formatSize;
import 'archive_screen.dart';

bool looksLikeApk(String name) => name.toLowerCase().endsWith('.apk');

/// What stands under the name; the second: why it cannot be installed.
(String, String?) apkWords(ApkInfo i) {
  final had = i.installed;
  final state = had == null
      ? 'на телефоне нет'
      : i.installedCode == i.code
      ? 'такая же уже стоит'
      : (i.installedCode ?? 0) < i.code
      ? 'стоит $had — это новее'
      : 'стоит $had — это старее';
  final why = i.minSdk > i.sdk
      ? 'Не встанет: нужен более новый Android'
      : !i.fits
      ? 'Не встанет: сделано для другого процессора'
      : had != null && !i.sameSign
      ? 'Поверх не встанет: подписано не тем, кто делал установленное. '
            'Будьте осторожны, это может быть подделка'
      : had != null && (i.installedCode ?? 0) > i.code
      ? 'Поверх не встанет: на телефоне версия новее'
      : null;
  return (state, why);
}

Future<void> openApk(
  BuildContext context,
  File f, {
  Attachment? attachment,
  Node? node,
}) async {
  final services = context.services;
  final i = await services.apkInfo(f);
  final size = await f.length();
  if (!context.mounted) return;
  final (state, why) = i == null ? ('', null) : apkWords(i);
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
              leading: i?.icon == null
                  ? const Icon(Icons.android, size: 40)
                  : Image.memory(i!.icon!, width: 44, height: 44),
              title: Text(i?.label ?? attachment?.name ?? 'Приложение'),
              subtitle: Text(
                i == null
                    ? '${formatSize(size)}\nСведения не читаются: файл '
                          'повреждён или неполный'
                    : 'версия ${i.version} · ${formatSize(size)}\n$state',
              ),
            ),
            if (why != null)
              ListTile(
                key: const Key('apkWhy'),
                leading: const Icon(Icons.warning_amber, color: NColors.danger),
                title: Text(why),
              ),
            ListTile(
              key: const Key('apkInstall'),
              leading: Icon(Icons.install_mobile, color: c.accent),
              title: Text(
                why != null
                    ? 'Всё равно попробовать'
                    : i?.installed == null
                    ? 'Установить'
                    : i!.installedCode == i.code
                    ? 'Установить заново'
                    : 'Обновить',
              ),
              subtitle: const Text('спросит сам Android'),
              onTap: () => Navigator.pop(c, 'install'),
            ),
            if (i?.installed != null)
              ListTile(
                key: const Key('apkOpen'),
                leading: const Icon(Icons.open_in_new),
                title: const Text('Открыть установленное'),
                onTap: () => Navigator.pop(c, 'open'),
              ),
            if (attachment != null)
              ListTile(
                key: const Key('apkInside'),
                leading: const Icon(Icons.folder_zip_outlined),
                title: const Text('Что внутри'),
                onTap: () => Navigator.pop(c, 'inside'),
              ),
            if (i != null && i.asks.isNotEmpty)
              ExpansionTile(
                key: const Key('apkAsks'),
                leading: const Icon(Icons.shield_outlined),
                title: Text('Что может просить: ${i.asks.length}'),
                children: [
                  for (final a in i.asks) ListTile(dense: true, title: Text(a)),
                ],
              ),
          ],
        ),
      ),
    ),
  );
  if (r == null || !context.mounted) return;
  switch (r) {
    case 'install':
      final err = await services.openFile(f);
      if (err != null && context.mounted) {
        showSnack(context, 'Установщик не открылся: $err');
      }
    case 'open':
      if (!await services.openApp(i!.id) && context.mounted) {
        showSnack(context, 'У этого приложения нет своего экрана');
      }
    case 'inside':
      await openArchive(context, attachment!, node: node);
  }
}
