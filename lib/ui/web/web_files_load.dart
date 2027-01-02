/// Files of a site one after another in the background: gone on with after a
/// cut, politely, and then laid out into comics.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cryptography/dart.dart' show DartSha256;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../data/models.dart';
import '../../data/web_files.dart';
import '../../data/web_photos.dart' show isOwnOfPage;
import '../../services/background_work.dart';
import '../../services/net_gate.dart' show OfflineException;
import '../../services/pc_link.dart';
import '../../services/web_page.dart';
import '../app_scope.dart';
import '../dialogs/dialogs.dart';
import '../manga/phone_folder_screen.dart';
import '../pc_link_screen.dart' show ReceivedFromPc;
import '../theme.dart';
import 'web_download.dart' show WebAsker;
import 'web_photos_screen.dart' show openWebPhotos;

/// Where the files of one page go and what became of them.
class WebFilesRun {
  final WebAsker asker;

  /// The page they are of: its address and its name.
  final String address, title;
  final List<WebFile> files;

  /// The comic or the note the browser was opened from, and the folder.
  final String? nodeId, parentId;

  /// The notebook it was begun in: nothing is laid out into another.
  final String vault;
  WebFilesRun({
    required this.asker,
    required this.address,
    required this.title,
    required this.files,
    required this.vault,
    this.nodeId,
    this.parentId,
  });

  final came = <Incoming>[];

  /// Those that did not, and why.
  final missed = <WebFile, String>{};

  String get folder => '${PcLink.sites}/${_folderName(title, address)}';
  static String _folderName(String title, String address) {
    final t = safeFileName(title);
    return t.isEmpty ? Uri.tryParse(address)?.host ?? 'Сайт' : t;
  }

  List<Incoming> get waiting => [
    for (final f in came)
      if (PcLink.instance.incoming.contains(f)) f,
  ];
}

const _spare = 200 << 20;

/// A site is asked by two at once and not without a breath between.
@visibleForTesting
Duration webBreath = const Duration(milliseconds: 700);

/// A name of its own in [used]: two files of one name are both kept.
String _own(String name, Set<String> used) {
  final e = p.extension(name), stem = p.basenameWithoutExtension(name);
  var n = name;
  for (var i = 2; !used.add(n.toLowerCase()); i++) {
    n = '$stem ($i)$e';
  }
  return n;
}

