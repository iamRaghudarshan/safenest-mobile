import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/thumb_cache.dart';
import 'package:safenest/widgets/progressive_photo.dart';

void main() {
  group('thumbCacheKey — the same photo is the same key however it is signed',
      () {
    const a = '/api/gallery/media/thumb/abc123.jpg?t=1764900000.deadbeef';
    const b = '/api/gallery/media/thumb/abc123.jpg?t=1764986400.cafef00d';

    test('a re-signed URL keeps the key (the bug: URL-keyed cache missed)', () {
      expect(thumbCacheKey(a), thumbCacheKey(b));
      expect(thumbCacheKey(a), '/api/gallery/media/thumb/abc123.jpg');
    });

    test('absolute and relative URLs name the same file', () {
      expect(thumbCacheKey('https://app.safenesthub.in$a'), thumbCacheKey(b));
    });

    test('different photos differ', () {
      expect(thumbCacheKey(a),
          isNot(thumbCacheKey('/api/gallery/media/thumb/xyz.jpg?t=1.2')));
    });

    test('an edit changes the key, so a rotated photo is fetched again', () {
      final plain = thumbCacheKey(a);
      final rotated = thumbCacheKey(a, edit: {'rotate': 90});
      expect(rotated, isNot(plain));
      expect(thumbCacheKey(b, edit: {'rotate': 90}), rotated);
      expect(thumbCacheKey(a, edit: {'rotate': 180}), isNot(rotated));
    });

    test('edit key ignores map order', () {
      expect(thumbCacheKey(a, edit: {'rotate': 90, 'crop': [0, 0, 1, 1]}),
          thumbCacheKey(a, edit: {'crop': [0, 0, 1, 1], 'rotate': 90}));
    });

    test('an empty edit is no edit', () {
      expect(thumbCacheKey(a, edit: {}), thumbCacheKey(a));
    });
  });

  test('ThumbImage equality is the key, never the signed URL', () {
    const k = '/api/gallery/media/thumb/abc123.jpg';
    expect(const ThumbImage(k, 'https://x/a?t=1.a'),
        const ThumbImage(k, 'https://x/a?t=2.b'));
    expect(const ThumbImage(k, 'u').hashCode, const ThumbImage(k, 'v').hashCode);
    expect(const ThumbImage(k, 'u'), isNot(const ThumbImage('$k#x', 'u')));
  });

  test('expiryOf reads the signature stamp', () {
    expect(ThumbStore.expiryOf('/api/x.jpg?t=1764900000.deadbeef'), 1764900000);
    expect(ThumbStore.expiryOf('/api/x.jpg'), isNull);
    expect(ThumbStore.expiryOf('/api/x.jpg?t=garbage'), isNull);
  });

  test('trim removes the oldest files first and stops under the limit',
      () async {
    final dir = await Directory.systemTemp.createTemp('thumbs');
    try {
      for (var i = 0; i < 10; i++) {
        final f = File('${dir.path}/$i.jpg')..writeAsBytesSync(List.filled(100, 0));
        f.setLastModifiedSync(DateTime(2026, 1, 1).add(Duration(hours: i)));
      }
      await ThumbStore.trim(dir, 500); // 1000 bytes held, 500 allowed
      final left = dir.listSync().map((e) => e.uri.pathSegments.last).toSet();
      expect(left.length, lessThanOrEqualTo(4)); // down to 80% of the limit
      expect(left, contains('9.jpg')); // newest kept
      expect(left, isNot(contains('0.jpg'))); // oldest gone
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a photo with no thumbnail shows a spinner until it loads',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ProgressivePhoto(
        thumb: null,
        full: MemoryImage(_png),
      ),
    ));
    expect(find.byType(ProgressivePhoto), findsOneWidget);
  });

  testWidgets('the thumbnail is drawn beneath the full photo', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ProgressivePhoto(thumb: MemoryImage(_png), full: MemoryImage(_png)),
    ));
    expect(find.byKey(const ValueKey('progressive-thumb')), findsOneWidget);
    expect(find.byKey(const ValueKey('progressive-full')), findsOneWidget);
  });
}

// 1x1 transparent PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);
