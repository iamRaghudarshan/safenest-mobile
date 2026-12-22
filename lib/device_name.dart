/// What this phone calls itself to the computer.
///
/// The computer's Signed-in devices list (backend signins.py) names each
/// device from the User-Agent its requests carry. Dart's default,
/// "Dart/3.x (dart:io)", says nothing, so every phone looked the same; from
/// 2.0.15 the app sends "SafeNest/2.0.15 (Android 14; Pixel 7)", which the
/// list shows as "Pixel 7 · Android 14 · App 2.0.15".
///
/// Read once at launch. It goes nowhere but the person's own SafeNest.
library;

import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api.dart';

class DeviceName {
  DeviceName._();

  /// "Pixel 7", "iPhone 13", or empty before [init] or where it could not be
  /// read. Also the label sent when pairing by QR code.
  static String model = '';

  static Future<void>? _loading;

  /// Reads the model and the app version and sets [Api.userAgent].
  ///
  /// Safe to call more than once, and never throws or hangs launch: a phone
  /// that cannot name itself must still work, and the server then falls back
  /// to the label sent when the phone was paired.
  static Future<void> init() => _loading ??= _load()
      .timeout(const Duration(seconds: 3))
      .catchError((Object e) => debugPrint('[device] could not name this phone: $e'));

  static Future<void> _load() async {
    final version = (await PackageInfo.fromPlatform()).version;
    final info = DeviceInfoPlugin();
    var system = '';
    var name = '';
    if (Platform.isAndroid) {
      final a = await info.androidInfo;
      system = 'Android ${a.version.release}';
      name = androidModel(name: a.name, manufacturer: a.manufacturer, model: a.model);
    } else if (Platform.isIOS) {
      final i = await info.iosInfo;
      system = '${i.systemName} ${i.systemVersion}';
      name = cleanLabel(i.modelName, 60);
      if (name.isEmpty) name = cleanLabel(i.model, 60);
    }
    model = name;
    Api.userAgent = userAgentFor(version: version, system: system, model: name);
  }
}

/// Printable ASCII, single-spaced, cut to [limit], without the brackets and
/// semicolon that separate the parts of the User-Agent.
///
/// ASCII because a header value is sent as bytes: a curly apostrophe in
/// "Raghu’s phone" or a name in another script has no safe encoding there,
/// and a bad header fails the request, not just the label.
@visibleForTesting
String cleanLabel(String text, int limit) {
  final b = StringBuffer();
  for (final r in text.replaceAll('’', "'").runes) {
    final keep = r >= 0x20 && r < 0x7f && r != 0x28 && r != 0x29 && r != 0x3b;
    b.write(keep ? String.fromCharCode(r) : ' ');
  }
  final one = b.toString().split(' ').where((w) => w.isNotEmpty).join(' ');
  return one.length > limit ? one.substring(0, limit).trimRight() : one;
}

/// An Android phone's name as its owner knows it.
///
/// The device name from Settings ("Redmi Note 10 Pro", or what the owner
/// renamed it to) first, because the build model is often a code nobody
/// recognises ("M2101K6I"). Then the maker and model, without saying the
/// maker twice ("OnePlus OnePlus 9").
@visibleForTesting
String androidModel({required String name, required String manufacturer, required String model}) {
  final own = cleanLabel(name, 60);
  if (own.isNotEmpty) return own;
  final m = cleanLabel(model, 60);
  final maker = cleanLabel(manufacturer, 30);
  if (maker.isEmpty || m.toLowerCase().startsWith(maker.toLowerCase())) return m;
  final brand = maker[0].toUpperCase() + maker.substring(1);
  return m.isEmpty ? brand : '$brand $m';
}

/// "SafeNest/2.0.15 (Android 14; Pixel 7)", the shape signins.py reads.
///
/// Empty when any part is missing, so Dart's default agent goes instead and
/// the server names the phone from its pairing label.
@visibleForTesting
String userAgentFor({required String version, required String system, required String model}) {
  var v = version.replaceAll(RegExp(r'[^0-9A-Za-z.+_-]'), '');
  if (v.length > 24) v = v.substring(0, 24);
  final s = cleanLabel(system, 40);
  final m = cleanLabel(model, 80);
  if (v.isEmpty || s.isEmpty || m.isEmpty) return '';
  return 'SafeNest/$v ($s; $m)';
}