WorkTask loadWebFiles(WebFilesRun run) {
  final s = run.asker.services;
  final work = BackgroundWork.instance;
  var stop = false, closed = 0, full = false, offline = false;
  final task = work.start(
    s,
    'Файлы с сайта',
    onStop: () => stop = true,
    beforeRetry: () => stop = false,
    web: true,
  );
  final used = <String>{};
  // More may be added while it goes.
  int all() => run.files.length;
  var done = 0;
  final now = <WebFile, (int, int)>{};
  void say() {
    final bytes = now.values.fold(0, (a, x) => a + x.$1);
    final part = now.values.fold(
      0.0,
      (a, x) => a + (x.$2 > 0 ? x.$1 / x.$2 : 0),
    );
    work.update(
      task,
      line:
          '$done из ${all()}'
          '${bytes > 1 << 20 ? ' · сейчас ${(bytes / (1 << 20)).round()} МБ' : ''}',
      progress: math.min(1, (done + part) / math.max(1, all())),
    );
  }

  Future<bool> rest(Duration d) async {
    final till = DateTime.now().add(d);
    while (!stop && DateTime.now().isBefore(till)) {
      await Future<void>.delayed(
        Duration(milliseconds: math.min(200, d.inMilliseconds)),
      );
    }
    return !stop;
  }

  // «Come later» is said to all of them.
  Future<void>? busy;
  Future<Directory> room() async {
    final d = Directory(p.join((await s.appDir()).path, 'from_sites'));
    await d.create(recursive: true);
    return d;
  }

  /// One file; null = it came, else why not. [deep]: how many pages were
  /// gone through to it.
  Future<String?> one(WebFile f, WebFile whole, int deep, String from) async {
    final dir = await room();
    final sum = await const DartSha256().hash(utf8.encode(f.key));
    final target = File(
      p.join(
        dir.path,
        [
          for (final b in sum.bytes.take(16))
            b.toRadixString(16).padLeft(2, '0'),
        ].join(),
      ),
    );
    for (var i = 1; ; i++) {
      await busy;
      if (stop) return 'остановлено';
      final free = await s.freeSpace();
      if (free != null && free < _spare + f.size) {
        full = stop = true;
        return 'мало места на телефоне';
      }
      WebSaved? r;
      try {
        void seen(int got, int total) {
          now[whole] = (got, total);
          say();
        }

        // Only the page itself has it; or the site gives it to the browser
        // alone.
        Future<WebSaved?> own() async {
          final page = run.asker.page;
          if (page == null || page.gone) return null;
          final out = await target.open(mode: FileMode.write);
          var got = 0, ok = false;
          try {
            ok = await page.take(f.url, (part, all) async {
              await out.writeFrom(part);
              seen(got += part.length, all);
            }, stopped: () => stop);
          } finally {
            await out.close();
            if (!ok && await target.exists()) await target.delete();
          }
          return ok ? WebSaved(200, name: f.name, url: from) : null;
        }

        if (isOwnOfPage(f.url)) {
          r = await own() ?? const WebSaved(404);
        } else {
          r = await s.saveWeb(
            f.url,
            target,
            agent: run.asker.agent,
            referer: from,
            stopped: () => stop,
            onProgress: seen,
          );
          if (deep == 0 && (r.status == 401 || r.status == 403)) {
            r = await own() ?? r;
          }
        }
      } on OfflineException {
        offline = stop = true;
        return 'включено «Без интернета»';
      } on FileSystemException {
        full = stop = true;
        return 'мало места на телефоне';
      } catch (_) {
        // Cut: gone on with below.
      }
      if (stop) return 'остановлено';
      if (r == null || r.status == 429 || r.status >= 500) {
        if (i >= 5) return whyNoFile(r?.status ?? 0);
        final wait = Duration(
          seconds: math.min(90, math.max(r?.wait ?? 0, 1 << i)),
        );
        if (r?.status == 429) {
          busy ??= rest(wait).then((_) => busy = null);
        } else {
          await rest(wait);
        }
        continue;
      }
      if (r.ok) {
        closed = 0;
        var name = [
          r.name,
          f.name,
          nameInAddress(r.url),
        ].firstWhere((x) => fileEnding(x).isNotEmpty, orElse: () => r!.name);
        if (fileEnding(name).isEmpty) {
          final head = await target.openRead(0, 8).expand((x) => x).toList();
          final e = endingOf(head);
          if (e.isEmpty && f.page) {
            await target.delete();
            return whyNoFile(200);
          }
          if (e.isNotEmpty) name = '${name.isEmpty ? '' : name}.$e';
        }
        run.came.add(
          await PcLink.instance.adopt(
            s,
            target,
            _own(niceFileName(name, f.label, r.url), used),
            run.folder,
            f.key,
          ),
        );
        return null;
      }
      if (r.page == null) {
        if (r.status == 401 || r.status == 403) closed++;
        return whyNoFile(r.status);
      }
      // A page instead: the file is usually one touch further.
      if (deep >= 2) return whyNoFile(200);
      final inside = [
        for (final x in filesOnPage(r.page!, r.url))
          if (x.key != f.key) x,
      ];
      if (inside.isEmpty || deep > 0 && inside.length > 3) {
        return whyNoFile(200);
      }
      String? why;
      for (final x in inside) {
        if (!await rest(webBreath)) return 'остановлено';
        why = await one(
          inside.length == 1 && x.label.isEmpty
              ? WebFile(url: x.url, name: x.name, label: f.label, size: x.size)
              : x,
          whole,
          deep + 1,
          r.url,
        );
        if (why != null && inside.length > 1) {
          run.missed[x] = why;
          why = null;
        }
      }
      return why;
    }
  }

  Future<bool> take(WebFile f) async {
    String? why;
    try {
      why = await one(f, f, 0, run.address);
    } catch (_) {
      why = 'не получилось сохранить';
    }
    now.remove(f);
    if (why == null) {
      run.missed.remove(f);
      return true;
    }
    run.missed[f] = why;
    return false;
  }

  void end() {
    final n = run.came.length, no = run.missed.length;
    task.retry
      ..clear()
      ..addAll([
        for (final f in run.missed.keys.toList())
          () async {
            final ok = await take(f);
            _button(task, run);
            return ok;
          },
      ]);
    _button(task, run);
    work.finish(
      task,
      result: [
        if (stop && !full && !offline) 'Остановлено',
        'Скачано: $n${no > 0 ? ' из ${n + no}' : ''}',
        if (full) 'кончилось место на телефоне',
        if (offline) 'включено «Без интернета»',
        if (!stop && no > 0) 'не дошло: $no',
      ].join(', '),
      failed: no > 0,
    );
  }

  unawaited(() async {
    try {
      // Halves nobody came back for.
      final dir = await room();
      await for (final f in dir.list()) {
        final t = (await f.stat()).modified;
        if (DateTime.now().difference(t).inDays >= 3) await f.delete();
      }
      await PcLink.instance.look(s);
    } catch (_) {
      // It only tidies.
    }
    say();
    var next = 0;
    Future<void> worker() async {
      while (next < all() && !stop) {
        await work.webTurn(task, stopped: () => stop);
        if (stop || next >= all()) break;
        final f = run.files[next++];
        await take(f);
        done++;
        say();
        // Shut for everyone: no use in asking a hundred times.
        if (run.came.isEmpty && closed >= 6) stop = true;
        if (next < all()) await rest(webBreath);
      }
    }

    await Future.wait([worker(), worker()]);
    for (; next < all(); next++) {
      run.missed[run.files[next]] = closed >= 6 ? whyNoFile(403) : 'не успели';
    }
    if (_live == run) _live = null;
    run.asker.page?.release();
    end();
  }());
  _live = run;
  run.asker.page?.hold();
  return task;
}

