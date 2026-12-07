import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/updates.dart';
import '../app_scope.dart';
import '../theme.dart';

enum _Stage { idle, checking, latest, available, downloading, failed }

/// "Обновление": the installed version and a button that looks for a newer
/// one, downloads it and opens Android's installer. Nothing is sent to the
/// internet except the request for the release list.
class UpdateSection extends StatefulWidget {
  /// The installed build (CI's run number); overridable for tests.
  final int build;
  const UpdateSection({super.key, this.build = appBuild});

  @override
  State<UpdateSection> createState() => _UpdateSectionState();
}

class _UpdateSectionState extends State<UpdateSection> {
  _Stage _stage = _Stage.idle;
  Release? _release;
  double? _progress;
  String _error = '';

  String get _installed => widget.build > 0
      ? 'Версия ${versionName(widget.build)}'
      : 'Тестовая сборка';

  Future<void> _check() async {
    final services = context.services;
    setState(() => _stage = _Stage.checking);
    try {
      final r = parseRelease(
        await services.fetchJson(releasesApi),
        abi: currentAbi(),
      );
      if (!mounted) return;
      if (r == null) {
        setState(() {
          _stage = _Stage.failed;
          _error = 'Не удалось прочитать список версий';
        });
        return;
      }
      setState(() {
        _release = r;
        _stage = r.build > widget.build ? _Stage.available : _Stage.latest;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = 'Нет связи с GitHub. Проверьте интернет';
      });
    }
  }

  Future<void> _install() async {
    final r = _release!;
    final services = context.services;
    setState(() {
      _stage = _Stage.downloading;
      _progress = null;
    });
    try {
      final dir = await services.tempDir();
      final apk = File('${dir.path}/notty-update.apk');
      if (await apk.exists()) await apk.delete();
      await services.download(
        r.apkUrl,
        apk,
        onProgress: (got, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress = got / total);
        },
      );
      final err = await services.openFile(apk);
      if (!mounted) return;
      setState(() {
        _stage = err == null ? _Stage.available : _Stage.failed;
        _error = err == null ? '' : 'Не удалось открыть установщик: $err';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _error = 'Загрузка не удалась. Попробуйте ещё раз';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _release;
    final (String status, Color color) = switch (_stage) {
      _Stage.idle => ('Нажмите «Проверить»', NColors.textDim),
      _Stage.checking => ('Проверяю…', NColors.textDim),
      _Stage.latest => ('У вас последняя версия', NColors.ok),
      _Stage.available => ('Доступна версия ${r!.version}', NColors.yellow),
      _Stage.downloading => (
        _progress == null
            ? 'Скачиваю ${r!.version}…'
            : 'Скачиваю ${r!.version}: ${(_progress! * 100).round()}%',
        NColors.textDim,
      ),
      _Stage.failed => (_error, NColors.danger),
    };
    final busy = _stage == _Stage.checking || _stage == _Stage.downloading;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _installed,
                      key: const Key('updateVersion'),
                      style: const TextStyle(fontSize: 16),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      key: const Key('updateStatus'),
                      style: TextStyle(color: color, fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (_stage == _Stage.available)
                FilledButton.icon(
                  key: const Key('updateInstall'),
                  icon: const Icon(Icons.download),
                  label: const Text('Обновить'),
                  onPressed: _install,
                )
              else
                OutlinedButton.icon(
                  key: const Key('updateCheck'),
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                  label: const Text('Проверить'),
                  onPressed: busy ? null : _check,
                ),
            ],
          ),
          if (_stage == _Stage.downloading) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _progress),
          ],
          if (r != null &&
              r.build > widget.build &&
              _stage != _Stage.failed) ...[
            const SizedBox(height: 8),
            Text(
              'Что нового в ${r.version}'
              '${r.size > 0 ? ' (${formatSize(r.size)})' : ''}:',
              style: const TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            if (r.notes.isNotEmpty)
              Text(
                r.notes,
                maxLines: 12,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            const SizedBox(height: 6),
            const Text(
              'Заметки не пропадут: новая версия ставится поверх. '
              'В первый раз Android попросит разрешить установку из Notty.',
              style: TextStyle(color: NColors.textDim, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}
