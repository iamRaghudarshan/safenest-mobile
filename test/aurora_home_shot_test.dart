// Photograph Aurora Home at real phone widths and text sizes, so a layout that
// does not fit is SEEN rather than reasoned about. Writes PNGs to a folder given
// by SHOT_DIR and fails on any overflow, at every size.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/customize.dart';
import 'package:safenest/screens/vivid_home.dart';
import 'package:safenest/theme.dart';

Future<void> _useRealFont() async {
  // CI has no Windows fonts; set NO_REAL_FONT=1 to draw with its square font.
  if (Platform.environment['NO_REAL_FONT'] != null) return;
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

void main() {
  final out = Platform.environment['SHOT_DIR'];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Customize.reloadForTest();
  });

  for (final width in [320.0, 360.0, 393.0, 412.0]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('Aurora Home fits at ${width.toInt()}dp, text x$scale', (tester) async {
        // Tall enough to hold the whole page, so the picture shows all of it.
        tester.view.physicalSize = Size(width, 2600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await _useRealFont();
        final key = GlobalKey();
        await tester.pumpWidget(MaterialApp(
          theme: buildTheme(const Brand(), Brightness.light, skin: AppSkin.bold),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: key,
            child: VividHome(
              brand: const Brand(),
              debugData: const VividHomeData(photos: 12480, documents: 326),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 400));
        final err = tester.takeException();
        if (out != null) {
          await tester.runAsync(() async {
            final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final ui.Image image = await b.toImage(pixelRatio: 1);
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            File('$out/home-${width.toInt()}-x$scale.png').writeAsBytesSync(data!.buffer.asUint8List());
          });
        }
        expect(err, isNull, reason: 'overflow at ${width.toInt()}dp, text x$scale');
      });
    }
  }
}
