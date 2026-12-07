// Photograph the search screen (design SA) empty and with results, at real
// phone widths and text sizes, so a layout that does not fit is SEEN. Writes
// PNGs to SHOT_DIR when it is set; fails on any overflow either way.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:safenest/memory/dictation.dart';
import 'package:safenest/screens/search_screen.dart';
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

const _results = {
  'query': 'electricity',
  'total': 9,
  'groups': [
    {
      'kind': 'expenses', 'label': 'Expenses', 'count': 4,
      'items': [
        {'id': 1, 'title': 'Electricity bill', 'sub': 'UPI', 'amount': 2450,
         'when': '04-03-2025', 'route': 'expenses'},
        {'id': 2, 'title': 'Electricity bill', 'sub': 'UPI', 'amount': 2180,
         'when': '04-02-2025', 'route': 'expenses'},
        {'id': 3, 'title': 'Electricity bill', 'sub': 'Card', 'amount': 2610,
         'when': '04-01-2025', 'route': 'expenses'},
      ]
    },
    {
      'kind': 'photos', 'label': 'Photos', 'count': 4,
      'items': [
        {'id': 11, 'title': 'Bill', 'matched': 'text'},
        {'id': 12, 'title': 'Bill', 'matched': 'text'},
        {'id': 13, 'title': 'Meter', 'matched': 'looks'},
        {'id': 14, 'title': 'Bill', 'matched': 'text', 'kind': 'video'},
      ]
    },
    {
      'kind': 'documents', 'label': 'Documents', 'count': 1,
      'items': [
        {'id': 21, 'title': 'EB bill March.pdf', 'sub': 'Bills', 'inside': true},
      ]
    },
    {
      'kind': 'folders', 'label': 'Folders', 'count': 1,
      'items': [
        {'id': 31, 'title': 'House electricity papers', 'sub': 'Folder'},
      ]
    },
  ],
};

void main() {
  final out = Platform.environment['SHOT_DIR'];

  for (final width in [320.0, 393.0]) {
    for (final scale in [1.0, 1.3]) {
      for (final withResults in [false, true]) {
        final name = '${withResults ? 'results' : 'empty'}-${width.toInt()}-x$scale';
        testWidgets('search $name fits', (tester) async {
          SharedPreferences.setMockInitialValues({
            'search_recent_v1': '["electricity","pan card","goa trip","hdfc"]',
          });
          tester.view.physicalSize = Size(width, 1300);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await _useRealFont();
          final key = GlobalKey();
          await tester.pumpWidget(ChangeNotifierProvider<Session>.value(
            value: Session(),
            child: MaterialApp(
              theme: buildTheme(const Brand(), Brightness.light, skin: AppSkin.bold),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: RepaintBoundary(
                key: key,
                child: SearchScreen(
                  onOpen: (_) {},
                  dictation: FakeDictation(),
                  initialResults: withResults ? _results : null,
                ),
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
              File('$out/search-$name.png').writeAsBytesSync(data!.buffer.asUint8List());
            });
          }
          expect(err, isNull, reason: 'overflow: $name');
        });
      }
    }
  }
}
