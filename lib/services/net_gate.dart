/// The one door to the internet: everything the app asks for goes through
/// it, is written down (which site and when, never what was asked), and is
/// refused while «Без интернета» is on.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/vault.dart';

/// Refused because the user said so.
class OfflineException extends SocketException {
  const OfflineException() : super('включено «Без интернета»');
  @override
  String toString() => 'включено «Без интернета»';
}

/// One site on one day.
class NetRow {
  final String day, host;

  /// Connections made, and those refused.
  int n, no;

  /// The last one, in milliseconds.
  int at;
  NetRow(this.day, this.host, {this.n = 0, this.no = 0, this.at = 0});

  List<Object> toJson() => [day, host, n, no, at];
  static NetRow? of(Object? j) => switch (j) {
    [
      final String day,
      final String host,
      final int n,
      final int no,
      final int at,
    ] =>
      NetRow(day, host, n: n, no: no, at: at),
    _ => null,
  };
}

/// [more] put into [had]: the newest first, those older than [NetGate.days]
/// go.
List<NetRow> withRows(
  List<NetRow> had,
  Iterable<NetRow> more, {
  required DateTime now,
}) {
  final by = {
    for (final r in had)
      (r.day, r.host): NetRow(r.day, r.host, n: r.n, no: r.no, at: r.at),
  };
  for (final m in more) {
    final r = by[(m.day, m.host)] ??= NetRow(m.day, m.host);
    r
      ..n += m.n
      ..no += m.no
      ..at = m.at > r.at ? m.at : r.at;
  }
  final from = now
      .subtract(const Duration(days: NetGate.days))
      .millisecondsSinceEpoch;
  return [
    for (final r in by.values)
      if (r.at >= from) r,
  ]..sort((a, b) => b.at.compareTo(a.at));
}

/// What the app wants of [host], in the user's words.
String netWhy(String host) {
  bool on(String s) => host == s || host.endsWith('.$s');
  if (on('themoviedb.org') || on('tmdb.org')) return 'Постеры (TMDB)';
  if (on('shikimori.one') || on('shikimori.io') || on('shikimori.me')) {
    return 'Сведения и постеры (Shikimori)';
  }
  if (on('anilist.co')) return 'Сведения и постеры (AniList)';
  if (on('kitsu.app') || on('kitsu.io')) return 'Постеры (Kitsu)';
  if (on('googleapis.com') || on('books.google.com')) {
    return 'Книги (Google Книги)';
  }
  if (on('openlibrary.org') || on('archive.org')) {
    return 'Книги (Open Library)';
  }
  if (on('wikipedia.org') || on('wikidata.org') || on('wikimedia.org')) {
    return 'Сведения (Википедия)';
  }
  if (on('github.com') || on('githubusercontent.com')) {
    return 'Обновления и дополнения';
  }
  if (on('huggingface.co') || on('hf.co') || on('mozilla.net')) {
    return 'Дополнения: голоса, переводчик, распознавание';
  }
  if (on('ficbook.net')) return 'Рассказ по ссылке';
  return 'Сайт, который вы открыли';
}

class NetGate extends ChangeNotifier {
  NetGate._();
  static final instance = NetGate._();
  static const days = 30;

  bool get closed => _closed;
  bool _closed = false;

  /// Says to the user why nothing came; not oftener than once in a while.
  void Function()? onRefused;
  DateTime _told = DateTime(0);

  /// Shutting it ends what is under way too.
  set closed(bool v) {
    if (v == _closed) return;
    _closed = v;
    if (v) {
      for (final s in _open.toList()) {
        s.destroy();
      }
      _open.clear();
    }
    notifyListeners();
  }

  final _open = <Socket>{};
  final _new = <NetRow>[];
  Vault? _vault;
  Timer? _soon;
  Future<void> _turn = Future.value();

  /// Where the list is kept, encrypted. The decoy notebook has none: it
  /// would tell of the real one.
  void unlocked(Vault? v) {
    // Another one waits for nothing the last had begun.
    if (!identical(_vault, v)) {
      _soon?.cancel();
      _soon = null;
      _turn = Future.value();
    }
    _vault = v;
    if (v == null) return;
    v.beforeClose.add(() async {
      await flush();
      if (identical(_vault, v)) _vault = null;
    });
    if (_new.isNotEmpty) unawaited(flush());
  }

  /// [host] is about to be asked. Throws when nothing may be.
  void ask(String host) {
    if (_own(host)) return;
    final now = DateTime.now();
    final r = NetRow(
      '${now.year}-${'${now.month}'.padLeft(2, '0')}-'
      '${'${now.day}'.padLeft(2, '0')}',
      host.toLowerCase(),
      n: _closed ? 0 : 1,
      no: _closed ? 1 : 0,
      at: now.millisecondsSinceEpoch,
    );
    final all = withRows(_new, [r], now: now);
    _new
      ..clear()
      ..addAll(all);
    if (_vault != null) {
      _soon ??= Timer(const Duration(seconds: 2), () => unawaited(flush()));
    }
    if (!_closed) return;
    if (now.difference(_told) > const Duration(seconds: 12)) {
      _told = now;
      onRefused?.call();
    }
    throw const OfflineException();
  }

  /// The phone itself is no one else.
  static bool _own(String host) =>
      InternetAddress.tryParse(host)?.isLoopback ?? host == 'localhost';

  Future<void> flush() {
    _soon?.cancel();
    _soon = null;
    return _turn = _turn.then((_) async {
      final v = _vault;
      if (v == null || _new.isEmpty) return;
      final more = _new.toList();
      _new.clear();
      final now = DateTime.now();
      try {
        await v.saveNet(withRows(await v.readNet(), more, now: now));
      } catch (_) {
        _new.addAll(more);
      }
    });
  }

  @visibleForTesting
  void reset() {
    _new.clear();
    _told = DateTime(0);
    closed = false;
  }

  Future<List<NetRow>> rows() async {
    await flush();
    return await _vault?.readNet() ?? const [];
  }

  Future<void> clear() async {
    await flush();
    await _vault?.saveNet(const []);
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri u,
    String? proxyHost,
    int? proxyPort,
    SecurityContext? c,
  ) async {
    ask(u.host);
    final host = proxyHost ?? u.host, port = proxyPort ?? u.port;
    // Through a proxy the client itself wraps what goes on.
    final ConnectionTask<Socket> t = proxyHost == null && u.isScheme('https')
        ? await SecureSocket.startConnect(host, port, context: c)
        : await Socket.startConnect(host, port);
    final got = t.socket.then((s) {
      if (_closed) {
        s.destroy();
        throw const OfflineException();
      }
      _open.add(s);
      unawaited(
        s.done
            .then((_) {}, onError: (_) {})
            .whenComplete(() => _open.remove(s)),
      );
      return s;
    });
    return ConnectionTask.fromSocket(got, t.cancel);
  }
}

/// Puts the gate under every [HttpClient] of the app.
class GatedHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..connectionFactory = (u, host, port) =>
            NetGate.instance._connect(u, host, port, context);
}
