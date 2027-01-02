import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../services/platform_services.dart';
import '../app_scope.dart';
import 'picture_file.dart';

/// A picture from the web, fetched by the app's own download (which goes on
/// where a cut connection stopped) instead of Flutter's, which gives up:
/// some providers cut connections to Shikimori after a few kilobytes, and
/// then most pictures never showed. Kept in the cache folder, so scrolling
/// back and opening the search again costs nothing.
class NetImage extends StatefulWidget {
  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// Shown while it loads and when it cannot.
  final Widget fallback;

  const NetImage(
    this.url, {
    super.key,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    required this.fallback,
  });

  /// Pictures already asked for, by address, while the app is open.
  static final _files = <String, Future<File?>>{};

  /// At most this many downloads at once: a page of results does not open
  /// thirty connections.
  static const _parallel = 4;

  /// How long one picture may keep its place in the queue: a small copy
  /// (5–10 KB) that has not come by then is stuck, a full-size poster gets
  /// longer, as on a stalling line it comes in pieces.
  @visibleForTesting
  static var wait = const Duration(seconds: 25);
  @visibleForTesting
  static var waitSmall = const Duration(seconds: 15);

  static bool _small(String url) =>
      url.contains('/x96/') || url.contains('/x48/');

  /// Downloads still going, by address: asking again waits for the same one
  /// instead of starting a second into the same file.
  static final _going = <String, Future<void>>{};
  static var _running = 0;
  static final _waiting = <Completer<void>>[];

  static Future<File?> fetch(BuildContext context, String url) =>
      fetchWith(context.services, url);

  static Future<File?> fetchWith(PlatformServices services, String url) {
    return _files[url] ??= () async {
      while (_running >= _parallel) {
        final c = Completer<void>();
        _waiting.add(c);
        await c.future;
      }
      _running++;
      try {
        final dir = Directory('${(await services.tempDir()).path}/web_pics');
        await dir.create(recursive: true);
        final f = File('${dir.path}/${url.hashCode.toUnsigned(32)}');
        if (await f.exists() && await f.length() > 0) return f;
        // A picture stuck on a stalling line must not hold its place in the
        // queue for minutes: everything behind it (the poster of the chosen
        // title too) then never showed. After [wait] the place is given to
        // the next one; the download itself goes on and, once whole, is
        // found in the folder the next time.
        final going = _going[url] ??= services.download(url, f).whenComplete(
          () {
            // Not "=> remove": that returns this very future to wait on.
            _going.remove(url);
          },
        );
        await going.timeout(_small(url) ? waitSmall : wait);
        return f;
      } catch (_) {
        // Next time the picture is shown, it is tried again.
        unawaited(Future(() => _files.remove(url)));
        return null;
      } finally {
        _running--;
        if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
      }
    }();
  }

  @override
  State<NetImage> createState() => _NetImageState();
}

class _NetImageState extends State<NetImage> {
  Future<File?>? _file;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _file ??= NetImage.fetch(context, widget.url);
  }

  @override
  void didUpdateWidget(NetImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _file = NetImage.fetch(context, widget.url);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File?>(
    future: _file,
    builder: (context, snap) {
      final f = snap.data;
      if (f == null) return widget.fallback;
      return Image(
        // A small decode for a small box: thumbnails stay light.
        image: PictureFile.of(
          f,
          wide: widget.width == null
              ? null
              : (widget.width! * MediaQuery.devicePixelRatioOf(context))
                    .round(),
        ),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        errorBuilder: (_, _, _) => widget.fallback,
      );
    },
  );
}
