// Drive-style folders on the Files screen: one colour per folder (the same as
// the web), the star, and the grid tile and list row.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safenest/widgets/files_kit.dart';

Widget _host(Widget child, {Brightness b = Brightness.light}) => MaterialApp(
      theme: ThemeData(brightness: b),
      home: Scaffold(body: Center(child: SizedBox(width: 120, child: child))),
    );

void main() {
  group('folder colour', () {
    test('comes from the id, so it never changes as folders are added', () {
      expect(filesFolderTone({'id': 3}), filesFolderTone({'id': 3, 'name': 'renamed'}));
      expect(filesFolderTone({'id': 1}), isNot(filesFolderTone({'id': 2})));
    });
    test('matches the web palette (id % 8)', () {
      expect(filesFolderTone({'id': 1}), const Color(0xFF16A34A));
      expect(filesFolderTone({'id': 8}), const Color(0xFF2563EB));
    });
    test('a folder with no id still gets a colour', () {
      expect(filesFolderTone({}), kFilesFolderTones.first);
    });
  });

  test('starred reads 1 or true, anything else is not starred', () {
    expect(filesFolderStarred({'is_favourite': 1}), isTrue);
    expect(filesFolderStarred({'is_favourite': true}), isTrue);
    expect(filesFolderStarred({'is_favourite': 0}), isFalse);
    expect(filesFolderStarred({}), isFalse);
  });

  testWidgets('grid tile shows the name, the count and the star', (t) async {
    var opened = 0, menu = 0;
    await t.pumpWidget(_host(FilesFolderTile(
      folder: const {'id': 1, 'name': 'Bank statements', 'documents': 24, 'folders': 2, 'is_favourite': 1},
      onTap: () => opened++,
      onMore: () => menu++,
    )));
    expect(find.text('Bank statements'), findsOneWidget);
    expect(find.text('2 folders · 24 items'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    await t.tap(find.text('Bank statements'));
    await t.tap(find.byIcon(Icons.more_vert_rounded));
    await t.longPress(find.text('Bank statements'));
    expect(opened, 1);
    expect(menu, 2);
  });

  testWidgets('an unstarred folder has no star', (t) async {
    await t.pumpWidget(_host(FilesFolderTile(folder: const {'id': 2, 'name': 'Tax', 'documents': 0, 'folders': 0}, onTap: () {})));
    expect(find.byIcon(Icons.star_rounded), findsNothing);
    expect(find.text('Empty'), findsOneWidget);
  });

  testWidgets('a long name fits in the tile in dark mode too', (t) async {
    await t.pumpWidget(_host(
      FilesFolderTile(
        folder: const {'id': 4, 'name': 'House documents and property papers from the bank', 'documents': 11, 'folders': 1},
        onTap: () {},
        onMore: () {},
      ),
      b: Brightness.dark,
    ));
    expect(t.takeException(), isNull);
  });

  testWidgets('list row shows date and count, and opens', (t) async {
    var opened = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FilesFolderRow(
          folder: const {'id': 5, 'name': 'Kids school', 'documents': 9, 'folders': 0, 'updated_at': '2026-11-02T10:00:00', 'is_favourite': 1},
          onTap: () => opened++,
          onMore: () {},
        ),
      ),
    ));
    expect(find.text('Kids school'), findsOneWidget);
    expect(find.text('2 Nov 2026 · 9 items'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    await t.tap(find.text('Kids school'));
    expect(opened, 1);
  });
}
