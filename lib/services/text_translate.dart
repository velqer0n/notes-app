import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../data/covers.dart' show coverOf;
import '../data/models.dart';
import '../data/name_book.dart';
import '../data/page_words.dart' show Fixes, withFixes;
import '../data/story.dart';
import '../data/subtitles.dart';
import '../data/translate_text.dart';
import '../data/vault.dart';
import 'background_work.dart';
import 'light_translator.dart';
import 'platform_services.dart';
import 'smart_translator.dart';

/// [lines] said in another language, each on its own; null: could not be.
Future<List<String?>> translateLines(
  PlatformServices s,
  List<String> lines, {
  required String from,
  required String to,
  bool smart = false,
  Object? choice,
  Fixes fixes = const [],
  bool Function()? stop,
}) async {
  if (lines.isEmpty) return const [];
  final light = LightPart(lightWays(from, to));
  await light.look(s);
  Future<List<String>> easy(List<String> l) async {
    if (!light.ready) throw StateError('нет файлов переводчика');
    final r = await s.lightTranslator!.translate(light.dir!, light.ways, [
      for (final x in l) calmCapitals(x),
    ]);
    return [for (final x in r) withFixes(x.trim(), fixes)];
  }

  if (!smart) return easy(lines);
  final parts = [for (final l in lines) sentencesOf(calmCapitals(l))];
  final flat = [for (final p in parts) ...p];
  final r = await smartLines(
    s.smartTranslator!,
    await SmartPart.fileFor(s, choice),
    flat,
    from: from,
    to: to,
    names: fixes,
    stop: stop,
  );
  if (stop?.call() ?? false) return [for (final _ in lines) null];
  var at = 0;
  final out = <String?>[];
  final left = <int>[];
  for (final (i, p) in parts.indexed) {
    final got = [for (final _ in p) r[at++]];
    if (got.contains(null)) {
      left.add(i);
      out.add(null);
    } else {
      final sep = to == 'ja' || to == 'zh' ? '' : ' ';
      out.add(withFixes(got.join(sep), fixes));
    }
  }
  // What the smart one would not say is said by the light one, if it is here.
  if (left.isNotEmpty && light.ready) {
    final e = await easy([for (final i in left) lines[i]]);
    for (final (k, i) in left.indexed) {
      out[i] = e[k];
    }
  }
  return out;
}

// ------------------------------------------------------------------ stories

final _said = RegExp(r'\p{L}', unicode: true);
final _wrapped = RegExp(r'^(\*{1,3})([^*]+)\1$');
final _hash = RegExp(r'^#{1,6}\s+');

/// A paragraph taken apart: what is to be said, and what stays around it.
class StoryLine {
  final String before, words, after;
  const StoryLine._(this.before, this.words, this.after);

  factory StoryLine(String line) {
    // A picture stands for itself; «* * *» too.
    final pics = line.split('').where(PartText.isPic).join();
    var t = line.split('').where((c) => !PartText.isPic(c)).join().trim();
    if (!_said.hasMatch(t)) return StoryLine._(line, '', '');
    final h = _hash.firstMatch(t)?[0] ?? '';
    t = t.substring(h.length);
    final w = _wrapped.firstMatch(t);
    // Stars inside a sentence would stand by the wrong words.
    return StoryLine._(
      '$h${w?[1] ?? ''}',
      parseRuns(w?[2] ?? t).map((r) => r.text).join().trim(),
      '${w?[1] ?? ''}$pics',
    );
  }
  String put(String? said) =>
      words.isEmpty ? before : '$before${said ?? words}$after';
}

/// The other-language note of [n]; null: there is none.
Node? translatedStory(Vault v, Node n, String to) {
  final m = n.data['trBy'];
  final x = m is Map ? v.get('${m[to]}') : null;
  return x == null || v.isHidden(x) ? null : x;
}

/// What [n] was translated from.
Node? translatedFrom(Vault v, Node n) {
  final x = v.get('${n.data['trOf']}');
  return x == null || v.isHidden(x) ? null : x;
}

/// Parts of a translation know what they were made of.
extension TranslatedPart on Section {
  String get madeOf => more['trOf'] as String? ?? '';

  /// Lines said so far; null: all of it.
  int? get upTo => more['trUp'] as int?;
}

