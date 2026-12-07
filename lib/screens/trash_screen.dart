/// The Media bin — where a deleted photo actually goes.
///
/// WHY THIS HAD TO EXIST BEFORE MULTI-SELECT DELETE DID
/// `DELETE /api/gallery/{id}` is a SOFT delete: it sets is_trashed and the photo
/// stays. The endpoints to see, restore and permanently remove those have been
/// there since the beginning and the phone reached none of them — so a photo
/// deleted from the phone went somewhere the phone could not look, and the
/// confirmation's promise that you can put it back was true of the product and
/// false of the app you were holding.
///
/// Selecting a whole day of holiday photos and deleting them by accident is
/// exactly the mistake a grid with multi-select invites. This is the undo.
///
/// THE SHARED BIN, since 5 Dec 2026 — the web's `BinView` (Gallery.tsx's
/// TrashView) through the kit's [SnBinView]: a slate banner with Restore all
/// and Empty bin, the 30-day note, then the photos as a grid, each with its
/// own Restore and Delete forever. Deleting forever, or emptying, asks first
/// in the small dialog that says exactly what will go.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api.dart';
import '../dates.dart';
import '../session.dart';
import '../widgets/photo_tile.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_bin.dart';
import 'gallery_screen.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key, this.initialPhotos});

  /// For tests — lay the screen out without a server.
  final List<Photo>? initialPhotos;

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  List<Photo>? _photos;

  /// When each photo was binned, where the server says (`trashed_at`).
  final Map<int, DateTime> _binnedAt = {};

  @override
  void initState() {
    super.initState();
    if (widget.initialPhotos != null) {
      _photos = widget.initialPhotos!;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.read<Session>().api.get('/api/gallery/trash');
      final raw = d is Map ? (d['items'] as List? ?? const []) : const [];
      if (!mounted) return;
      final photos = <Photo>[];
      _binnedAt.clear();
      for (final e in raw) {
        final m = Map<String, dynamic>.from(e as Map);
        final p = Photo.fromJson(m);
        photos.add(p);
        final at = DateTime.tryParse('${m['trashed_at'] ?? ''}');
        if (at != null) _binnedAt[p.id] = at;
      }
      setState(() => _photos = photos);
    } on ApiError catch (e) {
      if (!mounted) return;
      // Said, and the bin shows as empty-but-unknown rather than spinning
      // for ever: a pull retries.
      setState(() => _photos ??= const []);
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _drop(Iterable<int> ids) {
    final gone = ids.toSet();
    setState(() => _photos = [
          for (final p in _photos ?? const <Photo>[])
            if (!gone.contains(p.id)) p,
        ]);
  }

  Future<void> _restore(int id) async {
    await context.read<Session>().api.post('/api/gallery/$id/restore');
    _drop([id]);
    _say('Restored 1 photo');
  }

  Future<void> _deleteForever(int id) async {
    await context.read<Session>().api.delete('/api/gallery/$id/permanent');
    _drop([id]);
  }

  /// Four at a time, the same pacing the backup uses — a few thousand
  /// requests at once would be refused, and one at a time is a long wait.
  Future<void> _restoreAll() async {
    final api = context.read<Session>().api;
    final ids = [for (final p in _photos ?? const <Photo>[]) p.id];
    for (var i = 0; i < ids.length; i += 4) {
      final batch = ids.skip(i).take(4).toList();
      await Future.wait(batch.map((id) => api.post('/api/gallery/$id/restore')));
      if (mounted) _drop(batch);
    }
    _say('Restored ${ids.length} ${ids.length == 1 ? 'photo' : 'photos'}');
  }

  /// One call — /api/gallery/trash/empty exists for it, and photo by photo
  /// over a few thousand would be slow and a worse thing to interrupt.
  Future<void> _empty() async {
    await context.read<Session>().api.post('/api/gallery/trash/empty');
    if (!mounted) return;
    setState(() => _photos = const []);
    _say('Bin emptied');
  }

  void _say(String s) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(s)));
  }

  @override
  Widget build(BuildContext context) {
    final photos = _photos;
    return Scaffold(
      body: SnBandSafeArea(
        colours: SnBannerColours.bin,
        bottom: false,
        child: SnBinView<int>(
          bleed: true,
          title: 'Bin',
          noun: 'photo',
          layout: SnBinLayout.grid,
          onBack: () => Navigator.of(context).maybePop(),
          onRefresh: widget.initialPhotos == null ? _load : null,
          items: photos == null
              ? null
              : [
                  for (final p in photos)
                    SnBinItem<int>(
                      id: p.id,
                      title: p.isVideo ? 'Video' : 'Photo',
                      subtitle: p.takenAt == null ? null : fmtDate(p.takenAt),
                      deletedAt: _binnedAt[p.id],
                      // The grid's own tile: the saved thumbnail, and the
                      // video mark, so a clip is recognisable as one here too.
                      thumb: PhotoTile(photo: p),
                    ),
                ],
          onRestore: _restore,
          onDeleteForever: _deleteForever,
          onRestoreAll: _restoreAll,
          onEmpty: _empty,
        ),
      ),
    );
  }
}
