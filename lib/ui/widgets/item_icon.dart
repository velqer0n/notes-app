import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/card_utils.dart';
import '../../data/models.dart';
import '../../data/templates.dart';
import '../theme.dart';
import 'picture_file.dart';

/// Emblems that can be drawn on a folder (like E-notty's folder pictures).
class Emblem {
  final String id;
  final IconData icon;
  final Color color;
  final String label;
  const Emblem(this.id, this.icon, this.color, this.label);
}

const emblems = <Emblem>[
  Emblem('gem', Icons.diamond, Color(0xFF7CB342), 'Кристалл'),
  Emblem('search', Icons.search, Color(0xFF1E88E5), 'Лупа'),
  Emblem('heart', Icons.favorite, Color(0xFFE53935), 'Сердце'),
  Emblem('chat', Icons.chat_bubble, Color(0xFF26A69A), 'Сообщение'),
  Emblem('image', Icons.image, Color(0xFF43A047), 'Фото'),
  Emblem('cloud', Icons.cloud, Color(0xFF29B6F6), 'Облако'),
  Emblem('edit', Icons.edit, Color(0xFF8D6E63), 'Карандаш'),
  Emblem('star', Icons.star, Color(0xFFFFA000), 'Звезда'),
  Emblem('key', Icons.vpn_key, Color(0xFF6D4C41), 'Ключ'),
  Emblem('lock', Icons.lock, Color(0xFF546E7A), 'Замок'),
  Emblem('person', Icons.person, Color(0xFF5C6BC0), 'Человек'),
  Emblem('people', Icons.groups, Color(0xFF7E57C2), 'Люди'),
  Emblem('game', Icons.sports_esports, Color(0xFF3949AB), 'Игры'),
  Emblem('movie', Icons.movie, Color(0xFF212121), 'Кино'),
  Emblem('anime', Icons.auto_awesome, Color(0xFFEC407A), 'Аниме'),
  Emblem('music', Icons.music_note, Color(0xFF8E24AA), 'Музыка'),
  Emblem('book', Icons.menu_book, Color(0xFF6D4C41), 'Книги'),
  Emblem('work', Icons.work, Color(0xFF5D4037), 'Работа'),
  Emblem('money', Icons.payments, Color(0xFF2E7D32), 'Деньги'),
  Emblem('crypto', Icons.currency_bitcoin, Color(0xFFF57C00), 'Крипта'),
  Emblem('food', Icons.restaurant, Color(0xFFD84315), 'Еда'),
  Emblem('travel', Icons.flight, Color(0xFF0288D1), 'Поездки'),
  Emblem('health', Icons.local_hospital, Color(0xFFC62828), 'Здоровье'),
  Emblem('mosque', Icons.mosque, Color(0xFF00897B), 'Религия'),
  Emblem('school', Icons.school, Color(0xFF283593), 'Учёба'),
  Emblem('home', Icons.home, Color(0xFF6D4C41), 'Дом'),
  Emblem('car', Icons.directions_car, Color(0xFF455A64), 'Авто'),
  Emblem('sport', Icons.fitness_center, Color(0xFF37474F), 'Спорт'),
  Emblem('fight', Icons.sports_martial_arts, Color(0xFFD32F2F), 'Бой'),
  Emblem('fire', Icons.local_fire_department, Color(0xFFFF6F00), 'Огонь'),
  Emblem('bolt', Icons.bolt, Color(0xFFFBC02D), 'Молния'),
  Emblem('eye', Icons.visibility, Color(0xFFC62828), 'Глаз'),
  Emblem('shield', Icons.shield, Color(0xFF1565C0), 'Щит'),
  Emblem('magic', Icons.auto_fix_high, Color(0xFF7B1FA2), 'Магия'),
  Emblem('castle', Icons.castle, Color(0xFF5D4037), 'Замок (здание)'),
  Emblem('pets', Icons.pets, Color(0xFF6D4C41), 'Питомцы'),
  Emblem('tree', Icons.park, Color(0xFF2E7D32), 'Природа'),
  Emblem('card', Icons.credit_card, Color(0xFF2E7D32), 'Карта'),
  Emblem('gift', Icons.card_giftcard, Color(0xFFD81B60), 'Подарок'),
  Emblem('idea', Icons.lightbulb, Color(0xFFF9A825), 'Идея'),
];

Emblem? emblemById(String? id) {
  for (final e in emblems) {
    if (e.id == id) return e;
  }
  return null;
}

/// Grid icon of an item: folder, sheet of paper, checklist, account, person.
class ItemIcon extends StatelessWidget {
  final Node node;
  final double size;
  final bool locked;
  final Uint8List? photo;

