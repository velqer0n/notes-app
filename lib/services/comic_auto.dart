import '../data/manga.dart';
import '../data/models.dart';
import '../data/vault.dart';
import 'comic_words.dart';
import 'extra_part.dart';
import 'light_translator.dart';
import 'platform_services.dart';
import 'smart_translator.dart';

/// «Новые главы — сразу»: chapters that come to a comic are translated by
/// themselves, the way it was asked for the first time.
class AutoWords {
  final String from, to;
  final bool smart;

  /// Chapters that need nothing more: those there at the beginning and those
  /// done, or stopped by the user.
  final Set<String> known;
  const AutoWords(this.from, this.to, this.smart, this.known);
}

AutoWords? autoWordsOf(Node n) => switch (n.data['wordsAuto']) {
  final Map m => AutoWords(
    '${m['from'] ?? ''}',
    '${m['to'] ?? 'ru'}',
    m['smart'] == true,
    {for (final x in m['known'] as List? ?? const []) '$x'},
  ),
  _ => null,
};

Future<void> setAutoWords(Vault v, Node n, AutoWords? a) async {
  if (a == null) {
    n.data.remove('wordsAuto');
  } else {
    n.data['wordsAuto'] = {
      if (a.from.isNotEmpty) 'from': a.from,
      'to': a.to,
      if (a.smart) 'smart': true,
      'known': [...a.known],
    };
  }
  await v.save(n, touch: false);
}

/// Begun once in a session: what failed is not tried in a ring.
final _begun = Expando<Set<String>>();

/// The chapters of [n] to be translated by themselves.
List<Chapter> newForWords(Vault v, Node n) {
  final a = autoWordsOf(n);
  if (a == null || v.isGuest(n) || v.isHidden(n) || v.isBehindLock(n)) {
    return const [];
  }
  final begun = _begun[v];
  return [
    for (final c in chaptersOf(n))
      if (!c.away &&
          c.of.isEmpty &&
          !a.known.contains(c.id) &&
          !(begun?.contains(c.id) ?? false))
        c,
  ];
}

bool anyNewForWords(Vault v) =>
    v.everyNote.any((n) => newForWords(v, n).isNotEmpty);

/// Translates what has come, one comic after another.
Future<void> translateNew(Vault v, PlatformServices s) async {
  final job = ComicTranslator.of(v);
  for (final n in v.everyNote.toList()) {
    if (v.isDisposed) return;
    final l = newForWords(v, n), a = autoWordsOf(n);
    // Being translated now: it changes the note at its end and we are back.
    if (l.isEmpty || a == null || job.taskOf(n) != null) continue;
    (_begun[v] ??= {}).addAll(l.map((c) => c.id));
    // Nothing is downloaded and no memory is risked without being asked.
    await ExtraPart.pages.look(s);
    if (!ExtraPart.pages.ready || s.lightTranslator == null) continue;
    var smart = a.smart;
    if (smart) {
      final part = SmartPart.by(v.settings.views['translator']);
      await part.look(s);
      final m = phoneMemory();
      smart =
          part.ready &&
          s.smartTranslator != null &&
          (m == null || m.free > 3 * (1 << 29));
      // Without the smart one the light one does it, if it can.
      if (!smart && a.from.isNotEmpty) {
        final part = LightPart(lightWays(a.from, a.to));
        await part.look(s);
        if (!part.ready) continue;
      }
    }
    await job.run(s, n, l, from: a.from, to: a.to, smart: smart);
    final t = job.lastOf(n), now = v.get(n.id);
    final auto = now == null ? null : autoWordsOf(now);
    if (v.isDisposed || now == null || auto == null || t == null) continue;
    if (t.failed) continue;
    await setAutoWords(
      v,
      now,
      AutoWords(auto.from, auto.to, auto.smart, {
        for (final c in chaptersOf(now))
          if (auto.known.contains(c.id) || l.any((x) => x.id == c.id)) c.id,
      }),
    );
  }
}
