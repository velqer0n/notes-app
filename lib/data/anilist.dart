import 'char_facts.dart';

/// AniList: the same anime and manga as Shikimori (both use MyAnimeList
/// ids), with characters' gender, age, birthday and blood type as fields —
/// all characters of a title come in one request.
const anilistUrl = 'https://graphql.anilist.co';

Map<String, Object> anilistCharactersQuery(
  int malId, {
  bool manga = false,
  int page = 1,
}) => {
  'query':
      r'query($id:Int,$type:MediaType,$page:Int){Media(idMal:$id,type:$type){'
      r'characters(page:$page,perPage:50,sort:[ROLE,RELEVANCE,ID]){'
      r'pageInfo{hasNextPage}'
      r'nodes{id name{full native alternative} image{large} gender age '
      r'bloodType dateOfBirth{month day} description}}}}',
  'variables': {'id': malId, 'type': manga ? 'MANGA' : 'ANIME', 'page': page},
};

/// Characters found by name (for one character on its own).
Map<String, Object> anilistCharacterSearch(String name) => {
  'query':
      r'query($s:String){Page(perPage:10){characters(search:$s){'
      r'id name{full native alternative} image{large} gender age '
      r'bloodType dateOfBirth{month day} description}}}',
  'variables': {'s': name},
};

List<AniChar> parseAnilistSearch(Object? json) {
  final page = json is Map && json['data'] is Map
      ? (json['data'] as Map)['Page']
      : null;
  final list = page is Map ? page['characters'] : null;
  return parseAnilistCharacters({
    'data': {
      'Media': {
        'characters': {'nodes': list is List ? list : const []},
      },
    },
  }).chars;
}

class AniChar {
  final int id;
  final String full;
  final String native;
  final List<String> alternative;
  final String gender;
  final String age;
  final String blood;
  final int month;
  final int day;
  final String description;

  /// The picture (about 230×345), empty when AniList has none.
  final String image;
  const AniChar({
    required this.id,
    this.full = '',
    this.native = '',
    this.alternative = const [],
    this.gender = '',
    this.age = '',
    this.blood = '',
    this.month = 0,
    this.day = 0,
    this.description = '',
    this.image = '',
  });

  /// Gender, age, birthday and blood type, and what its description lists
  /// as «__Height:__ 170 cm».
  CharFacts get facts {
    final f = factsFromText(_unmark(description))..gender = '';
    f.gender = switch (gender.toLowerCase()) {
      'male' => 'Мужской',
      'female' => 'Женский',
      _ => '',
    };
    final a = age.trim();
    // «17», «17-18»; «Teen», «Unknown» say nothing in Russian.
    if (RegExp(r'^\d{1,4}(\s*[-–~]\s*\d{1,4})?\+?$').hasMatch(a)) {
      f.age = a.replaceAll(RegExp(r'\s+'), '');
    }
    if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
      f.birthday = dayMonth(month, day);
    }
    final b = blood.trim().toUpperCase();
    if (const {'A', 'B', 'AB', 'O'}.contains(b)) f.blood = b;
    return f;
  }
}

/// «__Height:__ 170 cm» → «Height: 170 cm»; spoilers out.
String _unmark(String s) => s
    .replaceAll(RegExp(r'~!.*?!~', dotAll: true), '')
    .replaceAll(RegExp(r'__|\*\*'), '')
    .replaceAll(RegExp(r'<[^>]+>'), '\n');

/// A real picture's address: AniList's «default.jpg» means none.
String _picture(Object? m, String size) {
  final u = m is Map ? _str(m[size]) : '';
  return u.startsWith('http') && !u.contains('/default.') ? u : '';
}

/// Posters of several anime (or manga) at once, by MyAnimeList id: the
/// second source when Shikimori's pictures do not come.
Map<String, Object> anilistCoversQuery(
  List<int> malIds, {
  bool manga = false,
}) => {
  'query':
      r'query($ids:[Int],$type:MediaType){Page(perPage:50){'
      r'media(idMal_in:$ids,type:$type){idMal coverImage{extraLarge large}}}}',
  'variables': {'ids': malIds, 'type': manga ? 'MANGA' : 'ANIME'},
};

/// MyAnimeList id → the biggest poster AniList has (about 460×650).
Map<int, String> parseAnilistCovers(Object? json) {
  final page = json is Map && json['data'] is Map
      ? (json['data'] as Map)['Page']
      : null;
  final list = page is Map ? page['media'] : null;
  final out = <int, String>{};
  for (final m in list is List ? list : const []) {
    if (m is! Map || _int(m['idMal']) == 0) continue;
    final url = _picture(m['coverImage'], 'extraLarge');
    final alt = _picture(m['coverImage'], 'large');
    if (url.isNotEmpty || alt.isNotEmpty) {
      out[_int(m['idMal'])] = url.isNotEmpty ? url : alt;
    }
  }
  return out;
}

int _int(Object? v) => v is num ? v.toInt() : 0;
String _str(Object? v) => v is String ? v.trim() : '';

/// Characters of one page, and whether there are more.
({List<AniChar> chars, bool more}) parseAnilistCharacters(Object? json) {
  final media = json is Map && json['data'] is Map
      ? (json['data'] as Map)['Media']
      : null;
  final conn = media is Map ? media['characters'] : null;
  if (conn is! Map) return (chars: const [], more: false);
  final out = <AniChar>[];
  for (final n in (conn['nodes'] as List?) ?? const []) {
    if (n is! Map || _int(n['id']) == 0) continue;
    final name = n['name'] is Map ? n['name'] as Map : const {};
    final dob = n['dateOfBirth'] is Map ? n['dateOfBirth'] as Map : const {};
    out.add(
      AniChar(
        id: _int(n['id']),
        full: _str(name['full']),
        native: _str(name['native']),
        alternative: [
          for (final a in (name['alternative'] as List?) ?? const [])
            if (a is String && a.trim().isNotEmpty) a.trim(),
        ],
        gender: _str(n['gender']),
        age: _str(n['age']),
        blood: _str(n['bloodType']),
        month: _int(dob['month']),
        day: _int(dob['day']),
        description: _str(n['description']),
        image: _picture(n['image'], 'large'),
      ),
    );
  }
  final more =
      conn['pageInfo'] is Map &&
      (conn['pageInfo'] as Map)['hasNextPage'] == true;
  return (chars: out, more: more);
}

/// «Toyohisa Shimazu», «Shimazu, Toyohisa» and «shimazu toyohisa» alike.
String nameKey(String s) {
  final words =
      s
          .toLowerCase()
          .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList()
        ..sort();
  return words.join(' ');
}

/// The AniList character with one of [names] (romaji, Japanese, others).
AniChar? matchAniChar(List<AniChar> all, Iterable<String> names) {
  final keys = {
    for (final n in names)
      if (n.trim().isNotEmpty) nameKey(n),
  }..remove('');
  if (keys.isEmpty) return null;
  for (final c in all) {
    if (keys.contains(nameKey(c.full)) || keys.contains(nameKey(c.native))) {
      return c;
    }
  }
  for (final c in all) {
    if (c.alternative.any((a) => keys.contains(nameKey(a)))) return c;
  }
  return null;
}