  /// Of a folder: pictures of what is in it, looking out.
  final List<Uint8List> inside;

  /// How many photos there are, when more than the one on the cover.
  final int photos;

  const ItemIcon({
    this.inside = const [],
    this.photos = 0,
    super.key,
    required this.node,
    this.size = 56,
    this.locked = false,
    this.photo,
  });

  @override
  Widget build(BuildContext context) {
    Widget base;
    if (photo != null && !node.isFolder) {
      base = _PhotoGlyph(
        size: size,
        photo: photo!,
        round: node.type == NodeType.person,
      );
    } else {
      base = _glyph();
    }
    return _decorated(base);
  }

  Widget _glyph() {
    final Widget base;
    switch (node.type) {
      case NodeType.folder:
        base = FolderGlyph(
          size: size,
          color: Color(node.color ?? NColors.yellow.toARGB32()),
          emblem: emblemById(node.emblem),
          pictures: node.emblem == null ? inside : const [],
        );
      default:
        base = _sheet();
    }
    return base;
  }

  /// Any non-folder: a sheet with the type's mark, or the picture and
  /// colour chosen in "Значок и цвет".
  Widget _sheet() {
    final tint = node.color == null ? null : Color(node.color!);
    Icon icon(IconData i, Color c, [double k = 0.46]) =>
        Icon(i, size: size * k, color: tint ?? c);
    final custom = emblemById(node.emblem);
    final Widget? overlay;
    if (custom != null) {
      overlay = icon(custom.icon, custom.color);
    } else {
      overlay = switch (node.type) {
        NodeType.note when node.template != null => icon(
          templateIcon(node),
          templateColor(node),
        ),
        NodeType.checklist => _ChecklistMarks(size: size),
        NodeType.account => icon(Icons.vpn_key, const Color(0xFFB8860B), 0.42),
        NodeType.person => icon(Icons.person, const Color(0xFF5C6BC0), 0.5),
        _ => null,
      };
    }
    return SheetGlyph(size: size, overlay: overlay, tint: tint);
  }

  Widget _decorated(Widget base) {
    return SizedBox(
      width: size * 1.15,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          base,
          if (node.starred)
            Positioned(
              right: -2,
              top: -4,
              child: Icon(
                Icons.star,
                size: size * 0.36,
                color: NColors.yellow,
                shadows: const [Shadow(blurRadius: 2)],
              ),
            ),
          if (locked)
            Positioned(
              left: 0,
              top: -2,
              child: Icon(
                Icons.lock,
                size: size * 0.32,
                color: const Color(0xFFCFD8DC),
                shadows: const [Shadow(blurRadius: 2)],
              ),
            ),
          if (node.rating > 0)
            Positioned(
              right: -2,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.star, size: size * 0.2, color: NColors.yellow),
                    Text(
                      '${node.shownRating}',
                      style: TextStyle(
                        fontSize: size * 0.2,
                        color: NColors.yellow,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (photos > 1 && node.rating <= 0)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                key: Key('photos_${node.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '$photos',
                  style: TextStyle(
                    fontSize: size * 0.2,
                    color: Colors.white,
                    height: 1.3,
                  ),
                ),
              ),
            ),
          if (node.reminder != null)
            Positioned(
              left: 0,
              top: -2,
              child: Icon(
                Icons.alarm,
                size: size * 0.28,
                color: const Color(0xFF80CBC4),
                shadows: const [Shadow(blurRadius: 2)],
              ),
            ),
          if (node.pinned)
            Positioned(
              left: 0,
              bottom: 0,
              child: Icon(
                Icons.push_pin,
                size: size * 0.28,
                color: NColors.textDim,
              ),
            ),
        ],
      ),
    );
  }
}

class FolderGlyph extends StatelessWidget {
  final double size;
  final Color color;
  final Emblem? emblem;
  final List<Uint8List> pictures;
  const FolderGlyph({
    this.pictures = const [],
    super.key,
    required this.size,
    required this.color,
    this.emblem,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size * 1.1,
      height: size,
      child: CustomPaint(
        painter: _FolderPainter(color, back: true, front: pictures.isEmpty),
        foregroundPainter: pictures.isEmpty
            ? null
            : _FolderPainter(color, low: true),
        child: pictures.isNotEmpty
            ? _pictures()
            : emblem == null
            ? null
            : Padding(
                padding: EdgeInsets.only(top: size * 0.3),
                child: Center(
                  child: Icon(
                    emblem!.icon,
                    size: size * 0.42,
                    color: emblem!.color,
                  ),
                ),
              ),
      ),
    );
  }
}

