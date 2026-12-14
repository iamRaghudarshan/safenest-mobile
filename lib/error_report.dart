/// What happens when something goes wrong that no screen planned for.
///
/// Before this the app had no app-wide handling at all. An exception while a
/// screen was being drawn showed Flutter's grey (release) or red (debug) box
/// in its place, and an error nothing awaited simply vanished — the button
/// looked dead and nobody, including the person fixing it, ever learned why.
///
/// Now:
///  - every uncaught error is sent to the computer's errors.log
///    (/api/system/client-error), the same file the web app and the server
///    write, so a phone fault is read in one place with the rest;
///  - a widget that fails to build shows a plain "This part could not be
///    shown" card instead of the grey box (see [friendlyErrorWidget]).
///
/// Reporting is bounded and can never throw: the same message is sent at most
/// once a minute, and no more than 15 per launch.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

class ErrorReport {
  ErrorReport._();

  /// The computer this phone is signed in to, as the most recent [Api] knows
  /// it. Null before sign-in, when there is nowhere to send a report.
  static String? Function()? baseUrl;

  static final Map<String, DateTime> _sent = {};
  static int _budget = 15;
  static String? _version;

  /// Send one error to the computer. Never throws.
  static Future<void> send(String where, Object error, [StackTrace? stack]) async {
    try {
      final base = baseUrl?.call();
      if (base == null || base.isEmpty) return;
      final message = '${error.runtimeType}: $error';
      final key = '$where|$message';
      final now = DateTime.now();
      final last = _sent[key];
      if (_budget <= 0 || (last != null && now.difference(last).inSeconds < 60)) return;
      _sent[key] = now;
      _budget--;
      _version ??= await PackageInfo.fromPlatform()
          .then((p) => '${p.version} (${p.buildNumber})')
          .catchError((_) => '');
      await http
          .post(
            Uri.parse('${base.replaceAll(RegExp(r'/+$'), '')}/api/system/client-error'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode([
              {
                'source': 'phone',
                'where': where,
                'message': message.length > 400 ? message.substring(0, 400) : message,
                'stack': (stack?.toString() ?? '').split('\n').take(25).join('\n'),
                'version': _version,
                'agent': '${defaultTargetPlatform.name} ${kReleaseMode ? 'release' : 'debug'}',
              }
            ]),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      // A report that fails is dropped: it must never become an error itself.
    }
  }

  /// Hook every error the app did not catch. Called once, from main().
  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      send('flutter ${details.library ?? ''}'.trim(), details.exception, details.stack);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      send('uncaught', error, stack);
      // Handled: the app carries on rather than being torn down.
      return true;
    };
    ErrorWidget.builder = friendlyErrorWidget;
  }
}

/// In place of Flutter's grey box: one calm card, in the space the broken
/// widget would have taken. The detail is shown in debug builds only.
Widget friendlyErrorWidget(FlutterErrorDetails details) {
  return Material(
    type: MaterialType.transparency,
    child: Center(
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.all(14),
        constraints: const BoxConstraints(maxWidth: 360),
        decoration: BoxDecoration(
          color: const Color(0x1FC2417A),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline_rounded, color: Color(0xFFC2417A)),
          const SizedBox(height: 6),
          const Text('This part could not be shown',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF2A2F3A))),
          const SizedBox(height: 4),
          Text(
            kReleaseMode
                ? 'Nothing you saved is lost. Go back and open it again. '
                    'The problem has been sent to your computer.'
                : details.exceptionAsString(),
            textAlign: TextAlign.center,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF5B6478)),
          ),
        ]),
      ),
    ),
  );
}
