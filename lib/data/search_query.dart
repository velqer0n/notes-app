import 'models.dart';
import 'templates.dart';

/// A search that understands what is asked for: "персонаж кагуя",
/// "фильм 2019", "аниме оценка 9+", "брошено". The words it knows become
/// filters, the rest is looked for in the text.
class SearchQuery {
  /// Template id: character, title, group…; 'note' for a plain note.
  String? template;

  /// A title's type: Аниме, Фильм…
  String? kind;
  String? status;
  int? year;
  int minRating = 0;
  int maxRating = 10;
  final List<String> words = [];

  /// What was understood, to show as chips: "Персонажи", "★ 9+"…
  final List<String> labels = [];

  bool get hasFilters =>
      template != null ||
      kind != null ||
      status != null ||
      year != null ||
      minRating > 0 ||
      maxRating < 10;

  bool get isEmpty => !hasFilters && words.isEmpty;

  bool matches(Node n) {
    final t = n.template?.id;
    if (template == 'note') {
      if (n.type != NodeType.note || t != null) return false;
    } else if (template != null && t != template) {
      return false;
    }
    if (kind != null && (t != 'title' || n.str('kind') != kind)) return false;
    if (status != null && n.str('status') != status) return false;
    if (year != null && t == 'title' && int.tryParse(n.str('year')) != year) {
      return false;
    }
    if (minRating > 0 || maxRating < 10) {
      final r = n.rating;
      if (r < minRating || r > maxRating || r == 0) return false;
    }
    return true;
  }
}

String normSearch(String s) => s.toLowerCase().replaceAll('ё', 'е');

const _templates = {
  'персонаж': ('character', 'Персонажи'),
  'персонажи': ('character', 'Персонажи'),
  'персонажа': ('character', 'Персонажи'),
  'тайтл': ('title', 'Тайтлы'),
  'тайтлы': ('title', 'Тайтлы'),
  'организация': ('group', 'Организации'),
  'организации': ('group', 'Организации'),
  'клан': ('group', 'Организации'),
  'кланы': ('group', 'Организации'),
  'техника': ('technique', 'Техники'),
  'техники': ('technique', 'Техники'),
  'локация': ('location', 'Локации'),
  'локации': ('location', 'Локации'),
  'событие': ('event', 'События'),
  'события': ('event', 'События'),
  'рассказ': ('story', 'Рассказы'),
  'рассказы': ('story', 'Рассказы'),
  'рецепт': ('recipe', 'Рецепты'),
  'рецепты': ('recipe', 'Рецепты'),
  'заметка': ('note', 'Заметки'),
  'заметки': ('note', 'Заметки'),
};

const _kinds = {
  'аниме': 'Аниме',
  'фильм': 'Фильм',
  'фильмы': 'Фильм',
  'сериал': 'Сериал',
  'сериалы': 'Сериал',
  'дорама': 'Дорама',
  'дорамы': 'Дорама',
  'мультфильм': 'Мультфильм',
  'манга': 'Манга',
  'манхва': 'Манхва',
  'ранобэ': 'Ранобэ',
  'книга': 'Книга',
  'книги': 'Книга',
  'фанфик': 'Фанфик',
  'фанфики': 'Фанфик',
  'игра': 'Игра',
  'игры': 'Игра',
};

const _statuses = {
  'смотрю': ('В процессе', 'Смотрю'),
  'читаю': ('В процессе', 'Читаю'),
  'просмотрено': ('Завершено', 'Завершено'),
  'прочитано': ('Завершено', 'Завершено'),
  'завершено': ('Завершено', 'Завершено'),
  'брошено': ('Брошено', 'Брошено'),
  'отложено': ('Отложено', 'Отложено'),
  'жду': ('Жду', 'Жду продолжения'),
  'хочу': ('Хочу', 'Хочу'),
};

SearchQuery parseSearch(String text) {
  final q = SearchQuery();
  final tokens = normSearch(text)
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  for (var i = 0; i < tokens.length; i++) {
    final w = tokens[i];
    // "оценка 9+", "★9", "9+", "8-10"
    final isScoreWord = w == 'оценка' || w == 'оценкой' || w == '★';
    final next = i + 1 < tokens.length ? tokens[i + 1] : '';
    final score = RegExp(r'^★?(\d{1,2})(\+|-(\d{1,2}))?$');
    final m =
        score.firstMatch(isScoreWord ? next : w) ??
        (w.startsWith('★') ? score.firstMatch(w) : null);
    if (m != null && (isScoreWord || m.group(2) != null || w.startsWith('★'))) {
      final a = int.parse(m.group(1)!);
      if (a >= 1 && a <= 10) {
        final b = m.group(3) != null ? int.parse(m.group(3)!) : null;
        q.minRating = a;
        q.maxRating = m.group(2) == '+' ? 10 : (b ?? a).clamp(a, 10);
        q.labels.add(
          q.maxRating == 10 && a < 10
              ? '★ $a+'
              : a == q.maxRating
              ? '★ $a'
              : '★ $a–${q.maxRating}',
        );
        if (isScoreWord) i++;
        continue;
      }
    }
    if (isScoreWord) continue;
    final y = RegExp(r'^(19\d\d|20\d\d)$').firstMatch(w);
    if (y != null && q.year == null) {
      q.year = int.parse(w);
      q.labels.add('$w год');
      continue;
    }
    if (_templates[w] case (final id, final label) when q.template == null) {
      q.template = id;
      q.labels.add(label);
      continue;
    }
    if (_kinds[w] case final k? when q.kind == null) {
      q.kind = k;
      q.template ??= 'title';
      q.labels.add(k);
      continue;
    }
    if (_statuses[w] case (final s, final label) when q.status == null) {
      q.status = s;
      q.labels.add(label);
      continue;
    }
    q.words.add(w);
  }
  // A year alone with nothing else to say it's a title: still text too.
  if (q.year != null && q.template == null && q.kind == null) {
    q.template = 'title';
  }
  return q;
}
