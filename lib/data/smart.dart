import '../core/natural_sort.dart';
import 'criteria.dart';
import 'models.dart';
import 'settings.dart';
import 'templates.dart';
import 'vault.dart';

/// "Аниме, жанр Драма, оценка от 8" — a saved filter. A smart folder is
/// a note (template 'smart') holding one rule; it shows what matches.
class SmartRule {
  /// Template id ('title', 'character'…); null = any note.
  String? template;

  /// Field value conditions: key → value; a tags field matches when it
  /// contains the value.
  Map<String, String> fields;

  /// Note tags / character marks that must all be present.
  List<String> tags;

  /// Lowest rating (0 = any).
  int minRating;

  /// Text that must occur somewhere in the note.
  String text;

  /// Only notes inside the smart folder's own folder.
  bool here;

  /// 'title' | 'rating' | 'updated'.
  String sort;

  SmartRule({
    this.template,
    Map<String, String>? fields,
    List<String>? tags,
    this.minRating = 0,
    this.text = '',
    this.here = false,
    this.sort = 'rating',
  }) : fields = fields ?? {},
       tags = tags ?? [];

  Map<String, dynamic> toJson() => {
    'template': ?template,
    if (fields.isNotEmpty) 'fields': fields,
    if (tags.isNotEmpty) 'tags': tags,
    if (minRating > 0) 'min': minRating,
    if (text.isNotEmpty) 'text': text,
    if (here) 'here': true,
    'sort': sort,
  };

  factory SmartRule.fromJson(Map j) => SmartRule(
    template: j['template'] as String?,
    fields: {
      for (final e in ((j['fields'] as Map?) ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
    tags: ((j['tags'] as List?) ?? const []).map((e) => '$e').toList(),
    minRating: (j['min'] as num?)?.toInt() ?? 0,
    text: (j['text'] as String?) ?? '',
    here: j['here'] == true,
    sort: (j['sort'] as String?) ?? 'rating',
  );

  /// "Тайтлы · Жанры: Драма · от 8" for a subtitle.
  String describe() {
    final t = template == null ? 'Все записи' : templateById(template)?.name;
    final fieldDefs = templateById(template)?.fields ?? const [];
    String label(String k) => fieldDefs
        .firstWhere(
          (f) => f.key == k,
          orElse: () => TemplateField(k, k, FieldKind.text),
        )
        .label;
    return [
      ?t,
      for (final e in fields.entries) '${label(e.key)}: ${e.value}',
      for (final m in tags) '#$m',
      if (minRating > 0) 'оценка от $minRating',
      if (text.isNotEmpty) '«$text»',
      if (here) 'в этой папке',
    ].join(' · ');
  }

  bool matches(Node n, AppSettings s) {
    if (n.isFolder || n.template?.id == 'smart') return false;
    if (template != null && n.template?.id != template) return false;
    for (final e in fields.entries) {
      final v = n.data[e.key];
      final want = e.value.toLowerCase();
      if (v is List) {
        if (!v.any((x) => '$x'.toLowerCase() == want)) return false;
      } else if ('${v ?? ''}'.toLowerCase() != want) {
        return false;
      }
    }
    for (final t in tags) {
      final low = t.toLowerCase();
      if (!hasMark(n, t) && !n.tags.any((x) => x.toLowerCase() == low)) {
        return false;
      }
    }
    if (minRating > 10 && n.shownRating < minRating) return false;
    if (minRating > 0 &&
        minRating <= 10 &&
        scoreOf(n, ScoreKind.personal, s) < minRating) {
      return false;
    }
    if (text.isNotEmpty &&
        !n.searchText.toLowerCase().contains(text.toLowerCase())) {
      return false;
    }
    return true;
  }
}

extension SmartNode on Node {
  bool get isSmart => template?.id == 'smart';

  SmartRule get rule => data['rule'] is Map
      ? SmartRule.fromJson(data['rule'] as Map)
      : SmartRule();

  set rule(SmartRule r) => data['rule'] = r.toJson();
}

/// What a smart folder shows, sorted by its rule.
List<Node> smartResults(Vault v, Node smart) {
  final r = smart.rule;
  final pool = r.here ? v.notesUnder(smart.parentId) : v.allNotes();
  final out = pool.where((n) => r.matches(n, v.settings)).toList();
  switch (r.sort) {
    case 'title':
      out.sort((a, b) => naturalCompare(a.displayTitle, b.displayTitle));
    case 'updated':
      out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    default:
      double s(Node n) => scoreOf(n, ScoreKind.personal, v.settings);
      out.sort((a, b) {
        final c = s(b).compareTo(s(a));
        return c != 0 ? c : naturalCompare(a.displayTitle, b.displayTitle);
      });
  }
  return out;
}

/// Values used so far for a field (for the rule editor's chips).
List<String> knownValues(Vault v, String template, TemplateField f) {
  final seen = <String>{...f.allOptions};
  for (final n in v.allNotes()) {
    if (n.template?.id != template) continue;
    final x = n.data[f.key];
    if (x is List) {
      seen.addAll(x.map((e) => '$e'));
    } else if (x is String && x.isNotEmpty && f.kind != FieldKind.link) {
      seen.add(x);
    }
  }
  return seen.toList();
}
