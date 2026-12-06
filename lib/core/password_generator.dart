import 'dart:math';

class PasswordOptions {
  final int length;
  final bool lower;
  final bool upper;
  final bool digits;
  final bool symbols;
  final bool avoidAmbiguous;

  const PasswordOptions({
    this.length = 16,
    this.lower = true,
    this.upper = true,
    this.digits = true,
    this.symbols = true,
    this.avoidAmbiguous = true,
  });
}

class PasswordGenerator {
  static const _lower = 'abcdefghijklmnopqrstuvwxyz';
  static const _upper = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  static const _digits = '0123456789';
  static const _symbols = r'!@#$%^&*()-_=+[]{};:,.?/';
  static const _ambiguous = 'Il1O0o';

  final Random _random;
  PasswordGenerator([Random? random]) : _random = random ?? Random.secure();

  /// Generates a password that contains at least one character of every
  /// selected group.
  String generate([PasswordOptions o = const PasswordOptions()]) {
    String clean(String s) => o.avoidAmbiguous
        ? s.split('').where((c) => !_ambiguous.contains(c)).join()
        : s;
    final groups = <String>[
      if (o.lower) clean(_lower),
      if (o.upper) clean(_upper),
      if (o.digits) clean(_digits),
      if (o.symbols) _symbols,
    ];
    if (groups.isEmpty) groups.add(clean(_lower));
    final length = max(o.length, groups.length);
    final all = groups.join();
    final chars = <String>[
      for (final g in groups) g[_random.nextInt(g.length)],
      for (var i = groups.length; i < length; i++)
        all[_random.nextInt(all.length)],
    ];
    // Fisher–Yates shuffle so the guaranteed characters are not at the front.
    for (var i = chars.length - 1; i > 0; i--) {
      final j = _random.nextInt(i + 1);
      final t = chars[i];
      chars[i] = chars[j];
      chars[j] = t;
    }
    return chars.join();
  }

  /// Rough strength estimate: 0 (very weak) .. 4 (very strong).
  static int strength(String p) {
    if (p.isEmpty) return 0;
    var pool = 0;
    if (p.contains(RegExp(r'[a-zа-я]'))) pool += 26;
    if (p.contains(RegExp(r'[A-ZА-Я]'))) pool += 26;
    if (p.contains(RegExp(r'\d'))) pool += 10;
    if (p.contains(RegExp(r'[^a-zA-Zа-яА-Я\d]'))) pool += 20;
    final bits = p.length * (log(max(pool, 2)) / ln2);
    if (bits < 28) return 0;
    if (bits < 40) return 1;
    if (bits < 60) return 2;
    if (bits < 80) return 3;
    return 4;
  }
}
