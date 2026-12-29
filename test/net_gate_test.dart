import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notty/app_state.dart';
import 'package:notty/data/vault.dart';
import 'package:notty/services/net_gate.dart';
import 'package:notty/services/pc_link.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/services/web_page.dart';

import 'fakes.dart';

class _NoVault extends Fake implements Vault {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final gate = NetGate.instance;
  // Nothing here knows of the walls around the machine the tests run on.
  setUp(() => HttpOverrides.global = GatedHttp());
  tearDown(gate.reset);

  test('rows of a day are put together, old ones go', () {
    final now = DateTime(2026, 5, 20, 12);
    int at(int days) =>
        now.subtract(Duration(days: days)).millisecondsSinceEpoch;
    final l = withRows(
      [
        NetRow('2026-05-20', 'a.org', n: 2, at: at(0) - 9),
        NetRow('2026-04-01', 'old.org', n: 1, at: at(49)),
        NetRow('2026-05-19', 'a.org', n: 1, at: at(1)),
      ],
      [
        NetRow('2026-05-20', 'a.org', n: 1, no: 1, at: at(0)),
        NetRow('2026-05-20', 'b.org', no: 1, at: at(0) - 5),
      ],
      now: now,
    );
    expect(
      [for (final r in l) (r.day, r.host, r.n, r.no)],
      [
        ('2026-05-20', 'a.org', 3, 1),
        ('2026-05-20', 'b.org', 0, 1),
        ('2026-05-19', 'a.org', 1, 0),
      ],
    );
    expect(NetRow.of(l.first.toJson())!.n, 3);
    expect(NetRow.of(['x']), null);
    expect(netWhy('image.tmdb.org'), 'Постеры (TMDB)');
    expect(netWhy('eviltmdb.org'), 'Сайт, который вы открыли');
  });

  /// A site at an address that is not the phone's own.
  Future<(HttpServer, String, List<String>)> site() async {
    final asked = <String>[];
    final s = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    s.listen((q) async {
      asked.add(q.uri.path);
      q.response.write('{"a":1}');
      await q.response.close();
    });
    final ip = (await NetworkInterface.list(type: InternetAddressType.IPv4))
        .expand((i) => i.addresses)
        .firstWhere((a) => !a.isLoopback);
    return (s, 'http://${ip.address}:${s.port}', asked);
  }

  test('shut, nothing of the app gets out; open again, it does', () async {
    final (s, at, asked) = await site();
    addTearDown(() => s.close(force: true));
    final app = RealPlatformServices();
    expect(await app.fetchJson('$at/x'), {'a': 1});
    var told = 0;
    gate
      ..onRefused = (() => told++)
      ..closed = true;
    final f = File('${Directory.systemTemp.createTempSync('net').path}/f');
    for (final Future<Object?> Function() go in [
      () => app.fetchJson('$at/x'),
      () => app.postJson('$at/x', {}),
      () => app.fetchText('$at/x'),
      () => app.fetchPage('$at/x'),
      () => fetchAsBrowser('$at/x'),
      () => app.download('$at/x', f),
    ]) {
      final sw = Stopwatch()..start();
      await expectLater(go(), throwsA(isA<OfflineException>()));
      expect(sw.elapsedMilliseconds, lessThan(1500));
    }
    expect(asked, ['/x']);
    // Said once, not six times.
    expect(told, 1);
    expect(await PcLink.instance.start(app, _NoVault()), contains('интернет'));
    gate.closed = false;
    expect(await app.fetchText('$at/y'), '{"a":1}');
  });

  test('shutting ends a download under way', () async {
    final s = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    addTearDown(s.close);
    // Says a hundred bytes will come, sends three and goes quiet.
    s.listen((c) {
      unawaited(c.done.then((_) {}, onError: (_) {}));
      c
        ..listen((_) {}, onError: (_) {})
        ..write('HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nabc');
    });
    final ip = (await NetworkInterface.list(type: InternetAddressType.IPv4))
        .expand((i) => i.addresses)
        .firstWhere((a) => !a.isLoopback);
    final sw = Stopwatch()..start();
    final got = expectLater(
      RealPlatformServices().fetchText('http://${ip.address}:${s.port}/'),
      throwsA(anything),
    );
    await Future<void>.delayed(const Duration(milliseconds: 400));
    gate.closed = true;
    await got;
    expect(sw.elapsedMilliseconds, lessThan(3000));
  });

  testWidgets('the switch, and the list kept encrypted', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    gate.ask('api.themoviedb.org');
    await io(
      t,
      () => app.updateSettings(app.vault.settings.copyWith(offline: true)),
    );
    expect(gate.closed, true);
    expect(() => gate.ask('example.org'), throwsA(isA<OfflineException>()));
    late List<NetRow> l;
    await io(t, () async => l = await gate.rows());
    expect(l.map((r) => (r.host, r.n, r.no)).toSet(), {
      ('api.themoviedb.org', 1, 0),
      ('example.org', 0, 1),
    });
    late List<int> raw;
    await io(t, () async => raw = await app.vault.store.netFile.readAsBytes());
    expect(String.fromCharCodes(raw), isNot(contains('example')));
    // Locked and before any password it stays shut.
    await io(t, app.lock);
    expect(gate.closed, true);
    await io(t, () => app.unlock('master'));
    expect(gate.closed, true);
    await io(t, () => gate.clear());
    await io(t, () async => l = await gate.rows());
    expect(l, isEmpty);
  });

  // Two tests on purpose: the first is over in the middle of the writing.
  testWidgets('a list left half written', (t) async {
    await startApp(t);
    await setupVault(t);
    gate.ask('example.com');
    unawaited(gate.flush());
  });

  testWidgets('holds up no one after it', (t) async {
    final (app, _) = await startApp(t);
    await setupVault(t);
    await io(t, app.lock);
    expect(app.status, LockStatus.locked);
  });
}
