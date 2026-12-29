import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:notty/data/web_photos.dart';
import 'package:notty/services/platform_services.dart';
import 'package:notty/services/web_page.dart';

/// What the page looks like from inside, for the log.
const _seen = '''
(function(){var b=document.body;return JSON.stringify([
innerWidth,innerHeight,devicePixelRatio,document.visibilityState,
document.readyState,document.images.length,
document.querySelectorAll('*').length,navigator.userAgent,
(b&&b.innerText||'').replace(/\\s+/g,' ').slice(0,300)])})()''';

/// Android's own browser window: an open album is gathered to its end, a
/// photo of it comes whole. Needs the network.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('photos of a site by its address', (t) async {
    final s = RealPlatformServices();
    final page = s.openWeb()!;
    await t.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: page.view()),
    );
    const album = 'https://vk.com/album-22822305_126315661';
    await page.open(phoneAddress(album));
    final g = WebGathering();
    var idle = 0, tall = 0;
    for (var i = 0; i < 120 && idle < (g.length == 0 ? 60 : 6); i++) {
      await t.pump(const Duration(milliseconds: 800));
      PageLook? l;
      try {
        l = PageLook.of(await page.run(collectScript));
      } catch (e) {
        debugPrint('web: $e');
      }
      if (l == null) continue;
      idle = g.take(l) || !l.end || l.tall != tall ? 0 : idle + 1;
      tall = l.tall;
    }
    debugPrint(
      'web: photos ${g.length} «${g.title}» at ${page.address.value}, '
      'idle $idle',
    );
    debugPrint('web: seen ${await page.run(_seen)}');
    // Another site: is it the window or the site that is silent?
    if (g.length == 0) {
      for (final u in [
        'https://m.vk.com/album-22822305_126315661',
        'https://commons.wikimedia.org/wiki/'
            'Category:Featured_pictures_of_landscapes',
      ]) {
        await page.open(u);
        final o = WebGathering();
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(milliseconds: 800));
          final l = PageLook.of(await page.run(collectScript));
          if (l != null) o.take(l);
        }
        debugPrint('web: $u gives ${o.length}');
        debugPrint('web: seen ${await page.run(_seen)}');
      }
    }
    expect(g.length, greaterThan(100));
    expect(idle, greaterThan(5));
    expect(g.title.length, greaterThan(4));
    final agent = await page.agent();
    final jar = await browserCookies(Uri.parse(page.address.value));
    debugPrint('web: agent $agent, cookies ${jar.length}');
    expect(jar, isNotEmpty);
    final w = g.photos.first;
    final big = await s.fetchWeb(
      biggerOf(w.url).first,
      agent: agent,
      referer: page.address.value,
    );
    final small = await s.fetchWeb(smallerOf(w.thumb), agent: agent);
    debugPrint('web: ${small.bytes.length} -> ${big.bytes.length}');
    expect(pictureEnding(big.bytes), isNotNull);
    expect(big.bytes.length, greaterThan(small.bytes.length));
    await page.forget();
    expect(await browserCookies(Uri.parse('https://m.vk.ru/')), isEmpty);
    page.dispose();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
