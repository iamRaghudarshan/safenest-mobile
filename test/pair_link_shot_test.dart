// Photograph the two screens a link can open (lib/screens/pair_link_screen.dart)
// at real phone widths and text sizes, light and dark, so a layout that does
// not fit is SEEN. Writes PNGs to SHOT_DIR when it is set; fails on any
// overflow either way.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/pair_link.dart';
import 'package:safenest/screens/pair_link_screen.dart';
import 'package:safenest/session.dart';
import 'package:safenest/theme.dart';

Future<void> _useRealFont() async {
  for (final path in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\arial.ttf']) {
    final f = File(path);
    if (!f.existsSync()) continue;
    final bytes = f.readAsBytesSync();
    for (final family in ['Roboto', 'packages/safenest/Roboto', '.SF UI Text']) {
      final loader = FontLoader(family)..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    }
    return;
  }
}

const _code = 'Zx9_kQ-3vT0bN8mLp2Ys7aWc4Hd1Ef6G';
String _link(String fields) => 'safenest://connect?sn=1&c=$_code&$fields';

void main() {
  final out = Platform.environment['SHOT_DIR'];
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final both = decidePairLink(
      _link('l=http%3A%2F%2F192.168.1.20%3A8080&p=https%3A%2F%2Fpriya.safenesthub.in'),
      signedIn: false) as PairLinkAsk;
  final wifi = decidePairLink(_link('l=http%3A%2F%2F192.168.1.20%3A8080'), signedIn: false) as PairLinkAsk;
  final long = decidePairLink(
      _link('p=https%3A%2F%2Fthe-sharma-family-photos-and-files.a-long-subdomain.example.co.in'),
      signedIn: false) as PairLinkAsk;
  const moved = PairLinkKeep(current: 'priya.safenesthub.in', wanted: 'photos.example.net', same: false);
  const same = PairLinkKeep(current: 'priya.safenesthub.in', wanted: 'priya.safenesthub.in', same: true);

  final screens = <String, Widget>{
    'ask': PairLinkAskScreen(brand: const Brand(), ask: both),
    'ask-wifi': PairLinkAskScreen(brand: const Brand(), ask: wifi),
    'ask-long': PairLinkAskScreen(brand: const Brand(), ask: long),
    'keep-moved': const PairLinkKeepScreen(brand: Brand(), keep: moved),
    'keep-same': const PairLinkKeepScreen(brand: Brand(), keep: same),
  };

  for (final entry in screens.entries) {
    for (final shape in const [(390.0, 760.0, 1.0), (320.0, 568.0, 1.3)]) {
      for (final b in Brightness.values) {
        final name = '${entry.key}-${shape.$1.toInt()}-x${shape.$3}-${b.name}';
        testWidgets('$name fits', (tester) async {
          tester.view.physicalSize = Size(shape.$1, shape.$2);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await _useRealFont();
          final key = GlobalKey();
          await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
            value: Session(),
            child: MaterialApp(
              theme: buildTheme(const Brand(), b, skin: AppSkin.bold),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(shape.$3)),
                child: child!,
              ),
              home: RepaintBoundary(key: key, child: entry.value),
            ),
          ));
          await tester.pump(const Duration(milliseconds: 400));
          final err = tester.takeException();
          if (out != null) {
            await tester.runAsync(() async {
              final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
              final ui.Image image = await box.toImage(pixelRatio: 1);
              final data = await image.toByteData(format: ui.ImageByteFormat.png);
              File('$out/link-$name.png').writeAsBytesSync(data!.buffer.asUint8List());
            });
          }
          expect(err, isNull, reason: 'overflow: $name');
        });
      }
    }
  }
}
