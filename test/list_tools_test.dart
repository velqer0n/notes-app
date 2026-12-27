import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/media_library.dart';
import 'package:notty/data/models.dart';
import 'package:notty/ui/screens/list_screen.dart';
import 'package:notty/data/smart.dart';
import 'package:notty/ui/screens/smart_folder_screen.dart';
import 'package:notty/ui/screens/trash_screen.dart';
import 'package:notty/ui/widgets/episode_grid.dart';
import 'package:notty/ui/widgets/gallery_home.dart';

import 'fakes.dart';

Future<void> _open(WidgetTester t, Widget w) async {
  unawaited(
    Navigator.push(
      t.element(find.byType(Scaffold).first),
      MaterialPageRoute<void>(builder: (_) => w),
    ),
  );
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  await pumpIo(t, rounds: 20);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('a list of the menu: search, order kept, several at once', (
    t,
  ) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      for (final (name, r) in [('Аня', 3), ('Боря', 9), ('Вера', 6)]) {
        final n = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'character',
        );
        n.data['rating'] = r;
        await v.save(n);
      }
    });
    await t.pumpAndSettle();
    const list = ListScreen(kind: ListKind.template, template: 'character');
    await _open(t, list);

    await t.tap(find.byKey(const Key('listSearch')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('listQuery')), 'вер');
    await t.pumpAndSettle();
    expect(find.text('Вера'), findsOneWidget);
    expect(find.text('Аня'), findsNothing);
    // «Назад» ends the search, not the list.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Аня'), findsOneWidget);
    expect(find.byKey(const Key('listSearch')), findsOneWidget);

    await t.tap(find.byKey(const Key('listSort')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sort_rating')));
    await _settle(t);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    double x(String s) => t.getTopLeft(find.text(s)).dx;
    expect(x('Боря') < x('Вера') && x('Вера') < x('Аня'), isTrue);
    // Still so when opened again.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await _open(t, list);
    expect(x('Боря') < x('Вера') && x('Вера') < x('Аня'), isTrue);

    await t.longPress(find.text('Аня'));
    await t.pumpAndSettle();
    await tapInMenu(t, 'action_select');
    await t.pumpAndSettle();
    await t.tap(find.text('Боря'));
    await t.pumpAndSettle();
    expect(find.text('2 из 3'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('2 из 3'), findsNothing);
    expect(find.text('Аня'), findsOneWidget);
  });

  testWidgets('trash: several restored at once', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    await io(t, () async {
      for (final s in ['Раз', 'Два', 'Три']) {
        final n = await v.createNode(NodeType.note, null, title: s);
        await v.trash(n.id);
      }
    });
    await t.pumpAndSettle();
    await _open(t, const TrashScreen());
    await t.longPress(find.text('Раз'));
    await t.pumpAndSettle();
    await t.tap(find.text('Два'));
    await t.pumpAndSettle();
    expect(find.text('2 из 3'), findsOneWidget);
    await t.tap(find.byKey(const Key('trashPickRestore')));
    await _settle(t);
    expect([for (final n in v.trashed()) n.title], ['Три']);
  });

  testWidgets('ordering an album keeps what is not shown now', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final (al, hidden, b, a) = await io(t, () async {
      final n = await v.createNode(NodeType.note, null, title: 'Н');
      final h = await v.createNode(NodeType.note, null, title: 'В корзине');
      Future<Attachment> pic(Node to, String name, int rgb) async =>
          v.addFileAttachment(
            to,
            await writeImage('${v.store.root.path}/$name.png', rgb),
            kind: AttachmentKind.image,
          );
      final hidden = await pic(h, 'h', 0xFF0000);
      final b = await pic(n, 'b', 0x00FF00);
      final a = await pic(n, 'a', 0x0000FF);
      final al = await v.createAlbum(
        'Свой',
        items: [
          MediaRef(h.id, hidden.id),
          MediaRef(n.id, b.id),
          MediaRef(n.id, a.id),
        ],
      );
      await v.trash(h.id);
      return (al, hidden.id, b.id, a.id);
    });
    expect(albumItems(v, al), hasLength(2));
    final (byName, _) = sortMedia(albumItems(v, al), GallerySort.name);
    await io(t, () => orderAlbum(v, al, byName, 'Готово'));
    expect([for (final r in al.items) r.att], [a, b, hidden]);
    await t.pumpAndSettle();
    await t.tap(find.text('ВЕРНУТЬ'));
    await _settle(t);
    expect([for (final r in al.items) r.att], [hidden, b, a]);
  });

  testWidgets('what is written about an episode is not lost', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    final n = await io(
      t,
      () => v.createNode(NodeType.note, null, title: 'Т', template: 'title'),
    );
    await t.pumpAndSettle();
    final kept = <EpisodeMark>[];
    (EpisodeMark, bool?)? got;
    Future<void> open() async {
      unawaited(
        showModalBottomSheet<(EpisodeMark, bool?)>(
          context: t.element(find.byType(Scaffold).first),
          isScrollControlled: true,
          builder: (_) => EpisodeSheet(
            title: 'Серия 1',
            node: n,
            mark: EpisodeMark(),
            watched: false,
            readOnly: false,
            added: const [],
            onLock: kept.add,
          ),
        ).then((r) => got = r),
      );
      await t.pumpAndSettle();
    }

    // Nothing changed: closes without a word.
    await open();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(EpisodeSheet), findsNothing);

    await open();
    await t.tap(find.byKey(const Key('epRate_8')));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('keepYes')), findsOneWidget);
    await t.tap(find.byKey(const Key('keepYes')));
    await t.pumpAndSettle();
    expect(got!.$1.rating, 8);

    await open();
    await t.tap(find.byKey(const Key('epRate_5')));
    await t.pumpAndSettle();
    for (final f in app.beforeLock.toList()) {
      f();
    }
    expect(kept.single.rating, 5);
  });

  testWidgets('a smart folder: search and several at once', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    final v = app.vault;
    late Node smart;
    await io(t, () async {
      for (final name in ['Аня', 'Боря', 'Вера']) {
        await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'character',
        );
      }
      smart = await v.createNode(NodeType.note, null, title: 'Умная');
      smart.rule = SmartRule(template: 'character');
      await v.save(smart);
    });
    await _open(t, SmartFolderScreen(nodeId: smart.id));
    await t.tap(find.byKey(const Key('smartSearch')));
    await _settle(t);
    await t.enterText(find.byKey(const Key('smartQuery')), 'бор');
    await _settle(t);
    expect(find.text('Боря'), findsWidgets);
    expect(find.text('Вера'), findsNothing);
    await t.binding.handlePopRoute();
    await _settle(t);
    expect(find.text('Вера'), findsWidgets);
    await t.longPress(find.text('Вера').last);
    await _settle(t);
    await tapInMenu(t, 'action_select');
    await _settle(t);
    await t.tap(find.text('Аня').last);
    await _settle(t);
    expect(find.text('2 из 3'), findsOneWidget);
    await t.binding.handlePopRoute();
    await _settle(t);
    expect(find.byKey(const Key('selectedCount')), findsNothing);
    expect(find.byType(SmartFolderScreen), findsOneWidget);
  });
}
