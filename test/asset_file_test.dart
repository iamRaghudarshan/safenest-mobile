import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/asset_file.dart';

void main() {
  group('explainUnreadable — iCloud only when iOS says so', () {
    test('a video that IS on the phone is never blamed on iCloud', () {
      // The case that failed ten backups: iCloud off, file on the phone,
      // every route returning nothing.
      final r = explainUnreadable(
          isVideo: true,
          locallyAvailable: true,
          errors: ['origin: nothing returned', 'rendered: nothing returned']);
      expect(r.toLowerCase(), isNot(contains('downloaded')));
      expect(r, contains('not in iCloud'));
      expect(r, contains('Skip'));
    });

    test('an entry with no original file says it is damaged', () {
      final r = explainUnreadable(
          isVideo: true,
          locallyAvailable: null,
          errors: [
            'origin: PlatformException(Asset X does not have available '
                'resources.)'
          ]);
      expect(r, contains('no original file'));
      expect(r, contains('video'));
    });

    test('iCloud is named only when the original is not local', () {
      final r = explainUnreadable(
          isVideo: false,
          locallyAvailable: false,
          errors: ['origin+net: nothing returned']);
      expect(r, contains('iCloud'));
      expect(r, contains('could not be downloaded'));
    });

    test('a full phone is named as such', () {
      final r = explainUnreadable(
          isVideo: true,
          locallyAvailable: true,
          errors: ['rendered: No space left on device']);
      expect(r, contains('space'));
    });
  });
}
