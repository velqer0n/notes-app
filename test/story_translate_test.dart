import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/story.dart';
import 'package:notty/data/subtitles.dart';
import 'package:notty/services/light_translator.dart';
import 'package:notty/services/text_translate.dart';
import 'package:notty/ui/story/reader_screen.dart';
import 'package:notty/ui/story/translate_story.dart';

import 'fakes.dart';
import 'helpers.dart';

/// Says every line with a mark before it; [then] is called each time.
class Says extends FakeLight {
  final heard = <String>[];
  void Function()? then;
  @override
  Future<List<String>> translate(dir, ways, texts) async {
    heard.addAll(texts);
    then?.call();
    return [for (final t in texts) 'Р: $t'];
  }
}

Future<void> _files(FakeServices s) async {
  final d = Directory('${s.root.path}/parts/light');
  await d.create(recursive: true);
  for (final f in lightFiles['en-ru']!) {
    await File('${d.path}/${lightBare(f)}').writeAsString('x');
  }
}

void main() {
  test('what stands around the words stays', () {
    String said(String l) => StoryLine(l).put('слово');
    expect(said('* * *'), '* * *');
    expect(said(''), '');
    expect(said('**Hello there**'), '**слово**');
    expect(said('# Title'), '# слово');
    expect(
      StoryLine('She *really* saw [[Kano]].').words,
      'She really saw Kano.',
    );
    expect(said('\uE000'), '\uE000');
  });

  test('subtitles are written and read back', () {
    final cues = [
      const Cue(
        Duration(milliseconds: 61005),
        Duration(minutes: 1, seconds: 3),
        'Раз\nдва',
      ),
      const Cue(Duration(hours: 1), Duration(hours: 1, seconds: 2), 'Три'),
    ];
    final got = parseSubtitles(writeSrt(cues));
    expect(
      [for (final c in got) (c.from, c.to, c.text)],
      [for (final c in cues) (c.from, c.to, c.text)],
    );
    expect(subtitlesName('Серия 1.mp4', 'ru'), 'Серия 1.ru.srt');
    expect(inTwoLines('коротко'), 'коротко');
    expect(inTwoLines('слово ' * 10).split('\n').length, 2);
  });

  testWidgets('a story is translated into a note beside it, and goes on', (
    t,
  ) async {
    final (app, s) = await startApp(t);
    final says = s.light = Says();
    await setupVault(t);
    final v = app.vault;
    late Node n;
    await io(t, () async {
      await _files(s);
      n = await v.createNode(
        NodeType.note,
        null,
        title: 'Blue Pond',
        template: 'story',
      );
      n.data['author'] = 'Tori';
      n.sections = [
        Section(title: 'Prologue')..write([
          Block(text: 'The first line.\n\nThe second line.'),
        ], v.clock()),
        Section(title: 'Chapter 1')..write([
          Block(
            text: [for (var i = 0; i < 60; i++) 'Line $i here.'].join('\n'),
          ),
        ], v.clock()),
      ];
      await v.save(n);
    });
    n = v.get(n.id)!;
    final [first, second] = [for (final p in n.sections) p.id];
    final before = n.sections.map((p) => p.text).toList();
    final job = TextTranslator.of(v);

    // Stopped in the middle of the second part.
    var calls = 0;
    says.then = () {
      if (++calls == 5) job.taskOf(n.id)!.onStop!();
    };
    await io(t, () => job.story(s, n, {first, second}, from: 'en', to: 'ru'));
    var tr = translatedStory(v, v.get(n.id)!, 'ru')!;
    expect(tr.displayTitle, 'Blue Pond (русский)');
    expect(tr.data['author'], 'Tori');
    expect(tr.sections.first.title, 'Р: Prologue');
    expect(tr.sections.first.text, 'Р: The first line.\n\nР: The second line.');
    expect(tr.sections.last.upTo, 24);
    expect(untranslated(v, v.get(n.id)!, 'ru').map((x) => x.id), [second]);

    // It goes on from there: nothing is heard twice.
    says
      ..then = null
      ..heard.clear();
    await io(t, () => job.story(s, n, {second}, from: 'en', to: 'ru'));
    tr = translatedStory(v, v.get(n.id)!, 'ru')!;
    expect(says.heard, hasLength(37));
    expect(tr.sections, hasLength(2));
    expect(tr.sections.last.upTo, null);
    expect(tr.sections.last.text.split('\n'), [
      for (var i = 0; i < 60; i++) 'Р: Line $i here.',
    ]);
    expect(v.get(n.id)!.sections.map((p) => p.text), before);

    // Said anew and stopped halfway: the whole one stays.
    calls = 0;
    says.then = () {
      if (++calls == 3) job.taskOf(n.id)!.onStop!();
    };
    await io(t, () => job.story(s, n, {second}, from: 'en', to: 'ru'));
    says.then = null;
    tr = translatedStory(v, v.get(n.id)!, 'ru')!;
    expect(tr.sections.last.upTo, null);
    expect(tr.sections.last.text.split('\n'), hasLength(60));

    // The same place, there and back.
    final there = samePlace(v, v.get(n.id)!, tr, second, 7)!;
    expect((there.part, there.index), (tr.sections.last.id, 7));
    expect(samePlace(v, tr, v.get(n.id)!, there.part, 7)!.part, second);

    final ctx = t.element(find.byType(Scaffold).first);
    unawaited(showTranslateStory(ctx, v.get(n.id)!, here: Place(second, 7)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Переведено всё'), findsOne);
    expect(find.text('Перевести эту часть заново'), findsOne);
    await t.tap(find.byKey(const Key('trOpen')));
    await pumpUntil(t, find.byType(ReaderScreen));
    final r = t.widget<ReaderScreen>(find.byType(ReaderScreen));
    expect((r.nodeId, r.at!.index), (tr.id, 7));
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('subtitles become a file chosen for the video', (t) async {
    final (app, s) = await startApp(t);
    final says = s.light = Says();
    await setupVault(t);
    final v = app.vault;
    late Node n;
    late Attachment video, subs;
    await io(t, () async {
      await _files(s);
      n = await v.createNode(NodeType.note, null, title: 'Кит');
      final d = await tempDir();
      final f = await File('${d.path}/a').writeAsString('x');
      video = await v.addFileAttachment(
        n,
        f,
        kind: AttachmentKind.video,
        name: 'Серия 1.mp4',
      );
      final g = await File('${d.path}/b').writeAsString(
        '1\n00:00:01,000 --> 00:00:02,000\nHello\nthere\n\n'
        '2\n00:00:03,000 --> 00:00:04,500\nHello there\n\n'
        '3\n00:00:05,000 --> 00:00:06,000\n♪\n',
      );
      subs = await v.addFileAttachment(
        n,
        g,
        kind: AttachmentKind.file,
        name: 'Серия 1.srt',
      );
      await TextTranslator.of(v)
          .subtitles(s, n, video, subs, from: 'en', to: 'ru');
    });
    // The same phrase is heard once, a sign without words never.
    expect(says.heard, ['Hello there']);
    final now = subtitlesOf(v.get(n.id)!, video)!;
    expect(now.name, 'Серия 1.ru.srt');
    late List<Cue> cues;
    await io(t, () async {
      cues = parseSubtitles(decodeSubtitles(await v.readAttachment(now.id)));
    });
    expect(
      [for (final c in cues) c.text],
      ['Р: Hello there', 'Р: Hello there', '♪'],
    );
    expect(cues[1].to, const Duration(milliseconds: 4500));
    await t.pump(const Duration(seconds: 12));
  });
}
