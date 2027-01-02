import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/models.dart';
import 'package:notty/data/web_watch.dart';

import 'helpers.dart' show newVault;

void main() {
  // 2027-01-06 is a Wednesday.
  DateTime at(int d, int h, [int m = 0]) => DateTime(2027, 1, d, h, m);

  test('Wednesday evening, twice', () {
    final w = WebWatch(days: {3}, times: [19 * 60, 22 * 60], last: at(5, 12));
    expect(w.words, 'ср в 19:00 и 22:00');
    expect(w.due(at(5, 23)), isFalse);
    expect(w.due(at(6, 18, 59)), isFalse);
    expect(w.due(at(6, 19)), isTrue);
    // Looked at once, the second time still comes.
    final once = w.copyWith(last: at(6, 19, 1));
    expect(once.due(at(6, 21, 59)), isFalse);
    expect(once.due(at(6, 22)), isTrue);
    // The app was closed then: looked at when it is opened, once.
    expect(once.due(at(9, 10)), isTrue);
    expect(w.copyWith(last: at(9, 10)).due(at(12, 10)), isFalse);
    expect(w.next(at(6, 20), 3), [at(6, 22), at(13, 19), at(13, 22)]);
  });

  test('every day; kept in the note and read back', () async {
    final v = (await newVault()).$2;
    final f = await v.createNode(NodeType.folder, null, title: 'Кит');
    final n = await v.createNode(NodeType.note, f.id, title: 'Кано');
    await keepWatch(v, f, WebWatch(times: [1230], last: at(5, 12)));
    final w = WebWatch.of(f)!;
    expect((w.words, w.tell), ('каждый день в 20:30', true));
    expect(watcherOf(v, n)?.id, f.id);
    expect([for (final x in watchedOf(v)) x.$1.id], [f.id]);
    expect(watchReminders(v, at(6, 20, 31), most: 2), [
      at(6, 20, 35),
      at(7, 20, 35),
    ]);
    await keepWatch(v, n, w.copyWith(tell: false));
    expect(watcherOf(v, n)?.id, n.id);
    await keepWatch(v, f, null);
    expect(watchReminders(v, at(6, 12)), isEmpty);
  });
}
