/// The photos and videos ON THIS PHONE, each marked with where it stands.
///
/// Google Photos puts a small cloud on every picture that is backed up and a
/// different mark on what is not; without it, "is this one safe?" can only be
/// answered by finding the same photo on the computer. The marks here come
/// from the backup ledger and the reasons kept from the last run, so nothing
/// is uploaded or opened just to draw them.
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../backup.dart';
import '../theme.dart';
import '../widgets/local_media_preview.dart';

const _kOk = Color(0xFF15803D);

class PhonePhotosScreen extends StatefulWidget {
  const PhonePhotosScreen({
    super.key,
    required this.service,
    this.notBackedUpOnly = false,
  });

  final BackupService service;

  /// Open on the "Not backed up" filter rather than everything.
  final bool notBackedUpOnly;

  static Future<void> open(BuildContext context, BackupService service,
          {bool notBackedUpOnly = false}) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PhonePhotosScreen(
            service: service, notBackedUpOnly: notBackedUpOnly),
      ));

  @override
  State<PhonePhotosScreen> createState() => _PhonePhotosScreenState();
}

/// What each mark means, in the words the screen uses.
String stateLabel(AssetBackupState s) => switch (s) {
      AssetBackupState.backedUp => 'Backed up',
      AssetBackupState.waiting => 'Waiting for the next backup',
      AssetBackupState.problem => 'Could not be sent',
      AssetBackupState.deletedOnComputer => 'Deleted on your computer',
      AssetBackupState.skipped => 'Not backed up (you chose to skip it)',
    };

IconData stateIcon(AssetBackupState s) => switch (s) {
      AssetBackupState.backedUp => Icons.cloud_done,
      AssetBackupState.waiting => Icons.cloud_upload_outlined,
      AssetBackupState.problem => Icons.error,
      AssetBackupState.deletedOnComputer => Icons.delete_outline,
      AssetBackupState.skipped => Icons.cloud_off_outlined,
    };

Color stateColour(AssetBackupState s) => switch (s) {
      AssetBackupState.backedUp => _kOk,
      AssetBackupState.waiting => const Color(0xFF64748B),
      AssetBackupState.problem => kDanger,
      AssetBackupState.deletedOnComputer => kDanger,
      AssetBackupState.skipped => const Color(0xFF94A3B8),
    };

class _PhonePhotosScreenState extends State<PhonePhotosScreen> {
  late bool _pending = widget.notBackedUpOnly;

  // "All": the library, a page at a time.
  AssetPathEntity? _all;
  int _count = 0;
  final List<AssetEntity> _assets = [];
  bool _loading = false;

  // Shared by both views.
  final Map<String, AssetBackupState> _states = {};

  BackupService get _s => widget.service;

  @override
  void initState() {
    super.initState();
    _s.addListener(_changed);
    if (_s.tally == null) _s.refreshTally();
    _openLibrary();
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    // States can move under us (a send-again finishing); re-read what is shown.
    final ids = [..._states.keys];
    _states.clear();
    setState(() {});
    if (ids.isNotEmpty) _loadStates(ids);
  }

  Future<void> _openLibrary() async {
    try {
      final albums = await PhotoManager.getAssetPathList(
          onlyAll: true, type: RequestType.common);
      if (albums.isEmpty) return;
      _all = albums.first;
      _count = await _all!.assetCountAsync;
      await _more();
    } catch (_) {
      if (mounted) setState(() {});
    }
  }

