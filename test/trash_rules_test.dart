import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/settings.dart';
import 'package:notty/data/trash_rules.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/ui/screens/place_screen.dart';
import 'package:notty/ui/screens/trash_screen.dart';
import 'package:notty/ui/trash_filter_ui.dart';
import 'package:notty/ui/widgets/gallery_home.dart';

import 'fakes.dart';
import 'helpers.dart';

const _mb = 1024 * 1024;

Future<Attachment> _file(
  Vault v,
  Node n,
  AttachmentKind k,
  String name,
  int b,
) async => v.addFileAttachment(
  n,
  File('${(await tempDir()).path}/$name')..writeAsBytesSync(List.filled(b, 1)),
  kind: k,
  name: name,
);

/// Pictures of made-up bytes keep loading: no waiting for the very end.
Future<void> calm(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await pumpIo(tester, rounds: 1);
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  test('a filter by kind, size, age and words; kept as text', () {
    final now = DateTime(2026, 1, 20);
    Trashed t(String kind, int bytes, int days, String name) => Trashed(
      kind: kind,
      bytes: bytes,
      at: now.subtract(Duration(days: days)),
      name: name,
    );
    final video = t('video', 50 * _mb, 5, 'Бой.mp4 Блич');
    final photo = t('image', 2 * _mb, 1, 'p.jpg Наруто');
    bool fits(TrashFilter f, Trashed x) =>
        TrashFilter.fromJson(f.toJson()).fits(x, now);
    expect(fits(TrashFilter(), video), isTrue);
    expect(fits(TrashFilter(kinds: {'video'}), photo), isFalse);
    expect(fits(TrashFilter(over: _mb), photo), isTrue);
    expect(fits(TrashFilter(over: 10 * _mb), photo), isFalse);
    expect(fits(TrashFilter(under: 10 * _mb), video), isFalse);
    expect(fits(TrashFilter(older: 3), video), isTrue);
    expect(fits(TrashFilter(older: 3), photo), isFalse);
    expect(fits(TrashFilter(words: 'блич'), video), isTrue);

    // The first rule that fits decides.
    final rules = [
      TrashRule(TrashFilter(words: 'блич'), 0),
      TrashRule(TrashFilter(kinds: {'video'}), 1),
      TrashRule(TrashFilter(kinds: {'image'}), 1, on: false),
    ];
    const s = AppSettings();
    expect(keepDays(video, s, rules, now), 0);
    expect(keepDays(video, s, rules.sublist(1), now), 1);
    expect(keepDays(photo, s, rules, now), 30);
  });

  test('things go by their rules, the rest by the common term', () async {
    final (_, v) = await newVault();
    final keep = await v.createNode(NodeType.note, null, title: 'Заметка');
    final n = await v.createNode(NodeType.note, null, title: 'Старая');
    final clip = await _file(v, keep, AttachmentKind.video, 'c.mp4', 9000);
    final pic = await _file(v, keep, AttachmentKind.image, 'p.jpg', 9000);
    await v.trashAttachment(keep, clip.id);
    await v.trashAttachment(keep, pic.id);
    await v.trash(n.id);
    v.clock = () => DateTime.now().add(const Duration(days: 3));
    await v.saveSettings(
      v.settings.copyWith(
        trashRules: [
          TrashRule(TrashFilter(kinds: {'video'}), 2).toJson(),
        ],
      ),
    );
    await v.purgeExpiredTrash();
    expect([for (final t in v.media.trash) t.attachment.id], [pic.id]);
    expect(v.get(n.id), isNotNull);
    v.clock = () => DateTime.now().add(const Duration(days: 31));
    await v.purgeExpiredTrash();
    expect(v.media.trash, isEmpty);
    expect(v.get(n.id), isNull);
    // It comes back from what is written on the disk.
    final back = AppSettings.fromJson(v.settings.toJson());
    expect(trashRules(back).single.days, 2);
  });

  testWidgets('filter, delete what was found, a rule out of it; the place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await io(tester, () async {
      final keep = await v.createNode(NodeType.note, null, title: 'Заметка');
      await _file(v, keep, AttachmentKind.audio, 'песня.mp3', 5000);
      for (final (k, name, b) in [
        (AttachmentKind.video, 'бой.mp4', 2 * _mb),
        (AttachmentKind.video, 'мал.mp4', 900),
        (AttachmentKind.image, 'p.jpg', 900),
      ]) {
        final a = await _file(v, keep, k, name, b);
        await v.trashAttachment(keep, a.id);
      }
      for (final t in ['Рецепт супа', 'Список дел']) {
        await v.trash((await v.createNode(NodeType.note, null, title: t)).id);
      }
    });
    void go(Widget w) => Navigator.push<void>(
      tester.element(find.byType(Scaffold).last),
      MaterialPageRoute(builder: (_) => w),
    ).ignore();

    go(const TrashScreen());
    await calm(tester);
    expect(find.textContaining('видео и звуки · 3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('trashFilter')));
    await calm(tester);
    await tester.enterText(find.byKey(const Key('tfWords')), 'суп');
    await tester.tap(find.byKey(const Key('tfOk')));
    await calm(tester);
    expect(find.text('Список дел'), findsNothing);
    await tester.tap(find.byKey(const Key('trashPurgeFound')));
    await calm(tester);
    await tester.tap(find.text('УДАЛИТЬ'));
    await pumpIo(tester);
    await calm(tester);
    expect([for (final n in v.trashed()) n.title], ['Список дел']);

    go(const MediaTrashScreen());
    await calm(tester);
    await tester.tap(find.byKey(const Key('trashFilter')));
    await calm(tester);
    await tester.tap(find.byKey(const Key('tf_video')));
    await tester.enterText(find.byKey(const Key('tfOver')), '1,5');
    await tester.tap(find.byKey(const Key('tfOk')));
    await calm(tester);
    expect(find.textContaining('больше 1,5 МБ'), findsOneWidget);
    expect(find.text('УДАЛИТЬ ЭТО (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('trashMakeRule')));
    await calm(tester);
    await tester.enterText(find.byKey(const Key('tfDays')), '2');
    await tester.tap(find.byKey(const Key('tfOk')));
    await pumpIo(tester);
    await calm(tester);
    final rule = trashRules(v.settings).single;
    expect((rule.days, rule.what.over), (2, (1.5 * _mb).round()));
    expect(v.media.trash.length, 3, reason: 'it lies there for a moment only');

    go(const TrashRulesScreen());
    await calm(tester);
    expect(find.textContaining('через 2 дня'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ruleDrop_0')));
    await pumpIo(tester);
    expect(trashRules(v.settings), isEmpty);

    go(const PlaceScreen());
    await pumpUntil(tester, find.byKey(const Key('place_trash')));
    expect(find.byKey(const Key('place_audio')), findsOneWidget);
    expect(find.byKey(const Key('place_video')), findsNothing);
    await tester.tap(find.byKey(const Key('clear_trash')));
    await calm(tester);
    await tester.tap(find.text('Удалить'));
    await pumpIo(tester);
    await calm(tester);
    expect((v.media.trash.length, v.trashed().length), (0, 0));
    expect(find.byKey(const Key('place_trash')), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });
}
