import 'models.dart';

/// A mark on a map picture: where (0..1 of width and height), what it is
/// (a linked note and/or a caption).
class MapPin {
  final String id;
  double x, y;
  String? target;
  String label;
  MapPin({
    String? id,
    required this.x,
    required this.y,
    this.target,
    this.label = '',
  }) : id = id ?? newId();

  Map<String, dynamic> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'target': ?target,
    if (label.isNotEmpty) 'label': label,
  };

  static MapPin? fromJson(Object? j) {
    if (j is! Map) return null;
    final x = (j['x'] as num?)?.toDouble();
    final y = (j['y'] as num?)?.toDouble();
    if (x == null || y == null) return null;
    return MapPin(
      id: j['id'] as String?,
      x: x.clamp(0, 1),
      y: y.clamp(0, 1),
      target: j['target'] as String?,
      label: (j['label'] as String?) ?? '',
    );
  }
}

extension WorldMap on Node {
  bool get isMap => data['template'] == 'map';

  /// The picture (an image attachment id).
  String? get mapImage => data['mapImage'] as String?;

  /// Width / height of the picture.
  double get mapRatio => (data['mapRatio'] as num?)?.toDouble() ?? 1.5;

  List<MapPin> get pins => [
    for (final p in (data['pins'] as List?) ?? const []) ?MapPin.fromJson(p),
  ];
  set pins(List<MapPin> l) {
    if (l.isEmpty) {
      data.remove('pins');
    } else {
      data['pins'] = [for (final p in l) p.toJson()];
    }
  }
}

/// Maps where note [id] has a mark: (map, pin).
List<(Node, MapPin)> mapsShowing(Iterable<Node> all, String id) => [
  for (final m in all)
    if (!m.isTrashed && m.isMap)
      for (final p in m.pins)
        if (p.target == id) (m, p),
];

/// What a pin is called: its caption, else the linked note's title.
String pinTitle(MapPin p, Node? target) =>
    p.label.isNotEmpty ? p.label : (target?.displayTitle ?? 'Метка');
