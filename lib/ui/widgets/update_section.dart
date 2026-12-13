import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/updates.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../theme.dart';

enum UpdateStage { idle, checking, latest, available, downloading, failed }

/// The check and the download live outside the screen: leaving
/// "Настройки", locking or doing something else does not stop them.
/// One per app (per [PlatformServices]).
class UpdateJob extends ChangeNotifier {
  static final _jobs = Expando<UpdateJob>();
  static UpdateJob of(PlatformServices s) => _jobs[s] ??= UpdateJob();

  UpdateStage stage = UpdateStage.idle;
  Release? release;
  double? progress;
  String error = '';

  bool get busy =>
      stage == UpdateStage.checking || stage == UpdateStage.downloading;

  void _set(VoidCallback f) {
    f();
    notifyListeners();
  }

  Future<void> check(PlatformServices services, int build) async {
    if (busy) return;
    _set(() => stage = UpdateStage.checking);
    try {
      final r = parseRelease(
        await services.fetchJson(releasesApi),
        abi: currentAbi(),
      );
      if (r == null) {
        _set(() {
          stage = UpdateStage.failed;
          error = 'Не удалось прочитать список версий';
        });
        return;
      }
      _set(() {
        release = r;
        stage = r.build > build ? UpdateStage.available : UpdateStage.latest;
      });
    } catch (_) {
      _set(() {
        stage = UpdateStage.failed;
        error = 'Нет связи с GitHub. Проверьте интернет';
      });
    }
  }

  Future<void> install(PlatformServices services) async {
    final r = release;
    if (r == null || busy) return;
    _set(() {
      stage = UpdateStage.downloading;
      progress = null;
    });
    try {
      // No auto-lock while downloading, even in background.
      final err = await services.whileBusy(() async {
        final dir = await services.tempDir();
        final apk = File('${dir.path}/notty-update.apk');
        if (await apk.exists()) await apk.delete();
        await services.download(
          r.apkUrl,
          apk,
          onProgress: (got, total) {
            if (total <= 0) return;
            _set(() => progress = got / total);
          },
        );
        return services.openFile(apk);
      });
      _set(() {
        stage = err == null ? UpdateStage.available : UpdateStage.failed;
        error = err == null ? '' : 'Не удалось открыть установщик: $err';
      });
    } catch (_) {
      _set(() {
        stage = UpdateStage.failed;
        error = 'Загрузка не удалась. Попробуйте ещё раз';
      });
    }
  }
}

/// "Обновление": the installed version and a button that looks for a newer
/// one, downloads it and opens Android's installer. Nothing is sent to the
/// internet except the request for the release list.
class UpdateSection extends StatelessWidget {
  /// The installed build (CI's run number); overridable for tests.
  final int buildNo;
  const UpdateSection({super.key, this.buildNo = appBuild});

  String get _installed =>
      buildNo > 0 ? 'Версия ${versionName(buildNo)}' : 'Тестовая сборка';

  @override
  Widget build(BuildContext context) {
    final services = context.services;
    final job = UpdateJob.of(services);
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => _body(context, job, services),
    );
  }

  Widget _body(BuildContext context, UpdateJob job, PlatformServices services) {
    final r = job.release;
    final progress = job.progress;
    final (String status, Color color) = switch (job.stage) {
      UpdateStage.idle => ('Нажмите «Проверить»', NColors.textDim),
      UpdateStage.checking => ('Проверяю…', NColors.textDim),
      UpdateStage.latest => ('У вас последняя версия', NColors.ok),
      UpdateStage.available => (
        'Доступна версия ${r!.version}',
        NColors.yellow,
      ),
      UpdateStage.downloading => (
        progress == null
            ? 'Скачиваю ${r!.version}…'
            : 'Скачиваю ${r!.version}: ${(progress * 100).round()}%',
        NColors.textDim,
      ),
      UpdateStage.failed => (job.error, NColors.danger),
    };
    final busy = job.busy;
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
              if (job.stage == UpdateStage.available)
                FilledButton.icon(
                  key: const Key('updateInstall'),
                  icon: const Icon(Icons.download),
                  label: const Text('Обновить'),
                  onPressed: () => job.install(services),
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
                  onPressed: busy ? null : () => job.check(services, buildNo),
                ),
            ],
          ),
          if (job.stage == UpdateStage.downloading) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress),
          ],
          if (r != null &&
              r.build > buildNo &&
              job.stage != UpdateStage.failed) ...[
            const SizedBox(height: 8),
            Text(
              'Что нового в ${r.version}'
              '${r.size > 0 ? ' (${formatSize(r.size)})' : ''}:',
              style: TextStyle(color: NColors.textDim, fontSize: 12),
            ),
            if (r.notes.isNotEmpty)
              Text(
                r.notes,
                maxLines: 12,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            const SizedBox(height: 6),
            Text(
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