/// Where the pictures stand: side by side, the front of the folder over them.
extension on FolderGlyph {
  Widget _pictures() => Padding(
    key: const Key('folderPictures'),
    padding: EdgeInsets.fromLTRB(size * 0.1, size * 0.08, size * 0.1, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final p in pictures)
          Expanded(
            child: Container(
              height: size * 0.76,
              margin: EdgeInsets.symmetric(horizontal: size * 0.012),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: NColors.paper, width: 1),
                image: DecorationImage(
                  image: ResizeImage(
                    PictureBytes(p),
                    width: 256,
                    policy: ResizeImagePolicy.fit,
                  ),
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _FolderPainter extends CustomPainter {
  final Color color;

  /// What is drawn of it; [low]: the front leaves room for pictures.
  final bool back, front, low;
  _FolderPainter(
    this.color, {
    this.back = false,
    this.front = true,
    this.low = false,
  });

  @override
  void paint(Canvas canvas, Size s) {
    final hsl = HSLColor.fromColor(color);
    final dark = hsl
        .withLightness((hsl.lightness * 0.72).clamp(0.0, 1.0))
        .toColor();
    final light = hsl
        .withLightness((hsl.lightness + 0.12).clamp(0.0, 1.0))
        .toColor();
    final w = s.width, h = s.height;
    final outline = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    // back with tab
    final back = Path()
      ..moveTo(w * 0.04, h * 0.18)
      ..lineTo(w * 0.36, h * 0.18)
      ..lineTo(w * 0.44, h * 0.28)
      ..lineTo(w * 0.94, h * 0.28)
      ..lineTo(w * 0.94, h * 0.9)
      ..lineTo(w * 0.04, h * 0.9)
      ..close();
    if (this.back) {
      canvas.drawPath(back, Paint()..color = dark);
      canvas.drawPath(back, outline);
      // paper sticking out
      if (this.front) {
        canvas.drawRect(
          Rect.fromLTWH(w * 0.12, h * 0.3, w * 0.72, h * 0.3),
          Paint()..color = NColors.paper,
        );
      }
    }
    if (!this.front) return;
    final top = low ? 0.68 : 0.4;
    final front = Path()
      ..moveTo(w * 0.04, h * top)
      ..lineTo(w * 0.96, h * top)
      ..lineTo(w * 0.94, h * 0.9)
      ..lineTo(w * 0.04, h * 0.9)
      ..close();
    canvas.drawPath(
      front,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [light, color],
        ).createShader(Rect.fromLTWH(0, h * top, w, h * (0.9 - top))),
    );
    canvas.drawPath(front, outline);
  }

  @override
  bool shouldRepaint(_FolderPainter old) =>
      old.color != color ||
      old.back != back ||
      old.front != front ||
      old.low != low;
}

class SheetGlyph extends StatelessWidget {
  final double size;
  final Widget? overlay;

  /// Colour chosen for the note: tints the paper and the folded corner.
  final Color? tint;
  const SheetGlyph({super.key, required this.size, this.overlay, this.tint});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size * 0.82,
      height: size,
      child: CustomPaint(
        painter: _SheetPainter(lines: overlay == null, tint: tint),
        child: overlay == null
            ? null
            : Padding(
                padding: EdgeInsets.only(top: size * 0.12),
                child: Center(child: overlay),
              ),
      ),
    );
  }
}

class _SheetPainter extends CustomPainter {
  final bool lines;
  final Color? tint;
  _SheetPainter({required this.lines, this.tint});

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final fold = w * 0.26;
    final sheet = Path()
      ..moveTo(w * 0.06, h * 0.04)
      ..lineTo(w * 0.94 - fold, h * 0.04)
      ..lineTo(w * 0.94, h * 0.04 + fold)
      ..lineTo(w * 0.94, h * 0.96)
      ..lineTo(w * 0.06, h * 0.96)
      ..close();
    canvas.drawPath(
      sheet,
      Paint()
        ..color = tint == null
            ? NColors.paper
            : Color.lerp(NColors.paper, tint, 0.3)!,
    );
    canvas.drawPath(
      sheet,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke,
    );
    final corner = Path()
      ..moveTo(w * 0.94 - fold, h * 0.04)
      ..lineTo(w * 0.94 - fold, h * 0.04 + fold)
      ..lineTo(w * 0.94, h * 0.04 + fold)
      ..close();
    canvas.drawPath(corner, Paint()..color = tint ?? const Color(0xFFD9D4C3));
    if (lines) {
      final p = Paint()
        ..color = const Color(0xFF9E9E9E)
        ..strokeWidth = 1.2;
      for (var i = 0; i < 6; i++) {
        final y = h * (0.36 + i * 0.1);
        canvas.drawLine(Offset(w * 0.18, y), Offset(w * 0.82, y), p);
      }
    }
  }

