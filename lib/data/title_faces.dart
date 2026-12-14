import 'models.dart';

/// One way a title looks: anime, manga and ranobe, a film or a drama, a
/// book or a fanfic, a game. They are all the same kind of note (one
/// diary, one statistics); the face picks the kinds, words and where the
/// details come from.
enum TitleFace { anime, manga, screen, book, game }

const faceKinds = <TitleFace, List<String>>{
  TitleFace.anime: ['Аниме'],
  TitleFace.manga: ['Манга', 'Манхва', 'Ранобэ'],
  TitleFace.screen: ['Фильм', 'Сериал', 'Дорама', 'Мультфильм'],
  TitleFace.book: ['Книга', 'Фанфик'],
  TitleFace.game: ['Игра'],
};

TitleFace? faceOfKind(String kind) {
  for (final e in faceKinds.entries) {
    if (e.value.contains(kind)) return e.key;
  }
  return null;
}

TitleFace? faceOf(Node n) => faceOfKind(n.str('kind'));

/// A film watched in one sitting: no episodes, just «Посмотрел».
bool isMovie(Node n) =>
    const {'Фильм', 'Мультфильм'}.contains(n.str('kind')) &&
    n.data['tparts'] is! List;
