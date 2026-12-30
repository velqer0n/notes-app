import 'package:material_ui/material_ui.dart';

import '../core/image_size.dart';
import '../data/models.dart';
import '../data/title_parts.dart';
import '../data/vault.dart';
import 'app_scope.dart';
import 'navigation.dart';
import 'poster_clean.dart' show cleanTitlePosters;
import 'shikimori_import.dart' show shikiPicBig, shikiPicSrc;
import 'theme.dart';
import 'widgets/attachments_view.dart';

/// A new poster waiting for the user's yes: an update never swaps a poster
/// that is there on its own, it shows the two side by side first.
class PosterOffer {
  /// '' — the title's own poster; else the id of the part.
  final String at;

  /// The poster now.
  final String cur;

  /// The new one, kept in the note until decided.
  final String got;

  /// Its size in bytes: the same picture declined once is not offered again.
  final int bytes;

  const PosterOffer({
    required this.at,
    required this.cur,
    required this.got,
    required this.bytes,
  });

  Map<String, dynamic> toJson() => {
    'at': at,
    'cur': cur,
    'got': got,
    'bytes': bytes,
  };

  static PosterOffer? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = j['at'], cur = j['cur'], got = j['got'];
    if (at is! String || cur is! String || got is! String) return null;
    return PosterOffer(
      at: at,
      cur: cur,
      got: got,
      bytes: j['bytes'] is int ? j['bytes'] as int : 0,
    );
  }
}

const _offersKey = 'posterOffers';
const _declinedKey = 'posterNo';

/// The posters of [t] waiting for a yes or no.
List<PosterOffer> posterOffers(Node t) {
  final raw = t.data[_offersKey] as List?;
  if (raw == null) return [];
  final parts = {for (final p in t.titleParts) p.id};
  return [
    for (final j in raw)
      // One for a season deleted since has nowhere to go.
      if (PosterOffer.fromJson(j) case final o?
          when o.at.isEmpty || parts.contains(o.at))
        o,
  ];
}

void _setOffers(Node t, List<PosterOffer> l) {
  if (l.isEmpty) {
    t.data.remove(_offersKey);
  } else {
    t.data[_offersKey] = [for (final o in l) o.toJson()];
  }
}

/// Takes back the offers for parts [ids]; returns them.
List<PosterOffer> forgetOffers(Node t, Set<String> ids) {
  final l = posterOffers(t);
  final gone = l.where((o) => ids.contains(o.at)).toList();
  if (gone.isNotEmpty) {
    _setOffers(t, l.where((o) => !ids.contains(o.at)).toList());
  }
  return gone;
}

/// How many posters wait for a yes or no in [notes].
int posterOffersCount(Iterable<Node> notes) =>
    notes.fold(0, (n, t) => n + posterOffers(t).length);

/// Where [o] would go, in words: «Постер» or the part's name.
String posterOfferLabel(Node t, PosterOffer o) {
  if (o.at.isEmpty) return 'Постер';
  final p = t.titleParts.where((p) => p.id == o.at).firstOrNull;
  return p == null ? 'Постер части' : partLabel(t, p);
}

/// [got] has come for place [at] (the title's poster: '', or a part's id)
/// where [cur] is now. With nothing there it is set at once (nothing to
/// compare with) and true is returned; else it waits for the user as an
/// offer (an older one for the same place gives way) and false is returned.
/// A picture the user already said no to is dropped.
Future<bool> offerPoster(
  Vault vault,
  Node t, {
  required String at,
  required String? cur,
  required String got,
}) async {
  final has = cur != null && cur.isNotEmpty && cur != got;
  if (!has) return true;
  var bytes = 0;
  try {
    bytes = (await vault.readAttachment(got)).length;
  } catch (_) {}
  final no = (t.data[_declinedKey] as List?) ?? const [];
  if (bytes > 0 && no.contains('$at|$bytes')) {
    await vault.removeAttachment(t, got);
    return false;
  }
  final l = posterOffers(t);
  for (final o in l.where((o) => o.at == at).toList()) {
    l.remove(o);
    if (o.got != got) await vault.removeAttachment(t, o.got);
  }
  l.add(PosterOffer(at: at, cur: cur, got: got, bytes: bytes));
  _setOffers(t, l);
  return false;
}

/// Is [id] used anywhere in [t] (its gallery, a part, an episode)?
bool _used(Node t, String id) =>
    t.gallery.contains(id) || t.titleParts.any((p) => p.poster == id);

/// «Заменить»: [o]'s picture takes the place of the one now; the old one
/// goes only when the app put it there (yours stays in the gallery).
Future<void> acceptPosterOffer(Vault vault, Node t, PosterOffer o) async {
  final l = posterOffers(t)..removeWhere((x) => x.got == o.got);
  _setOffers(t, l);
  final mine = shikiPicBig(t, o.cur, posterOfferLabel(t, o)) == null;
  final parts = t.titleParts;
  if (o.at.isEmpty) {
    t.gallery = [
      o.got,
      for (final g in t.gallery)
        if (g != o.got && (mine || g != o.cur)) g,
    ];
    // Parts that showed the title's poster show the new one.
    for (final p in parts) {
      if (p.poster == o.cur) p.poster = o.got;
    }
  } else {
    for (final p in parts) {
      if (p.id == o.at) p.poster = o.got;
    }
  }
  t.titleParts = parts;
  if (!mine && !_used(t, o.cur) && t.attachments.any((a) => a.id == o.cur)) {
    await vault.removeAttachment(t, o.cur);
    final m = t.data['shikiImg'];
    if (m is Map) m.remove(o.cur);
  }
  await vault.save(t);
  // A season may still show a weak copy of the same picture.
  await cleanTitlePosters(vault, t);
}

