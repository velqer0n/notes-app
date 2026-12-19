import 'package:flutter_test/flutter_test.dart';
import 'package:notty/data/episodes.dart';
import 'package:notty/data/mentions.dart';
import 'package:notty/data/models.dart';

import 'helpers.dart';

void main() {
  test('episodes by score and emotion', () async {
    final (_, v) = await newVault();
    final t = await v.createNode(
      NodeType.note,
      null,
      title: 'Блич',
      template: 'title',
    );
    t.setEpisode(3, EpisodeMark(rating: 10, emotions: ['🔥']));
    t.setEpisode(5, EpisodeMark(rating: 6, emotions: ['😂']));
    t.setEpisode(7, EpisodeMark(rating: 9, emotions: ['😂', '🔥']));
    t.setEpisode(8, EpisodeMark(note: 'просто заметка'));
    expect(filterEpisodes(t), [3, 5, 7]);
    expect(filterEpisodes(t, score: (9, 10)), [3, 7]);
    expect(filterEpisodes(t, emotion: '😂'), [5, 7]);
    expect(filterEpisodes(t, score: (9, 10), emotion: '😂'), [7]);
  });

  test('names in episode text, inflected, by any part or other name', () async {
    final (_, v) = await newVault();
    Future<Node> ch(String t, [List<String> aka = const []]) async {
      final n = await v.createNode(
        NodeType.note,
        null,
        title: t,
        template: 'character',
      );
      if (aka.isNotEmpty) n.data['aliases'] = aka;
      return n;
    }

    final ichigo = await ch('Ичиго Куросаки');
    final rukia = await ch('Рукия Кучики');
    final yama = await ch('Генрюсай Ямамото', ['Старик Ямамото']);
    final orihime = await ch('Орихимэ Иноуэ');
    final people = [ichigo, rukia, yama, orihime];
    expect(mentionedIn('Ямамото сжёг всех, потом Рукии помог Ичиго', people), [
      yama,
      rukia,
      ichigo,
    ]);
    expect(mentionedIn('ничего особенного', people), isEmpty);
    // «Куро» alone is not Куросаки.
    expect(mentionedIn('куро-кун', people), isEmpty);
  });
}
