import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/updates.dart';
import '../../services/apk_update.dart';
import '../../services/background_work.dart';
import '../../services/platform_services.dart';
import '../app_scope.dart';
import '../theme.dart';

enum UpdateStage {
  idle,
  checking,
  latest,
  available,
  downloading,
  verifying,
  ready,
  failed,
}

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

  /// The checked file of [release], once downloaded whole.
  File? file;

  bool get busy =>
      stage == UpdateStage.checking ||
      stage == UpdateStage.downloading ||
      stage == UpdateStage.verifying;

  void _set(VoidCallback f) {
    f();
    notifyListeners();
  }

  /// The installed build, as [check] was told: the patch starts from it.
  int _build = appBuild;

  Future<void> check(PlatformServices services, int build) async {
    if (busy) return;
    _build = build;
    _set(() => stage = UpdateStage.checking);
    try {
      Release? r;
      try {
        r = parseRelease(
          await services.fetchJson(releasesApi),
          abi: currentAbi(),
        );
      } catch (_) {
        // GitHub's API is sometimes out of reach when the site is not:
        // the release feed of the site says the same.
        r = parseReleaseFeed(
          await services.fetchText(releasesFeed),
          abi: currentAbi(),
        );
      }
      if (r == null) {
        _set(() {
          stage = UpdateStage.failed;
          error = 'Не удалось прочитать список версий';
        });
        return;
      }
      final found = r;
      _set(() {
        release = found;
        stage = found.build > build
            ? UpdateStage.available
            : UpdateStage.latest;
      });
    } catch (_) {
      _set(() {
        stage = UpdateStage.failed;
        error = 'Нет связи с GitHub. Проверьте интернет';
      });
    }
  }

  /// Downloads [release] (unless that version is already here whole),
  /// checks the file and opens Android's installer. A second tap while
  /// it runs does nothing; after it, the same file is opened again.
  Future<void> install(PlatformServices services) async {
    final r = release;
    if (r == null || busy) return;
    final ready = file;
    if (ready != null && await ready.exists()) {
      await _open(services, ready);
      return;
    }
    _set(() {
      stage = UpdateStage.downloading;
      progress = null;
    });
    // A line in the bar and the shade: it keeps going with another app on
    // screen, and «Стоп» there drops it.
    final work = BackgroundWork.instance;
    var stopped = false;
    final task = work.start(
      services,
      'Обновление Notty ${r.version}',
      onStop: () => stopped = true,
    );
    try {
      // No auto-lock while downloading, even in background.
      final apk = await services.whileBusy(() async {
        final dir = await services.tempDir();
        final done = File('${dir.path}/notty-${r.version}.apk');
        // Leftovers of other versions.
        try {
          await for (final f in dir.list()) {
            final name = f.uri.pathSegments.last;
            if (f is File &&
                name.startsWith('notty-') &&
                name.contains('.apk') &&
                !name.startsWith('notty-${r.version}.apk')) {
              await f.delete();
            }
          }
        } catch (_) {}
        final got = await fetchApk(
          services,
          r,
          done,
          build: _build,
          cancelled: () => stopped,
          log: work.note,
          onChecking: () => _set(() => stage = UpdateStage.verifying),
          onProgress: (got, all, way) {
            if (all <= 0) return;
            _set(() => progress = got / all);
            final what = switch (way) {
              ApkWay.patch => ' · только изменения',
              ApkWay.gzip => ' · сжатая копия',
              ApkWay.full => '',
            };
            work.update(
              task,
              line:
                  '${(got / all * 100).round()}% · ${_mb(got)} из ${_mb(all)} МБ$what',
              progress: got / all,
            );
          },
        );
        if (got != null) {
          work.note(
            'Обновление ${r.version}: ${switch (got.$2) {
              ApkWay.patch => 'собрано из заплатки',
              ApkWay.gzip => 'скачана сжатая копия',
              ApkWay.full => 'скачан APK',
            }}',
          );
        }
        return got?.$1;
      });
      if (apk == null) {
        work.finish(task, result: 'Файл скачался не целиком');
        _set(() {
          stage = UpdateStage.failed;
          error = 'Файл скачался не целиком. Нажмите «Проверить» и ещё раз';
        });
        return;
      }
      file = apk;
      task.actionLabel = 'УСТАНОВИТЬ';
      task.action = (_) => unawaited(_open(services, apk));
      work.finish(task, result: 'Скачано — можно ставить');
      if (work.inFront) {
        await _open(services, apk);
      } else {
        // Android opens no installer over another app: it waits until
        // Notty is back, and the shade says so.
        _set(() => stage = UpdateStage.ready);
        await services.notifyDone(
          'Обновление Notty скачано',
          'Откройте Notty — сразу откроется установка',
        );
        work.whenInFront(() => unawaited(_open(services, apk)));
      }
    } catch (e) {
      if (stopped) {
        work.finish(task, result: 'Остановлено');
        _set(() {
          stage = UpdateStage.available;
          progress = null;
        });
        return;
      }
      work.finish(task, result: 'Прервалось: ${_why(e)}');
      _set(() {
        stage = UpdateStage.failed;
        error =
            'Загрузка прервалась (${_why(e)}). «Повторить» продолжит с '
            'того же места, или скачайте в браузере';
      });
    }
  }

  static String _mb(int bytes) =>
      (bytes / 1048576).toStringAsFixed(1).replaceAll('.', ',');

  static String _why(Object e) {
    final t = '$e';
    if (e is TimeoutException || t.contains('Timeout')) {
      return 'GitHub долго не отвечает';
    }
    final code = RegExp(r'HTTP (\d+)').firstMatch(t)?.group(1);
    if (code != null) return 'ответ сервера $code';
    if (e is SocketException || t.contains('Socket')) return 'нет связи';
    if (t.contains('No space') || t.contains('ENOSPC')) {
      return 'мало места в памяти';
    }
    return 'обрыв связи';
  }

  Future<void> _open(PlatformServices services, File apk) async {
    _set(() => stage = UpdateStage.ready);
    // Not a failure of the download: the file is here whole.
    String? err;
    try {
      err = await services.openFile(apk);
    } catch (e) {
      err = '$e';
    }
    if (err != null) {
      _set(() {
        stage = UpdateStage.failed;
        error =
            'Файл скачан целиком, но установщик не открылся ($err). '
            '«Повторить» откроет его ещё раз, без загрузки';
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
      UpdateStage.verifying => ('Проверяю файл…', NColors.textDim),
      UpdateStage.ready => ('${r!.version} скачана — установите', NColors.ok),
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
              if (job.stage == UpdateStage.ready)
                FilledButton.icon(
                  key: const Key('updateOpen'),
                  icon: const Icon(Icons.install_mobile),
                  label: const Text('Установить'),
                  onPressed: () => job.install(services),
                )
              else if (job.stage == UpdateStage.available)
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
          if (job.stage == UpdateStage.failed && r != null && r.build > buildNo)
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  key: const Key('updateRetry'),
                  icon: const Icon(Icons.refresh),
                  label: Text('Повторить (${r.version})'),
                  onPressed: () => job.install(services),
                ),
                TextButton.icon(
                  key: const Key('updateBrowser'),
                  icon: const Icon(Icons.open_in_browser),
                  label: const Text('Скачать в браузере'),
                  onPressed: () => services.openUrl(r.apkUrl),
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
              'В первый раз Android попросит разрешить установку из Notty. '
              'Может появиться окно Google Play Защиты: это обычное '
              'дело для приложений не из магазина — нажмите «Установить» '
              '(или «Проверить» и потом «Установить»).',
              style: TextStyle(color: NColors.textDim, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}
