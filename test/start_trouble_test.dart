import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notty/app_state.dart';
import 'package:notty/main.dart';

import 'fakes.dart';
import 'helpers.dart';

class _Silent extends FakeServices {
  _Silent(super.root);

  @override
  Future<String?> initNotifications(void Function(String payload) onTap) =>
      Completer<String?>().future;
}

void main() {
  test('a phone that keeps silent does not hold the first screen', () async {
    final app = AppState(
      _Silent(await tempDir()),
      iterations: 10,
      autoBackupAllowed: false,
    );
    await app.init(root: await tempDir());
    expect(app.status, LockStatus.needsSetup);
  });

  testWidgets('a start that failed says so', (t) async {
    var again = 0;
    await t.pumpWidget(
      StartTrouble(wrong: 'сломалось', onAgain: () async => again++),
    );
    expect(find.text('сломалось'), findsOneWidget);
    expect(find.textContaining('Заметки на месте'), findsOneWidget);
    await t.tap(find.byKey(const Key('startAgain')));
    expect(again, 1);
  });
}