  @override
  bool shouldRepaint(_SheetPainter old) =>
      old.lines != lines || old.tint != tint;
}

class _ChecklistMarks extends StatelessWidget {
  final double size;
  const _ChecklistMarks({required this.size});

  @override
  Widget build(BuildContext context) {
    Widget row(bool done) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          done ? Icons.check : Icons.close,
          size: size * 0.16,
          color: done ? const Color(0xFF43A047) : const Color(0xFFE53935),
        ),
        Container(width: size * 0.3, height: 2, color: const Color(0xFF607D8B)),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [row(true), row(false), row(true)],
    );
  }
}

class _PhotoGlyph extends StatelessWidget {
  final double size;
  final Uint8List photo;
  final bool round;
  const _PhotoGlyph({
    required this.size,
    required this.photo,
    this.round = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size * (round ? 0.9 : 0.78),
      height: size * (round ? 0.9 : 1.0),
      decoration: BoxDecoration(
        shape: round ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: round ? null : BorderRadius.circular(4),
        border: Border.all(color: NColors.paper, width: 2),
        // Decode small: a grid of covers must stay light on memory.
        image: DecorationImage(
          image: ResizeImage(
            PictureBytes(photo),
            width: 256,
            policy: ResizeImagePolicy.fit,
          ),
          fit: BoxFit.cover,
        ),
      ),
    );
  }
}

IconData templateIcon(Node n) {
  final own = n.template?.emblem;
  if (own != null) return emblemById(own)?.icon ?? Icons.description;
  switch (n.template?.id) {
    case 'character':
      return Icons.face;
    case 'story':
      return Icons.auto_stories;
    case 'recipe':
      return Icons.restaurant;
    case 'top':
      return Icons.emoji_events;
    case 'tier':
      return Icons.leaderboard;
    case 'group':
      return Icons.groups;
    case 'card':
      return Icons.credit_card;
    case 'wifi':
      return Icons.wifi;
    case 'ecp':
      return Icons.key;
    case 'doc':
      return Icons.badge;
    case 'med':
      return Icons.medication;
    case 'workout':
      return Icons.fitness_center;
    case 'place':
      return Icons.place;
    case 'car':
      return Icons.directions_car;
    case 'technique':
      return Icons.auto_fix_high;
    case 'location':
      return Icons.castle;
    case 'event':
      return Icons.flash_on;
    case 'creature':
      return Icons.pets;
    case 'item':
      return Icons.shield;
    case 'smart':
      return Icons.auto_awesome;
    case 'board':
      return Icons.dashboard_customize;
    case 'phrases':
      return Icons.style;
    case 'map':
      return Icons.map;
    case 'title':
      return switch (n.str('kind')) {
        'Аниме' => Icons.auto_awesome,
        'Фильм' || 'Мультфильм' => Icons.movie,
        'Сериал' || 'Дорама' => Icons.tv,
        'Книга' || 'Фанфик' || 'Ранобэ' => Icons.menu_book,
        'Манга' || 'Манхва' || 'Маньхуа' => Icons.import_contacts,
        'Игра' => Icons.sports_esports,
        _ => Icons.local_movies,
      };
  }
  return Icons.description;
}

Color templateColor(Node n) => n.template?.color != null
    ? Color(n.template!.color!)
    : n.template?.id == 'card' &&
          cardStyleColors(n.str('cardStyle'), n.str('bank')) != null
    ? Color(cardStyleColors(n.str('cardStyle'), n.str('bank'))!.$2)
    : switch (n.template?.id) {
        'character' => const Color(0xFF8E24AA),
        'story' => const Color(0xFF7B1FA2),
        'recipe' => const Color(0xFFE64A19),
        'top' || 'tier' => const Color(0xFFFFA000),
        'group' => const Color(0xFF3949AB),
        'card' => const Color(0xFF2E7D32),
        'wifi' => const Color(0xFF0288D1),
        'doc' => const Color(0xFF5D4037),
        'ecp' => const Color(0xFF00897B),
        'med' => const Color(0xFFD32F2F),
        'workout' => const Color(0xFF455A64),
        'place' => const Color(0xFF00897B),
        'car' => const Color(0xFF37474F),
        'technique' => const Color(0xFF6A1B9A),
        'location' => const Color(0xFF558B2F),
        'event' => const Color(0xFFE64A19),
        'creature' => const Color(0xFF6D4C41),
        'item' => const Color(0xFF1565C0),
        'smart' => const Color(0xFFF9A825),
        'board' => const Color(0xFFFF7043),
        'phrases' => const Color(0xFF5C6BC0),
        'map' => const Color(0xFF26A69A),
        _ => const Color(0xFFD81B60),
      };
