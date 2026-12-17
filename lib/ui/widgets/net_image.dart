import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';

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
  static var _running = 0;
  static final _waiting = <Completer<void>>[];

  static Future<File?> fetch(BuildContext context, String url) {
    final services = context.services;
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
        await services.download(url, f);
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
      return Image.file(
        f,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        // A small decode for a small box: thumbnails stay light.
        cacheWidth: widget.width == null
            ? null
            : (widget.width! * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (_, _, _) => widget.fallback,
      );
    },
  );
}
