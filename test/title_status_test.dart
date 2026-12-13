import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/ui/screens/list_screen.dart';
import 'package:notty/ui/share_in.dart';

import 'fakes.dart';

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await pumpIo(tester);
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('may watch: from a shared clip, what caught the eye, start', (
    tester,
  ) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;

    unawaited(
      receiveShared(
        tester.element(find.byType(Scaffold).first),
        const SharedData(text: 'https://tiktok.example/v/123'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shareMaybe')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Магическая битва');
    await tester.tap(find.text('ГОТОВО'));
    await _settle(tester);

    final t = v.all.firstWhere((n) => n.title == 'Магическая битва');
    expect(t.data['template'], 'title');
    expect(t.str('status'), 'Может быть');
    expect(t.str('hookUrl'), 'https://tiktok.example/v/123');
    expect(find.byKey(const Key('hookCard')), findsOneWidget);
    expect(find.text('Может посмотрю'), findsWidgets);
    expect(find.byKey(const Key('continueCard')), findsNothing);

    await tester.tap(find.byKey(const Key('hookText')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'драка в метро');
    await tester.tap(find.text('СОХРАНИТЬ'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('hookLevel_3')));
    await _settle(tester);
    expect(v.get(t.id)!.str('hook'), 'драка в метро');
    expect(v.get(t.id)!.data['hookLevel'], 3);

    await tester.tap(find.byKey(const Key('hookStart')));
    await _settle(tester);
    expect(v.get(t.id)!.str('status'), 'В процессе');
    expect(find.byKey(const Key('hookCard')), findsNothing);
    expect(v.get(t.id)!.str('hook'), 'драка в метро'); // kept
  });

  testWidgets('dropped: where and why; titles list by status', (tester) async {
    final (app, _) = await startApp(tester);
    await setupVault(tester);
    final v = app.vault;
    final t = await io(tester, () async {
      final t = await v.createNode(
        NodeType.note,
        null,
        title: 'Долгий',
        template: 'title',
      );
      setProgressTotal(t, 24);
      setProgress(t, 5);
      await v.save(t);
      for (final (name, s) in [('Ещё', 'Может быть'), ('Тоже', 'Может быть')]) {
        final x = await v.createNode(
          NodeType.note,
          null,
          title: name,
          template: 'title',
        );
        x.data['status'] = s;
        if (name == 'Тоже') x.data['hookLevel'] = 3;
        await v.save(x);
      }
      return t;
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Долгий').first);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('statusChip')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('status_Брошено')));
    await _settle(tester);
    expect(v.get(t.id)!.data['dropAt'], 5);
    expect(find.text('БРОШЕНО НА: СЕРИЯ 5 (5 из 24)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dropWhy_0')));
    await _settle(tester);
    expect(v.get(t.id)!.data['dropWhy'], ['затянуто']);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await _settle(tester);

    // Titles list: chips by status; "may watch" — what pulls most first.
    unawaited(
      Navigator.push(
        tester.element(find.byType(Scaffold).first),
        MaterialPageRoute(
          builder: (_) =>
              const ListScreen(kind: ListKind.template, template: 'title'),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text('Брошено · 1', skipOffstage: false), findsOneWidget);
    await tester.tap(find.byKey(const Key('titleFilter_Может быть')));
    await _settle(tester);
    expect(find.text('Долгий'), findsNothing);
    final a = tester.getTopLeft(find.text('Тоже')).dy;
    final b = tester.getTopLeft(find.text('Ещё')).dy;
    expect(a <= b, isTrue);
  });
}