  Future<void> _more() async {
    final all = _all;
    if (all == null || _loading || _assets.length >= _count) return;
    _loading = true;
    try {
      final start = _assets.length;
      final page =
          await all.getAssetListRange(start: start, end: start + 120);
      _assets.addAll(page);
      await _loadStates([for (final a in page) a.id]);
    } finally {
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _loadStates(List<String> ids) async {
    final got = await _s.statesFor(ids);
    if (!mounted) return;
    setState(() => _states.addAll(got));
  }

  Future<void> _details(String id, AssetEntity? asset) async {
    final state = _states[id] ?? AssetBackupState.waiting;
    final why = _s.problemFor(id);
    final iCloud = why.contains('iCloud');
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        Widget action(String label, VoidCallback onTap, {bool primary = false}) =>
            Expanded(
              child: primary
                  ? FilledButton(onPressed: onTap, child: Text(label))
                  : OutlinedButton(onPressed: onTap, child: Text(label)),
            );
        void close() => Navigator.of(ctx).pop();
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(stateIcon(state), color: stateColour(state), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(stateLabel(state),
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800)),
                  ),
                ]),
                if (asset?.title != null && asset!.title!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(asset.title!,
                      style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant)),
                ],
                if (state == AssetBackupState.problem && why.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Why: ${why[0].toUpperCase()}${why.substring(1)}',
                      style: const TextStyle(fontSize: 13, height: 1.4)),
                ],
                if (iCloud && state == AssetBackupState.problem) ...[
                  const SizedBox(height: 8),
                  Text(
                    'The full copy is in iCloud. Open it once in the Photos '
                    'app (play the video to the end) so it downloads to the '
                    'phone, then tap Back up now. The backup also tries again '
                    'by itself on Wi-Fi.',
                    style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
                if (state == AssetBackupState.deletedOnComputer) ...[
                  const SizedBox(height: 8),
                  Text(
                    'It was backed up, then deleted on your computer. It is '
                    'still on this phone.',
                    style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 14),
                Row(children: [
                  if (asset != null)
                    action('View', () {
                      close();
                      showLocalMedia(context, asset);
                    }),
                  if (state == AssetBackupState.deletedOnComputer) ...[
                    const SizedBox(width: 8),
                    action('Keep deleted', () {
                      close();
                      _s.keepDeleted([id]);
                    }),
                    const SizedBox(width: 8),
                    action('Send again', () {
                      close();
                      _s.sendAgain([id]);
                    }, primary: true),
                  ] else if (state == AssetBackupState.skipped) ...[
                    const SizedBox(width: 8),
                    action('Back it up', () async {
                      close();
                      await _s.unignoreAsset(id);
                      await _s.sendAgain([id]);
                    }, primary: true),
                  ] else if (state != AssetBackupState.backedUp) ...[
                    const SizedBox(width: 8),
                    action('Back up now', () {
                      close();
                      _s.sendAgain([id]);
                    }, primary: true),
                  ],
                ]),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _s.tally;
    final pendingIds = t?.notBackedUpIds ?? const <String>[];
    final busy = _s.busy;

    Widget chip(String label, bool on, VoidCallback tap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text(label),
            selected: on,
            onSelected: (_) => tap(),
            visualDensity: VisualDensity.compact,
          ),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('On this phone'),
        actions: [
          IconButton(
            tooltip: 'Count again',
            onPressed: () => _s.refreshTally(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
            child: Row(children: [
              chip(_count > 0 ? 'All ${_fmt(_count)}' : 'All', !_pending,
                  () => setState(() => _pending = false)),
              chip(
                  t == null
                      ? 'Not backed up'
                      : 'Not backed up ${_fmt(t.notBackedUp)}',
                  _pending,
                  () => setState(() => _pending = true)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Wrap(spacing: 12, runSpacing: 4, children: [
              for (final s in const [
                AssetBackupState.backedUp,
                AssetBackupState.waiting,
                AssetBackupState.problem,
                AssetBackupState.deletedOnComputer,
              ])
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(stateIcon(s), size: 13, color: stateColour(s)),
                  const SizedBox(width: 3),
                  Text(
                    switch (s) {
                      AssetBackupState.backedUp => 'Backed up',
                      AssetBackupState.waiting => 'Waiting',
                      AssetBackupState.problem => 'Problem',
                      _ => 'Deleted on computer',
                    },
                    style: TextStyle(
                        fontSize: 11,
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                ]),
            ]),
          ),
          if (busy)
            const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _pending
                ? _pendingGrid(pendingIds, t == null)
                : _allGrid(),
          ),
        ],
      ),
    );
  }

  Widget _allGrid() {
    if (_all == null && _assets.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 800) _more();
        return false;
      },
      child: GridView.builder(
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: _assets.length,
        itemBuilder: (_, i) {
          final a = _assets[i];
          return _Tile(
            key: ValueKey(a.id),
            id: a.id,
            asset: a,
            state: _states[a.id],
            onTap: (asset) => _details(a.id, asset),
          );
        },
      ),
    );
  }

  Widget _pendingGrid(List<String> ids, bool counting) {
    if (counting) return const Center(child: CircularProgressIndicator());
    if (ids.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.cloud_done, size: 40, color: _kOk),
            const SizedBox(height: 10),
            const Text('Everything on this phone is backed up.',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      );
    }
    final missing = [for (final id in ids) if (!_states.containsKey(id)) id];
    if (missing.isNotEmpty) _loadStates(missing);
    return GridView.builder(
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4, mainAxisSpacing: 2, crossAxisSpacing: 2),
      itemCount: ids.length,
      itemBuilder: (_, i) => _Tile(
        key: ValueKey(ids[i]),
        id: ids[i],
        state: _states[ids[i]],
        onTap: (asset) => _details(ids[i], asset),
      ),
    );
  }
}

