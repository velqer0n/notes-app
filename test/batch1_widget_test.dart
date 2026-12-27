import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/criteria.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/screens/drawer_settings_screen.dart';
import 'package:notty/ui/dialogs/compress_photos.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/share_in.dart';
import 'package:notty/ui/widgets/toasts.dart';

import 'fakes.dart';

Future<Node> _make(
  WidgetTester tester,
  Vault v,
  String title, {
  String? template,
  String? parent,
  NodeType type = NodeType.note,
  Map<String, dynamic> data = const {},
}) async {
  final n = (await tester.runAsync(
    () => v.createNode(type, parent, title: title, template: template),
  ))!;
  if (data.isNotEmpty) {
    n.data.addAll(data);
    await tester.runAsync(() => v.save(n));
  }
  return n;
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await pumpIo(tester);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('home filter finds marks in every subfolder; mass edit', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final anime = await _make(tester, v, 'Аниме', type: NodeType.folder);
    final naruto = await _make(
      tester,
      v,
      'Наруто',
      type: NodeType.folder,
      parent: anime.id,
    );
    final hinata = await _make(
      tester,
      v,
      'Хината',
      template: 'character',
      parent: naruto.id,
      data: {
        'traits': ['Вайфу'],
      },
    );
    final sakura = await _make(
      tester,
      v,
      'Сакура',
      template: 'character',
      parent: naruto.id,
    );
    await _make(tester, v, 'Итачи', template: 'character', parent: anime.id);
    await tester.pumpAndSettle();

    // Home: the filter looks into subfolders by default.
    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('facet_Вайфу')), findsOneWidget);
    await tester.tap(find.byKey(const Key('facet_Вайфу')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filterDone')));
    await tester.pumpAndSettle();
    expect(find.text('Хината'), findsOneWidget);
    expect(find.text('Аниме'), findsNothing);
    expect(find.text('Итачи'), findsNothing);

    // Reset, then mass edit: Сакура and Итачи become waifus too.
    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('facet_Вайфу')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filterDone')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    // Two fields at once: role "Главный герой" isn't there, but marks are.
    expect(find.byKey(const Key('facet_Вайфу')), findsOneWidget);
    await tester.tap(find.byKey(const Key('filterDone')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Аниме'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Наруто'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Сакура'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action_select')));
    await tester.pumpAndSettle();
    expect(find.text('1 из 2'), findsOneWidget);
    expect(find.text('ВСЁ НА ЭКРАНЕ (2)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('selectAll')));
    await tester.pumpAndSettle();
    expect(find.text('2 из 2'), findsOneWidget);
    expect(find.text('СНЯТЬ ВСЁ'), findsOneWidget);
    await tester.tap(find.byKey(const Key('massEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mass_role')), findsOneWidget);
    await tester.tap(find.byKey(const Key('mass_traits')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('massValue_Любимый')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('massApply')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(sakura.id)!.data['traits'], ['Любимый']);
    expect(v.get(hinata.id)!.data['traits'], ['Вайфу', 'Любимый']);
    // Undo.
    await tester.tap(find.text('ОТМЕНИТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(sakura.id)!.data['traits'], isNull);
    expect(v.get(hinata.id)!.data['traits'], ['Вайфу']);

    // A role for both.
    await tester.tap(find.byKey(const Key('massEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mass_role')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('massValue_Второстепенный')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(sakura.id)!.str('role'), 'Второстепенный');
    expect(v.get(hinata.id)!.str('role'), 'Второстепенный');
  });

  testWidgets('drawer: waifu list, locked folders asked one by one', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    await _make(
      tester,
      v,
      'Хината',
      template: 'character',
      data: {
        'traits': ['Вайфу'],
      },
    );
    final secret = await _make(tester, v, 'Секреты', type: NodeType.folder);
    final inner = await _make(
      tester,
      v,
      'Личное',
      type: NodeType.folder,
      parent: secret.id,
    );
    await _make(
      tester,
      v,
      'Тайная',
      template: 'character',
      parent: inner.id,
      data: {
        'traits': ['Вайфу'],
      },
    );
    await tester.runAsync(() async {
      await v.setFolderPassword(secret.id, 'one');
      await v.setFolderPassword(inner.id, 'two');
      v.relockFolders();
    });
    await tester.pumpAndSettle();

    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const DrawerSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('canAddHeader')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('drawerOn_waifu')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('drawerOn_waifu')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(app.vault.settings.drawerItems, contains('waifu'));
    await _back(tester);

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('drawer_waifu')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.byKey(const Key('drawer_waifu')));
    await tester.pumpAndSettle();
    expect(find.text('Хината'), findsOneWidget);
    // The name stays hidden: only the outer folder shows.
    expect(find.text('Тайная'), findsNothing);
    expect(find.text('Секреты (1)'), findsOneWidget);

    await tester.tap(find.byKey(Key('lockedIn_${secret.id}')));
    await tester.pumpAndSettle();
    expect(find.text('Папка «Секреты» под паролем'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'one');
    await tester.pump();
    await tester.tap(find.text('ОТКРЫТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    // The inner one is asked right away.
    expect(find.text('Папка «Личное» под паролем'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'two');
    await tester.pump();
    await tester.tap(find.text('ОТКРЫТЬ'));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Тайная'), findsOneWidget);
    expect(find.byKey(Key('lockedIn_${secret.id}')), findsNothing);
  });

  testWidgets('shared into Notty: new note with a link, photos to gallery', (
    tester,
  ) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final sylphie = await _make(tester, v, 'Сильфи', template: 'character');
    await tester.pumpAndSettle();
    Future<SharedFile> image(String name, int colour) async {
      final f = File('${services.root.path}/shared_$name');
      await tester.runAsync(() => writeImage(f.path, colour));
      return SharedFile(f.path, name, 'image/bmp');
    }

    // A link from the browser → a new note on the home screen.
    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(
      receiveShared(
        ctx,
        const SharedData(text: 'https://ranobes.example/mushoku/12'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Сохранить в Notty'), findsOneWidget);
    await tester.tap(find.byKey(const Key('shareNew')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final note = v.all.firstWhere((n) => n.title == 'ranobes.example');
    expect(note.attachments.single.url, 'https://ranobes.example/mushoku/12');
    await _back(tester);

    // Two photos from the gallery → into Сильфи's photo gallery.
    // Compression is off by default now; this test checks the compressed path.
    // saveSettings sets the value in memory at once; the file write is enqueued.
    unawaited(v.saveSettings(v.settings.copyWith(compressImages: true)));
    await tester.pump();
    final shot1 = await image('1.bmp', 0xFF3366);
    final shot2 = await image('2.bmp', 0x3366FF);
    unawaited(
      receiveShared(
        tester.element(find.byType(Scaffold).first),
        SharedData(files: [shot1, shot2]),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shareExisting')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('pickItem_${sylphie.id}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('pickManyOk')));
    // The photos are compressed, stored, then the unencrypted copies go.
    await waitAdded(tester);
    expect(v.get(sylphie.id)!.gallery, hasLength(2));
    expect(File(shot1.path).existsSync(), isFalse);
    expect(
      v.get(sylphie.id)!.attachments.map((a) => a.name),
      containsAll(['1.webp', '2.webp']),
    );

    // And back out: "Скачать на телефон" from the gallery.
    await charTab(tester, 'photos');
    await tester.longPress(find.byKey(const Key('galleryThumb_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photoDownloadAll')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(services.saved.keys, containsAll(['1.webp', '2.webp']));
    expect(find.textContaining('Сохранено файлов: 2'), findsOneWidget);
    expect(find.textContaining('альбом «Notty»'), findsOneWidget);
    await tester.tap(find.text('ОТКРЫТЬ'));
    await tester.pumpAndSettle();
    expect(services.openedSaved, ['1.webp']);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();

    // When the phone refuses, the reason is shown.
    services.failSave = 'нет места';
    await tester.longPress(find.byKey(const Key('galleryThumb_0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photoDownload')));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(find.text('Не удалось сохранить: нет места'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
  });

  testWidgets('messages stack: newest below, each leaves by itself', (
    tester,
  ) async {
    await startApp(tester);
    await setupVault(tester);
    final t = Toasts.instance;
    t.show('Первое');
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    t.show('Второе', action: ToastAction('ОТКРЫТЬ', () {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Первое'), findsOneWidget);
    expect(find.text('Второе'), findsOneWidget);
    // Older above the newer one.
    expect(
      tester.getCenter(find.text('Первое')).dy,
      lessThan(tester.getCenter(find.text('Второе')).dy),
    );
    // The first leaves after 5 seconds; the one with a button stays longer.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Первое'), findsNothing);
    expect(find.text('Второе'), findsOneWidget);
    // No more than five: the oldest makes room.
    for (var i = 1; i <= 6; i++) {
      t.show('Сообщение $i');
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Второе'), findsNothing);
    expect(find.text('Сообщение 1'), findsNothing);
    expect(find.text('Сообщение 6'), findsOneWidget);
    expect(t.items, hasLength(5));
    // Tap closes one at once.
    await tester.tap(find.text('Сообщение 6'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Сообщение 6'), findsNothing);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(t.items, isEmpty);
  });

  testWidgets('"Отменить" undoes any edit of a note, step by step', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final ch = await _make(tester, v, 'Рокси', template: 'character');
    await tester.pumpAndSettle();
    unawaited(openNode(tester.element(find.byType(Scaffold).first), ch));
    await pumpIo(tester);
    await tester.pumpAndSettle();
    final undo = find.byKey(const Key('noteUndo'));
    if (undo.evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('viewToggle')));
      await tester.pumpAndSettle();
    }
    IconButton btn() => tester.widget<IconButton>(undo);
    expect(btn().onPressed, isNull);

    Future<void> tapKey(Key k) async {
      await tester.ensureVisible(find.byKey(k));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(k));
      await pumpIo(tester);
      await tester.pumpAndSettle();
    }

    // Two separate edits: criteria stars, then the text.
    await tapKey(const Key('criteriaToggle'));
    await tapKey(const Key('crit_Характер_9'));
    await tester.pump(const Duration(seconds: 1));
    await tester.scrollUntilVisible(
      find.byKey(const Key('contentField')),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.enterText(find.byKey(const Key('contentField')), 'Маг воды');
    await tester.pump(const Duration(seconds: 1));
    await pumpIo(tester);
    expect(btn().onPressed, isNotNull);
    expect(v.get(ch.id)!.text, 'Маг воды');

    await tester.tap(undo);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(ch.id)!.text, '');
    expect(v.get(ch.id)!.criteria['Характер'], 9);
    await tester.tap(undo);
    await pumpIo(tester);
    await tester.pumpAndSettle();
    expect(v.get(ch.id)!.criteria['Характер'], isNull);
    expect(btn().onPressed, isNull);
    await tester.pump(const Duration(seconds: 2));
    await pumpIo(tester);
  });

  testWidgets('photos already added are compressed in place', (tester) async {
    final (app, services) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final ch = await _make(tester, v, 'Кагуя', template: 'character');
    await tester.runAsync(() async {
      for (final name in ['big1.png', 'big2.jpg', 'small.jpg']) {
        final f = File('${services.root.path}/$name');
        await writeImage(f.path, 0x112233, width: 200, height: 300);
        final a = await v.addFileAttachment(ch, f, kind: AttachmentKind.image);
        ch.gallery = [...ch.gallery, a.id];
      }
      // Kept for its layers: not even offered.
      await v.addFileAttachment(
        ch,
        await File('test/formats/k.psd').copy('${services.root.path}/k.psd'),
        kind: AttachmentKind.image,
      );
      await v.save(ch);
    });
    final ids = [...ch.gallery];
    final sizes = {for (final a in ch.attachments) a.id: a.size};
    await tester.pumpAndSettle();

    final ctx = tester.element(find.byType(Scaffold).first);
    unawaited(compressExistingPhotos(ctx));
    await tester.pumpAndSettle();
    expect(find.text('Сжать 3 фото?'), findsOneWidget);
    await tester.tap(find.text('СЖАТЬ'));
    await pumpIo(tester);
    await pumpUntil(tester, find.textContaining('Сжато фото'));
    expect(find.textContaining('Сжато фото: 2 из 3'), findsOneWidget);

    final now = v.get(ch.id)!;
    expect(now.gallery, ids); // same ids: the gallery still works
    final byId = {for (final a in now.attachments) a.id: a};
    expect(byId[ids[0]]!.name, 'big1.webp');
    expect(byId[ids[0]]!.size, lessThan(sizes[ids[0]]!));
    expect(byId[ids[2]]!.name, 'small.jpg');
    expect(byId[ids[2]]!.size, sizes[ids[2]]);
    final bytes = await tester.runAsync(() => v.readAttachment(ids[1]));
    expect(bytes!, isNotEmpty);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });
}