WebFilesRun? _live;

/// A file touched on a page: joins what is being taken from there.
void loadOneMore(WebFilesRun run) {
  final l = _live;
  if (l == null || l.vault != run.vault || l.folder != run.folder) {
    loadWebFiles(run);
    return;
  }
  final had = {for (final f in l.files) f.key};
  l.files.addAll([
    for (final f in run.files)
      if (!had.contains(f.key)) f,
  ]);
}

void _button(WorkTask task, WebFilesRun run) {
  task
    ..actionLabel = run.missed.isEmpty
        ? 'РАЗЛОЖИТЬ'
        : run.came.isEmpty
        ? 'ПОЧЕМУ'
        : 'ОТКРЫТЬ'
    ..action = (c) => unawaited(
      run.missed.isEmpty
          ? layOutWebFiles(c, run)
          : Navigator.push<void>(
              c,
              MaterialPageRoute(builder: (_) => WebFilesDone(run)),
            ),
    );
}

/// Into comics by chapters, as anything else that comes.
Future<void> layOutWebFiles(BuildContext context, WebFilesRun run) async {
  final v = context.vault;
  if (v.store.root.path != run.vault) return;
  final l = run.waiting;
  if (l.isEmpty) {
    Toasts.instance.show('Эти файлы уже разложены');
    return;
  }
  final n = run.nodeId == null ? null : v.get(run.nodeId!);
  final comic =
      n != null &&
      n.data['template'] == 'title' &&
      const {'', 'Манга', 'Манхва'}.contains(n.str('kind'));
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => PhoneFolderScreen(
        parentId: n?.parentId ?? run.parentId,
        titleId: comic ? n.id : null,
        given: [for (final f in l) (f.file, f.name)],
        givenName: p.posix.basename(run.folder),
        onTaken: ReceivedFromPc.of(l).taken,
      ),
    ),
  );
}

/// What came and what did not: the rest is taken by hand, each from its page.
class WebFilesDone extends StatefulWidget {
  final WebFilesRun run;
  const WebFilesDone(this.run, {super.key});

  @override
  State<WebFilesDone> createState() => _WebFilesDoneState();
}

class _WebFilesDoneState extends State<WebFilesDone> {
  final _opened = <WebFile>{};

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([BackgroundWork.instance, PcLink.instance]),
    builder: (context, _) {
      final run = widget.run, n = run.waiting.length;
      final missed = run.missed.entries.toList();
      return Scaffold(
        appBar: AppBar(title: const Text('Файлы с сайта')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (n > 0)
              FilledButton.icon(
                key: const Key('webLay'),
                icon: const Icon(Icons.auto_stories_outlined),
                label: Text('Разложить по комиксам: $n'),
                onPressed: () => layOutWebFiles(context, run),
              ),
            if (missed.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Не дошло: ${missed.length}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                'Нажмите на файл: откроется его страница. Там пройдите то, '
                'что просит сайт, и нажмите «Скачать» сами, приложение '
                'примет файл',
                style: TextStyle(color: NColors.textDim, fontSize: 13),
              ),
              for (final (i, e) in missed.indexed)
                ListTile(
                  key: Key('webMissed_$i'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    _opened.contains(e.key) ? Icons.check : Icons.error_outline,
                    color: _opened.contains(e.key)
                        ? context.accent
                        : NColors.textDim,
                  ),
                  title: Text(
                    e.key.label.isEmpty ? e.key.shown : e.key.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(e.value),
                  onTap: () {
                    setState(() => _opened.add(e.key));
                    final Node? node = run.nodeId == null
                        ? null
                        : context.vault.get(run.nodeId!);
                    unawaited(
                      openWebPhotos(
                        context,
                        node: node,
                        parentId: run.parentId,
                        // A bare file has no page: the one it was seen on.
                        look: e.key.name.isEmpty || e.key.page
                            ? e.key.url
                            : run.address,
                      ),
                    );
                  },
                ),
            ],
          ],
        ),
      );
    },
  );
}