String _fmt(int v) {
  final s = '$v';
  return s.length <= 3
      ? s
      : '${s.substring(0, s.length - 3)},${s.substring(s.length - 3)}';
}

/// One picture with its mark. Takes the asset when the caller already has it
/// (the full library), or just the id (the not-backed-up list).
class _Tile extends StatefulWidget {
  const _Tile(
      {super.key, required this.id, this.asset, this.state, required this.onTap});
  final String id;
  final AssetEntity? asset;
  final AssetBackupState? state;
  final void Function(AssetEntity? asset) onTap;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  AssetEntity? _asset;
  late final Future<Uint8List?> _bytes = _load();

  Future<Uint8List?> _load() async {
    _asset = widget.asset ?? await AssetEntity.fromId(widget.id);
    return _asset?.thumbnailDataWithSize(const ThumbnailSize.square(220));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.state;
    return GestureDetector(
      onTap: () => widget.onTap(_asset),
      child: Stack(fit: StackFit.expand, children: [
        FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (_, snap) => snap.data == null
              ? Container(color: theme.colorScheme.surfaceContainerHighest)
              : Image.memory(snap.data!, fit: BoxFit.cover, gaplessPlayback: true),
        ),
        if ((_asset ?? widget.asset)?.type == AssetType.video)
          const Positioned(
            left: 4,
            top: 3,
            child: Icon(Icons.play_circle_fill, size: 15, color: Colors.white,
                shadows: [Shadow(blurRadius: 3, color: Colors.black54)]),
          ),
        if (s != null)
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: s == AssetBackupState.backedUp
                    ? Colors.black.withValues(alpha: 0.35)
                    : Colors.white,
                shape: BoxShape.circle,
              ),
              child: Icon(
                stateIcon(s),
                size: 13,
                color: s == AssetBackupState.backedUp
                    ? Colors.white
                    : stateColour(s),
              ),
            ),
          ),
      ]),
    );
  }
}

/// A small thumbnail from an asset id, for cards that only hold ids.
class AssetIdThumb extends StatefulWidget {
  const AssetIdThumb(this.id, {super.key, this.size = 44});
  final String id;
  final double size;

  @override
  State<AssetIdThumb> createState() => _AssetIdThumbState();
}

class _AssetIdThumbState extends State<AssetIdThumb> {
  late final Future<Uint8List?> _bytes = () async {
    final a = await AssetEntity.fromId(widget.id);
    return a?.thumbnailDataWithSize(const ThumbnailSize.square(160));
  }();

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: FutureBuilder<Uint8List?>(
            future: _bytes,
            builder: (_, snap) => snap.data == null
                ? Container(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest)
                : Image.memory(snap.data!, fit: BoxFit.cover),
          ),
        ),
      );
}