/// Parts of [n] with words in them that are not in its translation yet.
List<Section> untranslated(Vault v, Node n, String to) {
  final t = translatedStory(v, n, to);
  final done = {
    for (final s in t?.sections ?? const <Section>[])
      if (s.upTo == null) s.madeOf,
  };
  return [
    for (final s in storyParts(n))
      if (!s.isBlank && !done.contains(s.id)) s,
  ];
}

/// The language a story is written in, by its first words.
String? storyLang(Node n) {
  final b = StringBuffer();
  for (final s in storyParts(n)) {
    b.write(s.text.length > 3000 ? s.text.substring(0, 3000) : s.text);
    if (b.length > 3000) break;
  }
  return guessLang('$b');
}

/// Of a part and the place in it: the same place in the other language.
Place? samePlace(Vault v, Node from, Node to, String part, int index) {
  final back = from.data['trOf'] == to.id;
  final own = back
      ? from.sections.where((s) => s.id == part).firstOrNull?.madeOf
      : null;
  final there = to.sections
      .where((s) => back ? s.id == own : s.madeOf == part)
      .firstOrNull;
  return there == null ? null : Place(there.id, index);
}

/// Translates stories part by part into a note standing beside them, and
/// subtitles into a file beside theirs.
class TextTranslator extends ChangeNotifier {
  TextTranslator._(this.vault);
  static final _of = Expando<TextTranslator>();
  static TextTranslator of(Vault v) => _of[v] ??= TextTranslator._(v);

  final Vault vault;
  final _tasks = <String, WorkTask>{};
  WorkTask? lastOf(String id) => _tasks[id];
  WorkTask? taskOf(String id) => switch (_tasks[id]) {
    final t? when t.running => t,
    _ => null,
  };

  static const _step = 24;

  Future<String> _name(
    String s,
    Future<List<String?>> Function(List<String>) by,
  ) async => _said.hasMatch(s) ? (await by([s])).single ?? s : s;

  /// A note for the translation: the same card, no text yet.
  Future<Node> _beside(Node n, String to) async {
    final t = await vault.createNode(
      n.type,
      n.parentId,
      title: '${n.displayTitle} (${translateLangs[to]!.toLowerCase()})',
    );
    t.tags = [...n.tags];
    for (final k in const [
      'template',
      'kind',
      'author',
      'genres',
      'look',
      'cover',
    ]) {
      if (n.data[k] != null) t.data[k] = n.data[k];
    }
    t.data['trOf'] = n.id;
    final cover = coverOf(vault, n)?.att;
    if (cover != null) {
      t.attachments = [Attachment.fromJson(cover.toJson())];
      if (n.data['photoId'] == cover.id) t.data['photoId'] = cover.id;
    }
    await vault.save(t);
    n.data['trBy'] = {
      if (n.data['trBy'] case final Map m) ...m.cast<String, dynamic>(),
      to: t.id,
    };
    await vault.save(n, touch: false);
    return t;
  }

  /// Puts [text] in the note of the translation: [upTo] lines of the part
  /// are said, null = all.
  Future<void> _keep(
    Node src,
    String part,
    String target,
    String title,
    String text,
    Map<String, Block> pics,
    int? upTo,
    Map<String, String> volumes,
  ) async {
    final t = vault.get(target), now = vault.get(src.id);
    if (t == null || now == null || vault.isDisposed) return;
    final order = [for (final s in storyParts(now)) s.id];
    final list = storyParts(t);
    var s = list.where((s) => s.madeOf == part).firstOrNull;
    if (s == null) {
      s = Section()..more['trOf'] = part;
      final me = order.indexOf(part);
      final i = list.lastIndexWhere((x) {
        final k = order.indexOf(x.madeOf);
        return k >= 0 && k < me;
      });
      list.insert(i + 1, s);
    }
    s.title = title;
    final blocks = PartText(text, {
      for (final e in pics.entries) e.key: _copy(e.value),
    }).toBlocks();
    // The same pictures: they stand once on the phone.
    final have = {for (final a in t.attachments) a.id};
    for (final b in blocks) {
      if (b.ref.isEmpty || !have.add(b.ref)) continue;
      final a = now.attachments.where((a) => a.id == b.ref).firstOrNull;
      if (a != null) t.attachments.add(Attachment.fromJson(a.toJson()));
    }
    s.write(blocks, vault.clock());
    upTo == null ? s.more.remove('trUp') : s.more['trUp'] = upTo;
    final vol = order.contains(part)
        ? now.sections.firstWhere((x) => x.id == part).vol
        : '';
    if (vol.isNotEmpty) {
      final had = {for (final x in volumesOf(t)) x.id: x};
      setVolumes(t, [
        for (final x in volumesOf(now))
          if (had[x.id] case final h?)
            h
          else if (x.id == vol)
            Volume(id: x.id, name: volumes[x.id] ?? x.name),
        for (final x in had.values)
          if (!volumesOf(now).any((o) => o.id == x.id)) x,
      ]);
      s.vol = vol;
    }
    t.sections = list;
    await vault.save(t);
    notifyListeners();
  }

