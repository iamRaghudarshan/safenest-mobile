// The Android build file, checked as content.
//
// WHY A TEST READS A GRADLE FILE. `flutter build apk` on this machine rewrites
// `minSdk = 23` to `minSdk = flutter.minSdkVersion` every single time, and
// Flutter's own default is 24. So every local build silently raises the
// minimum Android version by one and drops the Android 6 phones the file says
// in its own comment are deliberately supported.
//
// It is silent, it is in a file nobody re-reads, and it reaches the user as
// "some people can no longer install the update" with nothing in the release
// to connect it to anything. It was committed once already and caught by
// accident.
//
// Tests gate the release workflow, so this is the one place that can stop it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final gradle = File('android/app/build.gradle.kts');

  test('the build file is where it is expected', () {
    expect(gradle.existsSync(), isTrue,
        reason: 'android/app/build.gradle.kts has moved — fix this test, '
            'because what it guards still matters');
  });

  test('minSdk is pinned to 23, not left to Flutter', () {
    final src = gradle.readAsStringSync();

    expect(src, contains('minSdk = 23'),
        reason: 'minSdk is not pinned to 23. A local `flutter build` rewrites '
            'it to flutter.minSdkVersion, which is 24 — one higher — and that '
            'drops every Android 6 phone from the next update without saying '
            'so anywhere. Put it back.');

    expect(src, isNot(contains('minSdk = flutter.minSdkVersion')),
        reason: 'the rewrite has happened again: `git checkout '
            'android/app/build.gradle.kts` before tagging');
  });

  test('core library desugaring stays on', () {
    // It is what supplies java.time to the phones minSdk 23 lets in, and the
    // build fails somewhere unrelated-looking without it — at
    // checkReleaseAarMetadata, naming the setting but not where it goes. It
    // travels with the line above, so it is checked beside it.
    expect(File('android/app/build.gradle.kts').readAsStringSync(),
        contains('isCoreLibraryDesugaringEnabled = true'));
  });

  group('the manifest, which is the other file nobody re-reads', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml');

    test('it is where it is expected', () {
      expect(manifest.existsSync(), isTrue);
    });

    test('a scheduled notification has a receiver to be delivered to', () {
      // flutter_local_notifications does NOT declare this in its own manifest —
      // it asks the host app to, and nothing here had. AlarmManager was setting
      // alarms against a component that did not exist.
      //
      // Confirmed by unzipping the built APK and reading the merged manifest,
      // which is the only way to be sure: a plugin can contribute a receiver
      // and this one does not.
      expect(manifest.readAsStringSync(),
          contains('ScheduledNotificationReceiver'),
          reason: 'without it, every scheduled reminder is set and never shown');
    });

    test('the queue is put back after a reboot or an update', () {
      final src = manifest.readAsStringSync();
      expect(src, contains('ScheduledNotificationBootReceiver'));
      expect(src, contains('android.intent.action.BOOT_COMPLETED'));
      // AN UPDATE CLEARS THE QUEUE TOO. Without this action every release
      // silently drops every pending reminder on every phone, which is the
      // worst possible time for it to happen — nobody connects a missing
      // reminder to the update they installed last week.
      expect(src, contains('android.intent.action.MY_PACKAGE_REPLACED'));
    });

    test('the permission the boot receiver needs is declared', () {
      expect(File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
          contains('android.permission.RECEIVE_BOOT_COMPLETED'));
    });

    test('Auto Backup keeps the token, the database and files on the phone',
        () {
      // allowBackup defaults to true. Without rules, Google's backup takes the
      // secure-storage file (useless off this phone and a crash on restore)
      // and offline.db, whose Life Memory text and Track Me fixes are plain
      // columns. Both rule files are needed: Android picks one by version.
      final src = manifest.readAsStringSync();
      expect(src, contains('android:fullBackupContent="@xml/backup_rules"'));
      expect(src,
          contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
      for (final f in [
        'android/app/src/main/res/xml/backup_rules.xml',
        'android/app/src/main/res/xml/data_extraction_rules.xml',
      ]) {
        final rules = File(f).readAsStringSync();
        expect(rules, contains('path="FlutterSecureStorage.xml"'), reason: f);
        expect(rules, contains('domain="database"'), reason: f);
      }
    });

    test('the app lock can raise a biometric prompt', () {
      // local_auth needs a FragmentActivity host and the USE_BIOMETRIC
      // permission, and its prompt crashes on Android 8 and below unless the
      // activity theme is AppCompat. All three, or fingerprint unlock fails
      // only on some phones.
      expect(manifest.readAsStringSync(),
          contains('android.permission.USE_BIOMETRIC'));
      final activity = File('android/app/src/main/kotlin/online/raghudarshan/'
              'safenest/MainActivity.kt')
          .readAsStringSync();
      expect(activity, contains(': FlutterFragmentActivity()'));
      expect(activity, contains('safenest/secure_screen'),
          reason: 'the FLAG_SECURE channel must survive the base-class change');
      for (final f in [
        'android/app/src/main/res/values/styles.xml',
        'android/app/src/main/res/values-night/styles.xml',
      ]) {
        final styles = File(f).readAsStringSync();
        expect(RegExp(r'parent="Theme\.AppCompat').allMatches(styles).length, 2,
            reason: f);
      }
      expect(gradle.readAsStringSync(), contains('androidx.appcompat:appcompat'));
    });

    test('cleartext is permitted only to loopback, the emulator and .local',
        () {
      final src = File('android/app/src/main/res/xml/network_security_config.xml')
          .readAsStringSync();
      expect(src, contains('<base-config cleartextTrafficPermitted="false" />'));
      final domains = RegExp(r'<domain includeSubdomains="(\w+)">([^<]+)</domain>')
          .allMatches(src)
          .map((m) => '${m[2]}:${m[1]}')
          .toSet();
      expect(domains, {
        'localhost:false',
        '127.0.0.1:false',
        '10.0.2.2:false',
        'local:true',
      });
    });

    test('the main activity is the only exported component', () {
      // A receiver or service exported by accident is reachable by any app on
      // the phone. The launcher activity has to be exported; nothing else here
      // should be.
      final src = manifest.readAsStringSync();
      expect(RegExp(r'android:exported="true"').allMatches(src).length, 1);
      expect(src, isNot(contains('android:debuggable="true"')));
      expect(src, isNot(contains('usesCleartextTraffic="true"')));
    });
  });
}