/// «Оставить»: the new picture goes and is not offered again.
Future<void> declinePosterOffer(Vault vault, Node t, PosterOffer o) async {
  final l = posterOffers(t)..removeWhere((x) => x.got == o.got);
  _setOffers(t, l);
  if (o.bytes > 0) {
    final no = [...((t.data[_declinedKey] as List?) ?? const [])];
    final key = '${o.at}|${o.bytes}';
    if (!no.contains(key)) no.add(key);
    t.data[_declinedKey] = no;
  }
  if (!_used(t, o.got)) await vault.removeAttachment(t, o.got);
  final m = t.data['shikiImg'];
  if (m is Map) m.remove(o.got);
  await vault.save(t);
}

/// Opens the comparison of the posters waiting in [notes] (all the
/// library's when null).
Future<void> openPosterOffers(BuildContext context, {List<Node>? notes}) =>
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PosterOffersScreen(notes: notes)),
    );

/// «Сейчас» and «Новый» side by side, with where each came from and its
/// size: «Заменить» or «Оставить», one by one or all at once.
class PosterOffersScreen extends StatefulWidget {
  final List<Node>? notes;
  const PosterOffersScreen({super.key, this.notes});

  @override
  State<PosterOffersScreen> createState() => _PosterOffersScreenState();
}

class _PosterOffersScreenState extends State<PosterOffersScreen> {
  bool _busy = false;

  List<(Node, PosterOffer)> _all(Vault v) => [
    for (final n in widget.notes ?? v.everyNote)
      if (v.get(n.id) case final t? when !v.isClosed(t))
        for (final o in posterOffers(t)) (t, o),
  ];

  Future<void> _each(bool yes, List<(Node, PosterOffer)> l) async {
    setState(() => _busy = true);
    final v = context.vault;
    for (final (t, o) in l) {
      yes
          ? await acceptPosterOffer(v, t, o)
          : await declinePosterOffer(v, t, o);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final v = context.vault;
    final all = _all(v);
    return Scaffold(
      appBar: AppBar(
        title: Text('Постеры на проверку: ${all.length}'),
        actions: [
          if (all.length > 1) ...[
            TextButton(
              key: const Key('offersKeepAll'),
              onPressed: _busy ? null : () => _each(false, all),
              child: const Text('ОСТАВИТЬ ВСЕ'),
            ),
            TextButton(
              key: const Key('offersTakeAll'),
              onPressed: _busy ? null : () => _each(true, all),
              child: const Text('ЗАМЕНИТЬ ВСЕ'),
            ),
          ],
        ],
      ),
      body: all.isEmpty
          ? Center(
              child: Text(
                'Новых постеров на проверку нет',
                style: TextStyle(color: NColors.textDim),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                for (final (t, o) in all)
                  _OfferCard(
                    key: ValueKey(o.got),
                    node: t,
                    offer: o,
                    busy: _busy,
                    onDecide: (yes) => _each(yes, [(t, o)]),
                  ),
              ],
            ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  final Node node;
  final PosterOffer offer;
  final bool busy;
  final void Function(bool yes) onDecide;
  const _OfferCard({
    super.key,
    required this.node,
    required this.offer,
    required this.busy,
    required this.onDecide,
  });

  @override
  Widget build(BuildContext context) {
    final label = posterOfferLabel(node, offer);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => openNode(context, node),
              child: Text(
                label == 'Постер'
                    ? node.displayTitle
                    : '${node.displayTitle} · $label',
                style: const TextStyle(fontSize: 15),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _Side(node: node, id: offer.cur, title: 'Сейчас'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Side(node: node, id: offer.got, title: 'Новый'),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: Key('offerKeep_${offer.got}'),
                  onPressed: busy ? null : () => onDecide(false),
                  child: const Text('ОСТАВИТЬ'),
                ),
                FilledButton(
                  key: Key('offerTake_${offer.got}'),
                  onPressed: busy ? null : () => onDecide(true),
                  child: const Text('Заменить'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One of the two: the picture (a tap opens it large), where it came
/// from and how big it is.
class _Side extends StatefulWidget {
  final Node node;
  final String id;
  final String title;
  const _Side({required this.node, required this.id, required this.title});

  @override
  State<_Side> createState() => _SideState();
}

class _SideState extends State<_Side> {
  Future<(int, int)?>? _size;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _size ??= context.vault
        .readAttachment(widget.id)
        .then(imageSize, onError: (_) => null);
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.node.attachments
        .where((a) => a.kind == AttachmentKind.image)
        .toList();
    final i = images.indexWhere((a) => a.id == widget.id);
    final src = shikiPicSrc(widget.node, widget.id);
    final from = src == null ? 'ваш' : src.label;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: TextStyle(color: NColors.textDim)),
        const SizedBox(height: 4),
        GestureDetector(
          onTap: i < 0
              ? null
              : () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ImageViewer(
                      node: widget.node,
                      images: images,
                      initial: i,
                    ),
                  ),
                ),
          child: AspectRatio(
            aspectRatio: 0.7,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: EncryptedImage(attachmentId: widget.id, cacheWidth: 600),
            ),
          ),
        ),
        const SizedBox(height: 4),
        FutureBuilder<(int, int)?>(
          future: _size,
          builder: (_, s) => Text(
            s.data == null ? from : '$from · ${s.data!.$1}×${s.data!.$2}',
            style: TextStyle(color: NColors.textDim, fontSize: 12.5),
          ),
        ),
      ],
    );
  }
}