  static Block _copy(Block b) =>
      Block(kind: b.kind, ref: b.ref, width: b.width, align: b.align);

  /// [parts]: ids of what is to be translated, anew if it was already.
  Future<void> story(
    PlatformServices s,
    Node n,
    Set<String> parts, {
    required String from,
    required String to,
    bool smart = false,
  }) async {
    if (taskOf(n.id) != null) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = _tasks[n.id] = work.start(
      s,
      'Перевожу «${n.displayTitle}»',
      onStop: () => stop = true,
    );
    notifyListeners();
    bool ended() => stop || vault.isDisposed || vault.get(n.id) == null;
    var done = 0, own = 0;
    try {
      await work.turn(t);
      Future<List<String?>> say(List<String> l) => translateLines(
        s,
        l,
        from: from,
        to: to,
        smart: smart,
        choice: vault.settings.views['translator'],
        fixes: fixesFor(vault, vault.get(n.id) ?? n),
        stop: ended,
      );
      final volumes = <String, String>{};
      final todo = [
        for (final p in storyParts(n))
          if (parts.contains(p.id)) p.id,
      ];
      String? target;
      for (final (at, id) in todo.indexed) {
        if (ended()) break;
        final src = vault.get(n.id)!;
        final all = storyParts(src);
        final i = all.indexWhere((x) => x.id == id);
        if (i < 0) continue;
        final part = all[i];
        final whole = PartText.of(part);
        final lines = whole.text.split('\n');
        final split = [for (final l in lines) StoryLine(l)];
        // Begun before and not finished: goes on from there.
        final old = translatedStory(
          vault,
          src,
          to,
        )?.sections.where((x) => x.madeOf == id).firstOrNull;
        // Said anew, a whole translation is replaced only by a whole one.
        final half = old == null || old.upTo != null;
        var up = old?.upTo ?? 0;
        final out = <String>[];
        if (up > 0 && up < lines.length) {
          final had = PartText.of(old!);
          out.addAll(had.text.split('\n'));
          // Blank lines at the end of what was kept are lost.
          while (out.length < up) {
            out.add('');
          }
          if (out.length != up || had.pics.isNotEmpty) {
            out.clear();
            up = 0;
          }
        } else {
          up = 0;
        }
        String title = part.title;
        final since = Stopwatch()..start();
        Future<void> keep(int? upTo) async {
          if (vault.isDisposed || vault.get(n.id) == null) return;
          target ??=
              (translatedStory(vault, vault.get(n.id)!, to) ??
                      await _beside(vault.get(n.id)!, to))
                  .id;
          await _keep(
            src,
            id,
            target!,
            title,
            out.join('\n'),
            whole.pics,
            upTo,
            volumes,
          );
          since.reset();
        }

        if (ended()) break;
        title = await _name(part.title, say);
        final vol = volumesOf(src).where((x) => x.id == part.vol).firstOrNull;
        if (vol != null && !volumes.containsKey(vol.id)) {
          volumes[vol.id] = await _name(vol.name, say);
        }
        while (up < lines.length) {
          await work.turn(t);
          if (ended()) break;
          work.update(
            t,
            line:
                '${todo.length > 1 ? '${at + 1} из ${todo.length} · ' : ''}'
                '${partName(i, part)} · ${100 * up ~/ lines.length}%',
            progress: (at + up / lines.length) / todo.length,
          );
          final to = math.min(lines.length, up + (smart ? 12 : _step));
          final piece = split.sublist(up, to);
          final got = await say([
            for (final l in piece)
              if (l.words.isNotEmpty) l.words,
          ]);
          if (ended()) break;
          var k = 0;
          for (final l in piece) {
            final r = l.words.isEmpty ? null : got[k++];
            if (l.words.isNotEmpty && r == null) own++;
            out.add(l.put(r));
          }
          up = to;
          if (half && up < lines.length && since.elapsed.inSeconds >= 30) {
            await keep(up);
          }
        }
        if (up >= lines.length) {
          await keep(null);
          done++;
        } else if (half && up > 0) {
          await keep(up);
        }
      }
      final made = target;
      work.finish(
        t,
        result: stop
            ? 'Остановлено. Переведённое сохранено, продолжить можно с этого '
                  'места'
            : [
                done == 1 ? 'Готово' : 'Готово: ${partsLabel(done)}',
                if (own > 0) 'осталось как было абзацев: $own',
              ].join(', '),
      );
      if (made != null) notifyListeners();
    } on PlatformException {
      work.finish(
        t,
        failed: true,
        result:
            'Не хватило памяти телефона. Готовые части сохранены: закройте '
            'другие приложения и продолжите',
      );
    } catch (e) {
      work.finish(t, failed: true, result: 'Перевод прервался: $e');
    } finally {
      if (smart) unawaited(s.smartTranslator?.close());
      if (!vault.isDisposed) notifyListeners();
    }
  }

