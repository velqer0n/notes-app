import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/templates.dart';
import 'package:notty/ui/screens/editor_screen.dart';
import 'package:notty/ui/screens/share_card_screen.dart';

import 'every_screen.dart';

void main() {
  testWidgets(
    'a note of every kind: nothing breaks and nothing hidden is told',
    (tester) async {
      await visitAll(tester, (notes) {
        return {
          for (final n in notes) ...{
            'заметка ${n.template?.name ?? n.type.name}': () =>
                EditorScreen(nodeId: n.id),
            'правка ${n.template?.name ?? n.type.name}': () =>
                EditorScreen(nodeId: n.id, isNew: true),
            'карточка ${n.template?.name ?? n.type.name}': () =>
                ShareCardScreen(nodeId: n.id),
          },
        };
      });
    },
  );
}
