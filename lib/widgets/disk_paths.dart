/// Where things are on the owner's computer, with Copy.
///
/// Asked for (15 Dec 2026) so files can be copied straight off the computer
/// SafeNest runs on. On that disk a file has a coded name and there are no
/// folders, which the sheet says plainly: "Download all" is how to get the
/// real names and folders.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';

/// The two folders that hold every file and every photo. [onDownloadAll]
/// adds the zip as the first choice.
Future<void> showDiskPaths(BuildContext context, Api api, {VoidCallback? onDownloadAll, String what = 'files'}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) => FutureBuilder<dynamic>(
      future: api.get('/api/documents/disk-path'),
      builder: (ctx, snap) {
        final soft = Theme.of(ctx).colorScheme.onSurfaceVariant;
        final p = snap.data is Map ? snap.data as Map : null;
        Widget row(String label, String path) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: path));
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Path copied')));
                      }
                    },
                    child: const Text('Copy path'),
                  ),
                ]),
                SelectableText(path, style: const TextStyle(fontSize: 12, fontFamily: 'monospace', height: 1.35)),
              ]),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (onDownloadAll != null) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.download_rounded),
                  title: const Text('Download all as zip', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Every $what, real names kept'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onDownloadAll();
                  },
                ),
                const Divider(height: 18),
              ],
              Text('ON YOUR COMPUTER',
                  style: TextStyle(fontSize: 11, letterSpacing: .6, fontWeight: FontWeight.w700, color: soft)),
              const SizedBox(height: 8),
              if (snap.hasError)
                Text(snap.error is ApiError ? (snap.error as ApiError).message : 'Could not ask your computer',
                    style: TextStyle(color: soft))
              else if (p == null)
                const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
              else ...[
                row('Files', '${p['files']}'),
                row('Photos and videos', '${p['photos']}'),
                Text('Names there are codes, with no folders. For real names, use Download all.',
                    style: TextStyle(fontSize: 12, color: soft, height: 1.4)),
              ],
            ]),
          ),
        );
      },
    ),
  );
}

/// One file's place on the computer, copied, with the path shown so it can
/// be checked. [url] is the item's `/disk-path` route.
Future<void> copyDiskPath(BuildContext context, Api api, String url) async {
  final bar = ScaffoldMessenger.of(context);
  try {
    final r = await api.get(url);
    final path = r is Map ? '${r['path'] ?? ''}' : '';
    if (path.isEmpty) throw ApiError(0, 'Your computer did not say where it is');
    await Clipboard.setData(ClipboardData(text: path));
    bar
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('Copied: $path${r['exists'] == false ? '\n(not on the disk)' : ''}'),
      ));
  } on ApiError catch (e) {
    bar
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(e.status == 404 ? 'Update SafeNest on your computer to see where files are' : e.message)));
  }
}
