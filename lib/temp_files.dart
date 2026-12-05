/// Where decrypted copies of the owner's files go on their way to another app.
///
/// Opening a document or sharing a photo means writing its bytes to a file the
/// viewer or share sheet can read. Those copies are the owner's records in the
/// clear, outside the server, and the OS cache directory is cleared only "when
/// space is needed" — which on a phone with room to spare is never. A tax
/// return opened once could sit there for years.
///
/// They cannot be deleted the moment the other app returns (it may still be
/// reading, and some targets copy lazily), so they go in two folders of their
/// own and are swept: anything over a day old at launch, and everything at
/// sign-out, since the next person on the phone must not inherit them.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

const _folders = ['open', 'share'];

/// The folder for one purpose ('open' or 'share'), created if needed.
Future<Directory> privateTempDir(String name) async {
  assert(_folders.contains(name), 'sweepPrivateTemp would never clear $name');
  final dir = Directory('${(await getTemporaryDirectory()).path}/$name');
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

/// Delete copies older than [olderThan] — or all of them when it is null.
/// Never throws: a sweep that fails must not stop the app starting.
Future<void> sweepPrivateTemp({Duration? olderThan}) async {
  try {
    final root = (await getTemporaryDirectory()).path;
    final cutoff = olderThan == null ? null : DateTime.now().subtract(olderThan);
    for (final name in _folders) {
      final dir = Directory('$root/$name');
      if (!await dir.exists()) continue;
      await for (final e in dir.list(followLinks: false)) {
        try {
          if (cutoff != null && (await e.stat()).modified.isAfter(cutoff)) {
            continue;
          }
          await e.delete(recursive: true);
        } catch (_) {
          // One file in use is not a reason to leave the rest.
        }
      }
    }
  } catch (e) {
    debugPrint('[temp] sweep skipped: $e');
  }
}
