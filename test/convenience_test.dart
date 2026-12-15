import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/title_parts.dart';
import 'package:notty/ui/navigation.dart';
import 'package:notty/ui/widgets/item_tile.dart';

import 'fakes.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await pumpIo(tester);
    await tester.pumpAndSettle();
  }
}

void main() {
  test('where you stopped, for the list; folders named by status', () {
    final t = Node(id: 't', type: NodeType.note, title: 'Девушка на час')
      ..data.addAll({'template': 'title', 'kind': 'Аниме'});
    applyParts(t, [TitlePart(count: 12), TitlePart(count: 12)]);
    markWatched(t, 1, 17, day: '2025-01-01');
    expect(stoppedWhere(t), isNull, reason: 'still watching');
    t.data['status'] = 'Брошено';
    expect(stoppedWhere(t), 'на 2 сезон, 5');
    t.data['stoppedAt'] = '1 сезон';
    expect(stoppedWhere(t), 'до: 1 сезон');

    expect(statusOfFolderName('Забросил'), 'Брошено');
    expect(statusOfFolderName(' смотрел '), 'Завершено');
    expect(statusOfFolderName('Аниме'), isNull);
  });

  testWidgets('dropped in «Смотрю»: offered «Забросил»; +1 from the list', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final (t, drop) = await io(tester, () async {
      final watching = await v.createNode(
        NodeType.folder,
        null,
        title: 'Смотрю',
      );
      final drop = await v.createNode(NodeType.folder, null, title: 'Забросил');
      final t = await v.createNode(
        NodeType.note,
        watching.id,
        title: 'Девушка на час',
        template: 'title',
      );
      t.data.addAll({'kind': 'Аниме', 'status': 'В процессе'});
      applyParts(t, [TitlePart(count: 12), TitlePart(count: 12)]);
      markWatched(t, 1, 3, day: '2025-01-01');
      await v.save(t);
      return (t, drop);
    });
    await tester.pumpAndSettle();
    expect(nodeSummary(v, v.get(t.id)!), contains('В процессе'));

    // +1 right from the list, with «ОТМЕНИТЬ».
    final ctx = tester.element(find.byType(Scaffold).last);
    final open = showItemActions(ctx, v.get(t.id)!);
    await tester.pumpAndSettle();
    expect(find.text('+1: 1 сезон · серия 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('action_plusOne')));
    await _settle(tester);
    await open;
    expect(watchedTotal(v.get(t.id)!), 4);

    unawaited(openNode(ctx, v.get(t.id)!));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('statusChip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('status_Брошено')));
    await _settle(tester);
    expect(find.text('Перенести в «Забросил»?'), findsOneWidget);
    await tester.tap(find.text('ПЕРЕНЕСТИ'));
    await _settle(tester);
    expect(v.get(t.id)!.parentId, drop.id);
    expect(nodeSummary(v, v.get(t.id)!), contains('Брошено на 1 сезон, 4'));
  });
}
