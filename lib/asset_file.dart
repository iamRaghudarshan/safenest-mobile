/// Getting the real file behind a photo or video in the phone's library, by
/// every route the platform offers, and saying WHY when none of them works.
///
/// WHY THIS EXISTS. One video on the owner's iPhone failed every backup from
/// 16 October to 2 December — ten runs — and every time the app said it
/// "could not be downloaded from iCloud". iCloud was off on that phone. The
/// sentence was a guess: it was printed whenever the file came back null,
/// and the platform's actual error was caught and thrown away, so the
/// computer's log held ten copies of a wrong reason and nothing true.
///
/// Two things changed:
///
///  * More routes. The original file (`originFile`), then the same with
///    network access, then a RENDERED copy, then a rendered MP4. The rendered
///    routes go through AVFoundation instead of the raw resource, which is
///    what makes slow-motion, edited and some imported videos come out when
///    the original resource will not.
///  * The reason is measured, not assumed. Every route's error is kept, and
///    iCloud is only blamed when iOS itself says the original is not on the
///    phone (`isLocallyAvailable`). A video that IS on the phone and still
///    cannot be read gets a different sentence, and the raw errors go to the
///    computer's log so the next question is answered without asking.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

/// The outcome of [obtainAssetFile]: a file, or a sentence for a person plus
/// the platform's own errors for the log.
class AssetFileResult {
  const AssetFileResult(this.file, {this.reason = '', this.detail = ''});
  final File? file;

  /// What to show. Empty when [file] is set.
  final String reason;

  /// What each route said, for the computer's log. Never shown as-is.
  final String detail;
}

/// Which sentence fits, from what the routes reported. Pure, so it is tested.
///
/// [locallyAvailable] is iOS's own answer to "is the original on this phone";
/// null when it could not be asked.
@visibleForTesting
String explainUnreadable({
  required bool isVideo,
  required bool? locallyAvailable,
  required List<String> errors,
}) {
  final what = isVideo ? 'video' : 'photo';
  final all = errors.join(' | ').toLowerCase();
  if (all.contains('does not have available resources') ||
      all.contains('does not have a') ||
      all.contains('is not found')) {
    return 'the iPhone has no original file for this $what — its entry in '
        'Photos is damaged or was never fully saved. Open it in the Photos '
        'app: if it does not play there either, delete it or tap Skip.';
  }
  if (locallyAvailable == false) {
    return 'its original is in iCloud, not on this phone, and it could not '
        'be downloaded. Check the phone has signal, then try again.';
  }
  if (all.contains('no space') || all.contains('disk') ||
      all.contains('storage')) {
    return 'the phone ran out of space while preparing this $what. Free some '
        'space, then try again.';
  }
  return 'the iPhone would not hand this $what to the app (it is on the '
      'phone, not in iCloud). Open it once in the Photos app and try again; '
      'if it keeps failing, tap Skip.';
}

Future<File?> _existing(Future<File?> f) async {
  final x = await f;
  if (x == null) return null;
  if (!await x.exists()) return null;
  if (await x.length() <= 0) return null;
  return x;
}

/// The file for [asset], trying each route in turn. [progress] is told about
/// a download from iCloud, when one happens.
Future<AssetFileResult> obtainAssetFile(AssetEntity asset,
    {PMProgressHandler? progress}) async {
  final errors = <String>[];
  final isVideo = asset.type == AssetType.video;
  final apple = Platform.isIOS || Platform.isMacOS;

  Future<File?> attempt(String name, Future<File?> Function() get) async {
    try {
      final f = await _existing(get());
      if (f == null) errors.add('$name: nothing returned');
      return f;
    } catch (e) {
      errors.add('$name: $e');
      return null;
    }
  }

  // 1. The original, as it sits on the phone. Fast, and right nearly always.
  var f = await attempt('origin', () => asset.originFile);
  if (f != null) return AssetFileResult(f);
  if (!apple) {
    return AssetFileResult(null,
        reason: 'could not be read from this phone.',
        detail: errors.join(' | '));
  }

  // 2. The original again, this time allowed to fetch it from iCloud.
  f = await attempt('origin+net',
      () => asset.loadFile(isOrigin: true, progressHandler: progress));
  if (f != null) return AssetFileResult(f);

  // 3. A rendered copy, built by AVFoundation from whatever the library has.
  //    Slow-motion and edited videos often only come out this way.
  f = await attempt('rendered',
      () => asset.loadFile(isOrigin: false, progressHandler: progress));
  if (f != null) return AssetFileResult(f);

  if (isVideo) {
    // 4. Rendered as MP4 — a different exporter preset, and the last route.
    f = await attempt(
        'rendered-mp4',
        () => asset.loadFile(
            isOrigin: false,
            progressHandler: progress,
            darwinFileType: PMDarwinAVFileType.mp4));
    if (f != null) return AssetFileResult(f);
  }

  bool? local;
  try {
    local = await asset.isLocallyAvailable(isOrigin: true);
  } catch (e) {
    errors.add('isLocallyAvailable: $e');
  }
  final facts = 'local=$local subtype=${asset.subtype} '
      'dur=${asset.duration}s ${asset.width}x${asset.height}';
  return AssetFileResult(null,
      reason: explainUnreadable(
          isVideo: isVideo, locallyAvailable: local, errors: errors),
      detail: '$facts | ${errors.join(' | ')}');
}