  // -------------------------------------------------------------- subtitles

  /// Said already, by file and language: goes on after a stop.
  final _phrases = <String, Map<String, String>>{};

  /// The file [subs] of [n], shown with [video], in another language: a new
  /// .srt in the same note, chosen for the video at once.
  Future<void> subtitles(
    PlatformServices s,
    Node n,
    Attachment video,
    Attachment subs, {
    required String from,
    required String to,
    bool smart = false,
  }) async {
    if (taskOf(subs.id) != null) return;
    var stop = false;
    final work = BackgroundWork.instance;
    final t = _tasks[subs.id] = work.start(
      s,
      'Перевожу субтитры «${subs.name}»',
      onStop: () => stop = true,
    );
    notifyListeners();
    bool ended() => stop || vault.isDisposed;
    try {
      await work.turn(t);
      final cues = parseSubtitles(
        decodeSubtitles(await vault.readAttachment(subs.id)),
      );
      final said = _phrases['${subs.id} $to $smart'] ??= {};
      String one(Cue c) => c.text.replaceAll('\n', ' ');
      final todo = {
        for (final c in cues)
          if (_said.hasMatch(c.text) && !said.containsKey(one(c))) one(c),
      }.toList();
      final all = todo.length;
      for (var i = 0; i < all; i += _step) {
        await work.turn(t);
        if (ended()) break;
        work.update(t, line: 'фраза ${i + 1} из $all', progress: i / all);
        final piece = todo.sublist(i, math.min(all, i + _step));
        final got = await translateLines(
          s,
          piece,
          from: from,
          to: to,
          smart: smart,
          choice: vault.settings.views['translator'],
          fixes: fixesFor(vault, vault.get(n.id) ?? n),
          stop: ended,
        );
        if (ended()) break;
        for (final (k, p) in piece.indexed) {
          said[p] = got[k] ?? p;
        }
      }
      final now = vault.isDisposed ? null : vault.get(n.id);
      if (ended() || now == null) {
        work.finish(
          t,
          result:
              'Остановлено. Нажмите «Перевести» ещё раз, и продолжу с этого '
              'места, пока приложение не закрыто',
        );
        return;
      }
      final f = File('${(await s.tempDir()).path}/subs_${newId()}.srt');
      try {
        await f.writeAsString(
          writeSrt([
            for (final c in cues)
              Cue(c.from, c.to, inTwoLines(said[one(c)] ?? c.text)),
          ]),
        );
        final a = await vault.addFileAttachment(
          now,
          f,
          kind: AttachmentKind.file,
          name: subtitlesName(video.name, to),
        );
        chooseSubtitles(now, video, a.id);
        await vault.save(now, touch: false);
        work.finish(t, result: 'Готово: «${a.name}» выбран для этого видео');
        _phrases.remove('${subs.id} $to $smart');
      } finally {
        if (await f.exists()) await f.delete();
      }
    } on PlatformException {
      work.finish(
        t,
        failed: true,
        result: 'Не хватило памяти телефона. Закройте другие приложения',
      );
    } catch (e) {
      work.finish(t, failed: true, result: 'Перевод прервался: $e');
    } finally {
      if (smart) unawaited(s.smartTranslator?.close());
      if (!vault.isDisposed) notifyListeners();
    }
  }
}
