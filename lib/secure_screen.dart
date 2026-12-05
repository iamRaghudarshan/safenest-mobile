/// Keeping secrets out of screenshots, screen recordings and the Recents
/// thumbnail while a screen that shows them is open.
///
/// Android only: FLAG_SECURE on the activity window, set by MainActivity over
/// the `safenest/secure_screen` channel. iOS has no equivalent switch, and a
/// missing channel (iOS, tests, web) is simply a no-op — this must never be the
/// reason a screen fails to open.
///
/// Counted rather than toggled, so a secret screen pushed over another one
/// (the vault opened from a search result, say) does not lift the flag when
/// the inner one closes.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SecureScreen {
  SecureScreen._();

  static const _channel = MethodChannel('safenest/secure_screen');
  static int _holds = 0;

  static Future<void> acquire() async {
    _holds++;
    if (_holds == 1) await _set(true);
  }

  static Future<void> release() async {
    if (_holds == 0) return;
    _holds--;
    if (_holds == 0) await _set(false);
  }

  static Future<void> _set(bool on) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('set', on);
    } on MissingPluginException {
      // Not wired on this build; nothing to do.
    } on PlatformException catch (e) {
      debugPrint('[secure_screen] could not set FLAG_SECURE: ${e.message}');
    }
  }
}
