/// The Files (Drive) screen's pieces — the phone half of the web's
/// `Documents.tsx` / `driveKit.tsx` and the `.fb-*`, `.doc-*`, `.folder-*`
/// and `.drv-*` classes in bold.css.
///
/// Two halves. The top of the file is PURE — sizes, dates, sort cycling, folder
/// depth and paths, the Recent merge — so every rule the screen leans on is
/// pinned by `test/files_kit_test.dart` without a server. The bottom is the
/// widgets a file or folder is drawn with: a list row, a grid tile, a folder
/// tile, the sortable list header, section labels and the upload card.
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'sn_tone.dart';

// ═════════════════════════════════════════════════════════════ data

/// A document category: the key the server stores, and how it is shown.
class FilesCat {
  const FilesCat(this.key, this.label, this.emoji);
  final String key;
  final String label;
  final String emoji;
}

/// Used until the user's own list (/api/masters) arrives, or if it fails.
/// Same eight, same order, as the web's BUILTIN_CATS.
const kFilesBuiltinCats = <FilesCat>[
  FilesCat('id', 'ID Cards', '🪪'),
  FilesCat('financial', 'Financial', '💳'),
  FilesCat('insurance', 'Insurance', '🛡️'),
  FilesCat('vehicle', 'Vehicle', '🚗'),
  FilesCat('property', 'Property', '🏠'),
  FilesCat('medical', 'Medical', '🏥'),
  FilesCat('education', 'Education', '🎓'),
  FilesCat('other', 'Other', '📄'),
];

/// One colour per category chip, in order (web CHIP_TONES).
const kFilesChipTones = <Color>[
  Color(0xFF2563EB),
  Color(0xFFD97706),
  Color(0xFF7C3AED),
  Color(0xFF0891B2),
  Color(0xFF16A34A),
  Color(0xFFE11D48),
  Color(0xFF4F46E5),
  Color(0xFF64748B),
  Color(0xFFC026D3),
  Color(0xFF0D9488),
];

/// Folder colours, the same as the web's FOLDER_TONES. Picked by folder id
/// ([filesFolderTone]), so a folder keeps its colour on every device and when
/// other folders are added.
const kFilesFolderTones = <Color>[
  Color(0xFF2563EB),
  Color(0xFF16A34A),
  Color(0xFFEA580C),
  Color(0xFF7C3AED),
  Color(0xFFDB2777),
  Color(0xFF0D9488),
  Color(0xFFD97706),
  Color(0xFF4F46E5),
];

Color filesFolderTone(Map f) {
  final id = (f['id'] as num?)?.toInt() ?? 0;
  return kFilesFolderTones[id.abs() % kFilesFolderTones.length];
}

bool filesFolderStarred(Map f) => f['is_favourite'] == 1 || f['is_favourite'] == true;

/// The type filter, worded the way people look for a file. Keys match
/// TYPE_GROUPS on the server; `other` is everything else.
const kFilesTypes = <(String, String)>[
  ('pdf', 'PDFs'),
  ('image', 'Images'),
  ('doc', 'Documents'),
  ('sheet', 'Spreadsheets'),
  ('slides', 'Slides'),
  ('archive', 'Archives'),
  ('other', 'Other'),
];

/// '' is the DEFAULT order — starred first, then newest — and it is listed
/// because naming it is the only way back to it after choosing another.
const kFilesSorts = <(String, String)>[
  ('', 'Starred first'),
  ('name', 'Name'),
  ('oldest', 'Oldest first'),
  ('largest', 'Largest'),
  ('smallest', 'Smallest'),
];

/// Type, order and dates: the finer filters behind the Filters chip.
@immutable
class FilesFilter {
  const FilesFilter({this.ftype = '', this.sort = '', this.since, this.until});
  final String ftype;
  final String sort;
  final DateTime? since;
  final DateTime? until;

  /// How many of the three groups are in use (type, order, dates) — the
  /// number on the chip, as the web counts it.
  int get activeCount => (ftype.isEmpty ? 0 : 1) + (sort.isEmpty ? 0 : 1) + (since == null && until == null ? 0 : 1);
  bool get isEmpty => activeCount == 0;

  FilesFilter copyWith({String? ftype, String? sort, DateTime? since, DateTime? until, bool clearSince = false, bool clearUntil = false}) =>
      FilesFilter(
        ftype: ftype ?? this.ftype,
        sort: sort ?? this.sort,
        since: clearSince ? null : (since ?? this.since),
        until: clearUntil ? null : (until ?? this.until),
      );

  /// The query parameters the listing endpoint takes. Dates go as ISO days,
  /// because that is what the server parses; anything else it ignores, which
  /// looks to the person like a filter that does nothing.
  Map<String, String> toQuery() => {
        if (ftype.isNotEmpty) 'ftype': ftype,
        if (sort.isNotEmpty) 'sort': sort,
        if (since != null) 'since': filesIsoDay(since!),
        if (until != null) 'until': filesIsoDay(until!),
      };

  @override
  bool operator ==(Object other) =>
      other is FilesFilter && other.ftype == ftype && other.sort == sort && other.since == since && other.until == until;

  @override
  int get hashCode => Object.hash(ftype, sort, since, until);
}

// ═════════════════════════════════════════════════════════════ pure helpers

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String filesIsoDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime? _parse(Object? iso) {
  final s = '${iso ?? ''}'.trim();
  if (s.isEmpty || s == 'null') return null;
  return DateTime.tryParse(s.length == 10 ? '${s}T00:00:00' : s.replaceFirst(' ', 'T'));
}

/// "412 KB", "1.2 MB", "18 MB", or a dash (web `fileSize`).
String filesSize(Object? n) {
  final b = n is num ? n.toInt() : int.tryParse('${n ?? ''}') ?? 0;
  if (b <= 0) return '—';
  if (b < 1024) return '$b B';
  if (b < 1048576) return '${(b / 1024).round()} KB';
  return '${(b / 1048576).toStringAsFixed(b < 10 * 1048576 ? 1 : 0)} MB';
}

/// "1.2 MB (1,234,567 bytes)" — the details sheet's longer form.
String filesSizeLong(Object? n) {
  final b = n is num ? n.toInt() : int.tryParse('${n ?? ''}') ?? 0;
  if (b <= 0) return '—';
  final grouped = b.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  if (b < 1024) return '$b bytes';
  if (b < 1048576) return '${(b / 1024).round()} KB ($grouped bytes)';
  return '${(b / 1048576).toStringAsFixed(1)} MB ($grouped bytes)';
}

/// "4 Dec 2026", or a dash.
String filesShortDate(Object? iso) {
  final t = _parse(iso);
  return t == null ? '—' : '${t.day} ${_months[t.month - 1]} ${t.year}';
}

/// "4 Dec 2026, 3:05 pm", or a dash.
String filesWhen(Object? iso) {
  final t = _parse(iso);
  if (t == null) return '—';
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '${t.day} ${_months[t.month - 1]} ${t.year}, $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'am' : 'pm'}';
}

const _typeNames = <String, String>{
  'pdf': 'PDF document',
  'jpg': 'JPEG image',
  'jpeg': 'JPEG image',
  'png': 'PNG image',
  'webp': 'WebP image',
  'heic': 'HEIC photo',
  'xlsx': 'Excel spreadsheet',
  'xls': 'Excel spreadsheet',
  'csv': 'CSV spreadsheet',
  'docx': 'Word document',
  'doc': 'Word document',
  'pptx': 'PowerPoint deck',
  'txt': 'Text file',
  'zip': 'Zip archive',
};

/// "PDF document", "XYZ file", "File".
String filesTypeName(Object? ext) {
  final e = '${ext ?? ''}'.toLowerCase().trim();
  if (e.isEmpty || e == 'null') return 'File';
  return _typeNames[e] ?? '${e.toUpperCase()} file';
}

bool _flag(Object? v) => v == true || v == 1;

String _ext(Map d) => '${d['ext'] ?? ''}'.toLowerCase();

/// One icon rule for every place a file is listed (web `docIcon`).
IconData filesIcon(Map d) {
  if (_flag(d['is_pdf'])) return Icons.picture_as_pdf_outlined;
  if (_flag(d['is_image'])) return Icons.image_outlined;
  final e = _ext(d);
  if (_flag(d['is_sheet']) || RegExp(r'^(xls|xlsx|csv|ods)$').hasMatch(e)) return Icons.table_chart_outlined;
  if (RegExp(r'^(doc|docx|odt|rtf|txt|md)$').hasMatch(e)) return Icons.description_outlined;
  if (RegExp(r'^(ppt|pptx|key|odp)$').hasMatch(e)) return Icons.slideshow_outlined;
  if (RegExp(r'^(zip|rar|7z)$').hasMatch(e)) return Icons.folder_zip_outlined;
  if (RegExp(r'^(mp3|wav|m4a)$').hasMatch(e)) return Icons.audiotrack_outlined;
  if (RegExp(r'^(mp4|mov|avi|mkv)$').hasMatch(e)) return Icons.movie_outlined;
  return Icons.insert_drive_file_outlined;
}

/// Colour by what a file IS — that decides how it opens, and it is what the
/// eye scans for in a column of names.
Color filesTint(Map d) {
  if (_flag(d['is_pdf'])) return const Color(0xFFDC2626);
  if (_flag(d['is_image'])) return const Color(0xFF7C3AED);
  final e = _ext(d);
  if (_flag(d['is_sheet']) || RegExp(r'^(xls|xlsx|csv|ods)$').hasMatch(e)) return const Color(0xFF0F766E);
  if (RegExp(r'^(doc|docx|odt|rtf|txt|md)$').hasMatch(e)) return const Color(0xFF2563EB);
  if (RegExp(r'^(ppt|pptx|key|odp)$').hasMatch(e)) return const Color(0xFFEA580C);
  if (RegExp(r'^(zip|rar|7z)$').hasMatch(e)) return const Color(0xFF64748B);
  return const Color(0xFF16A34A);
}

/// The list header's three sortable columns.
enum FilesSortColumn { name, modified, size }

/// What tapping a column header changes the order to (web `.lh-sort`):
/// Name toggles A→Z / default; Modified toggles newest (default) / oldest;
/// Size goes largest, then smallest, then largest again.
String filesSortNext(FilesSortColumn column, String current) => switch (column) {
      FilesSortColumn.name => current == 'name' ? '' : 'name',
      FilesSortColumn.modified => current == 'oldest' ? '' : 'oldest',
      FilesSortColumn.size => current == 'largest' ? 'smallest' : 'largest',
    };

/// The arrow shown beside a column, or null when the column is not the
/// order in force. The default order counts as "Modified, newest first".
String? filesSortArrow(FilesSortColumn column, String current) => switch (column) {
      FilesSortColumn.name => current == 'name' ? '↑' : null,
      FilesSortColumn.modified => current == 'oldest' ? '↑' : (current == '' ? '↓' : null),
      FilesSortColumn.size => current == 'largest' ? '↓' : (current == 'smallest' ? '↑' : null),
    };

int? _id(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

/// How deep a folder sits, walked from parent_id. Bounded and cycle-aware: a
/// loop in the tree would otherwise hang the sheet rather than the request.
int filesFolderDepth(Map f, List<Map> all) {
  var n = 0;
  var cur = _id(f['parent_id']);
  final seen = <int>{};
  while (cur != null && cur != 0 && n < 32 && seen.add(cur)) {
    n++;
    final c = cur;
    final parent = all.firstWhere((x) => _id(x['id']) == c, orElse: () => const {});
    cur = _id(parent['parent_id']);
  }
  return n;
}

/// "My files › Tax › 2026" for a folder id (null or 0 = the top level).
String filesFolderPath(int? id, List<Map> all, {String root = 'My files'}) {
  final names = <String>[];
  var cur = id;
  final seen = <int>{};
  while (cur != null && cur != 0 && names.length < 32 && seen.add(cur)) {
    final c = cur;
    final f = all.firstWhere((x) => _id(x['id']) == c, orElse: () => const {});
    if (f.isEmpty) break;
    names.insert(0, '${f['name']}');
    cur = _id(f['parent_id']);
  }
  return [root, ...names].join(' › ');
}

/// The ids of a folder and everything under it — a folder cannot be moved
/// into itself or one of its own children.
Set<int> filesFolderAndBelow(int id, List<Map> all) {
  final out = <int>{id};
  var grew = true;
  while (grew) {
    grew = false;
    for (final f in all) {
      final fid = _id(f['id']);
      final pid = _id(f['parent_id']);
      if (fid != null && pid != null && out.contains(pid) && out.add(fid)) grew = true;
    }
  }
  return out;
}

/// /api/documents/recent answers three lists; the Recent chip shows one,
/// changed then added, each file once (a file both just added and just
/// changed should appear once, not twice) — as the web does.
List<Map<String, dynamic>> filesMergeRecent(Object? r) {
  if (r is! Map) return [];
  final seen = <int>{};
  final out = <Map<String, dynamic>>[];
  for (final key in const ['changed', 'added']) {
    for (final e in (r[key] as List? ?? const [])) {
      if (e is! Map) continue;
      final id = _id(e['id']);
      if (id == null || !seen.add(id)) continue;
      out.add(Map<String, dynamic>.from(e));
    }
  }
  return out;
}

/// "1 file", "3 files".
String filesCount(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// "2 folders · 5 items", or "Empty".
String filesFolderSub(Map f) {
  final docs = _id(f['documents']) ?? 0;
  final subs = _id(f['folders']) ?? 0;
  if (docs == 0 && subs == 0) return 'Empty';
  return [if (subs > 0) filesCount(subs, 'folder'), if (docs > 0) filesCount(docs, 'item')].join(' · ');
}

/// "123456789012" → "••••••••9012": a document number shown in a list is
/// masked, as the web does, because the list is what is on screen in public.
String filesMask(Object? n) {
  final s = '${n ?? ''}'.trim();
  if (s.length <= 4) return s;
  return s.substring(0, s.length - 4).replaceAll(RegExp(r'\S'), '•') + s.substring(s.length - 4);
}

/// The expiry badge's words, or null when the file has no expiry.
(String, Color)? filesExpiry(Map d) {
  final days = _id(d['days_until_expiry']);
  if (d['expiry_date'] == null || days == null) return null;
  return switch ('${d['expiry_status'] ?? ''}') {
    'expired' => ('Expired', kDanger),
    'soon' => ('${days}d left', const Color(0xFFD97706)),
    _ => null,
  };
}

// ═════════════════════════════════════════════════════════════ widgets

/// The square in front of a file: its thumbnail when there is one, otherwise
/// the type's icon on a wash of the type's colour. A tick replaces it while
/// selected, so the row says it is picked without a second control.
class FilesFileIcon extends StatelessWidget {
  const FilesFileIcon({
    super.key,
    required this.doc,
    this.size = 42,
    this.thumbUrl,
    this.headers,
    this.selected = false,
  });
  final Map doc;
  final double size;
  final String? thumbUrl;
  final Map<String, String>? headers;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tint = filesTint(doc);
    final radius = BorderRadius.circular(size * 0.26);
    if (selected) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: kSnTone, borderRadius: radius),
        child: Icon(Icons.check_rounded, color: Colors.white, size: size * 0.55),
      );
    }
    final glyph = Icon(filesIcon(doc), size: size * 0.5, color: snInk(tint));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: snWash(context, tint, 0.14), borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: thumbUrl == null
          ? glyph
          : Image.network(
              thumbUrl!,
              headers: headers,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) => glyph,
            ),
    );
  }
}

/// A small coloured pill: "Expired", "12d left", "PDF".
class FilesBadge extends StatelessWidget {
  const FilesBadge(this.text, {super.key, required this.colour, this.solid = false});
  final String text;
  final Color colour;
  final bool solid;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: solid ? colour : snWash(context, colour, 0.14),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: solid ? Colors.white : snInk(colour),
            )),
      );
}

/// One file in the list layout (web `.as-list .doc-card`): icon, name, a
/// grey line, the star, and a ⋮ that opens the file's action sheet.
class FilesDocRow extends StatelessWidget {
  const FilesDocRow({
    super.key,
    required this.doc,
    required this.subtitle,
    required this.onTap,
    required this.onLongPress,
    this.onMore,
    this.selected = false,
    this.selecting = false,
    this.thumbUrl,
    this.headers,
  });
  final Map doc;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onMore;
  final bool selected, selecting;
  final String? thumbUrl;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final exp = filesExpiry(doc);
    final starred = _flag(doc['is_favourite']);
    return Material(
      color: selected ? snWash(context, kSnTone, 0.1) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 2, 8),
            child: Row(children: [
              FilesFileIcon(doc: doc, selected: selected, thumbUrl: thumbUrl, headers: headers),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('${doc['title'] ?? 'Document'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Row(children: [
                    if (exp != null) ...[FilesBadge(exp.$1, colour: exp.$2), const SizedBox(width: 6)],
                    Flexible(
                      child: Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
                    ),
                  ]),
                ]),
              ),
              if (starred)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.star_rounded, size: 18, color: Color(0xFFD97706), semanticLabel: 'Starred'),
                ),
              if (onMore != null && !selecting)
                IconButton(
                  tooltip: 'Actions for ${doc['title'] ?? 'this file'}',
                  icon: const Icon(Icons.more_vert_rounded),
                  style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                  onPressed: onMore,
                )
              else
                const SizedBox(width: 10),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One file in the grid layout (web `.doc-card`): a 4:3 preview, the name,
/// a grey line and the ⋮.
class FilesDocTile extends StatelessWidget {
  const FilesDocTile({
    super.key,
    required this.doc,
    required this.subtitle,
    required this.onTap,
    required this.onLongPress,
    this.onMore,
    this.selected = false,
    this.selecting = false,
    this.thumbUrl,
    this.headers,
  });
  final Map doc;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback? onMore;
  final bool selected, selecting;
  final String? thumbUrl;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tint = filesTint(doc);
    final exp = filesExpiry(doc);
    final ext = '${doc['ext'] ?? 'file'}'.toUpperCase();
    final fallback = Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(filesIcon(doc), size: 34, color: snInk(tint)),
      const SizedBox(height: 4),
      Text(ext.length > 4 ? ext.substring(0, 4) : ext,
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: snInk(tint), letterSpacing: 0.6)),
    ]);
    return Material(
      color: selected ? snWash(context, kSnTone, 0.1) : theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? kSnTone : theme.colorScheme.outlineVariant, width: selected ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Flexes rather than holding 4:3, so a larger text size shrinks the
          // preview instead of overflowing the tile.
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              Container(
                color: snWash(context, tint, 0.1),
                child: thumbUrl == null
                    ? fallback
                    : Image.network(thumbUrl!,
                        headers: headers, fit: BoxFit.cover, cacheWidth: 400, errorBuilder: (_, _, _) => fallback),
              ),
              if (_flag(doc['is_favourite']))
                const Positioned(
                  left: 6,
                  top: 6,
                  child: Icon(Icons.star_rounded, size: 20, color: Color(0xFFD97706), semanticLabel: 'Starred'),
                ),
              if (exp != null) Positioned(left: 6, bottom: 6, child: FilesBadge(exp.$1, colour: exp.$2, solid: true)),
              if (selected)
                const Positioned(
                  right: 6,
                  top: 6,
                  child: CircleAvatar(
                    radius: 13,
                    backgroundColor: kSnTone,
                    child: Icon(Icons.check_rounded, size: 16, color: Colors.white),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('${doc['title'] ?? 'Document'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
              if (onMore != null && !selecting)
                IconButton(
                  tooltip: 'Actions for ${doc['title'] ?? 'this file'}',
                  icon: const Icon(Icons.more_vert_rounded, size: 20),
                  style: IconButton.styleFrom(minimumSize: const Size(40, 44)),
                  onPressed: onMore,
                )
              else
                const SizedBox(width: 10, height: 44),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// A folder (bold.css `.folder-tile`): solid colour, white folder icon, the
/// name and what is inside, and a ⋮.
/// Google Drive's folder in a flat, soft light colour: a pale pastel front and
/// a slightly deeper tab, no gradient or shine (web .fd-glyph). Drawn rather than an icon so it can be large
/// and coloured per folder (web `FolderGlyph`).
class FilesFolderGlyph extends StatelessWidget {
  const FilesFolderGlyph({super.key, required this.colour, this.width = 52, this.starred = false});
  final Color colour;
  final double width;
  final bool starred;

  @override
  Widget build(BuildContext context) {
    final h = width * 52 / 64;
    final badge = (width * 0.34).clamp(13.0, 18.0);
    return SizedBox(
      width: width + badge * 0.3,
      height: h + badge * 0.2,
      child: Stack(clipBehavior: Clip.none, children: [
        CustomPaint(size: Size(width, h), painter: _FolderPainter(colour)),
        if (starred)
          Positioned(
            left: width - badge * 0.7,
            top: h - badge * 0.8,
            child: Container(
              width: badge,
              height: badge,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Icon(Icons.star_rounded, size: badge * 0.68, color: const Color(0xFFF59E0B)),
            ),
          ),
      ]),
    );
  }
}

class _FolderPainter extends CustomPainter {
  _FolderPainter(this.colour);
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 64;
    final back = Color.lerp(colour, Colors.white, 0.5)!;
    final tab = Path()
      ..moveTo(5 * k, 2 * k)
      ..lineTo(23.5 * k, 2 * k)
      ..quadraticBezierTo(25.5 * k, 2 * k, 26.5 * k, 3.4 * k)
      ..lineTo(31 * k, 8 * k)
      ..lineTo(59 * k, 8 * k)
      ..quadraticBezierTo(64 * k, 8 * k, 64 * k, 13 * k)
      ..lineTo(64 * k, 17 * k)
      ..lineTo(0, 17 * k)
      ..lineTo(0, 7 * k)
      ..quadraticBezierTo(0, 2 * k, 5 * k, 2 * k)
      ..close();
    canvas.drawPath(tab, Paint()..color = back);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 12 * k, 64 * k, 40 * k), Radius.circular(6 * k)),
        Paint()..color = Color.lerp(colour, Colors.white, 0.7)!);
  }

  @override
  bool shouldRepaint(_FolderPainter old) => old.colour != colour;
}

/// Grid view: a big folder with the name under it (web `.fd-grid`). Tap opens,
/// long-press or ⋮ opens the actions.
class FilesFolderTile extends StatelessWidget {
  const FilesFolderTile({super.key, required this.folder, required this.onTap, this.onMore});
  final Map folder;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final colour = filesFolderTone(folder);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMore,
        child: Stack(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              FilesFolderGlyph(colour: colour, width: 48, starred: filesFolderStarred(folder)),
              const SizedBox(height: 5),
              Text('${folder['name'] ?? 'Folder'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.2, color: cs.onSurface)),
              const SizedBox(height: 2),
              Text(filesFolderSub(folder),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: cs.onSurfaceVariant)),
            ]),
          ),
          if (onMore != null)
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                tooltip: 'Actions for ${folder['name'] ?? 'this folder'}',
                icon: const Icon(Icons.more_vert_rounded, size: 18),
                color: cs.onSurfaceVariant,
                visualDensity: VisualDensity.compact,
                style: IconButton.styleFrom(minimumSize: const Size(32, 32)),
                onPressed: onMore,
              ),
            ),
        ]),
      ),
    );
  }
}

/// List view: a folder as a row above the files (web `.fd-list`).
class FilesFolderRow extends StatelessWidget {
  const FilesFolderRow({super.key, required this.folder, required this.onTap, this.onMore});
  final Map folder;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      onLongPress: onMore,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Row(children: [
          SizedBox(
            width: 38,
            child: Center(child: FilesFolderGlyph(colour: filesFolderTone(folder), width: 32, starred: filesFolderStarred(folder))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text('${folder['name'] ?? 'Folder'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: cs.onSurface)),
              const SizedBox(height: 1),
              Text('${filesShortDate(folder['updated_at'])} · ${filesFolderSub(folder)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ]),
          ),
          if (onMore != null)
            IconButton(
              tooltip: 'Actions for ${folder['name'] ?? 'this folder'}',
              icon: const Icon(Icons.more_vert_rounded, size: 20),
              color: cs.onSurfaceVariant,
              onPressed: onMore,
            )
          else
            const SizedBox(width: 12),
        ]),
      ),
    );
  }
}

/// "FOLDERS", "FILES" — the small section labels (web `.doc-sec`), with an
/// optional action on the right.
class FilesSection extends StatelessWidget {
  const FilesSection(this.label, {super.key, this.trailing});
  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSurface,
                )),
          ),
          ?trailing,
        ]),
      );
}

/// The list layout's sortable header (web `.doc-listhead .lh-sort`): Name,
/// Modified and Size, each a button that cycles its order.
class FilesSortHeader extends StatelessWidget {
  const FilesSortHeader({super.key, required this.sort, required this.onSort});
  final String sort;
  final ValueChanged<String> onSort;

  @override
  Widget build(BuildContext context) {
    Widget col(FilesSortColumn c, String label) {
      final arrow = filesSortArrow(c, sort);
      final on = arrow != null;
      final fg = on ? kSnTone : Theme.of(context).colorScheme.onSurfaceVariant;
      return Semantics(
        button: true,
        label: 'Sort by $label',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onSort(filesSortNext(c, sort)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40, minWidth: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(label.toUpperCase(),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: fg)),
                if (arrow != null) Text(' $arrow', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: fg)),
              ]),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(children: [
        col(FilesSortColumn.name, 'Name'),
        const Spacer(),
        col(FilesSortColumn.modified, 'Modified'),
        col(FilesSortColumn.size, 'Size'),
      ]),
    );
  }
}

/// Where a Files upload has got to. One mutable object the screen updates
/// and the card draws, so a piece arriving is one `setState`.
class FilesUploadState {
  int done = 0, total = 0;
  String name = '';

  /// Bytes of the file going up now, for a large one.
  int sent = 0, size = 0;

  /// A wait in progress ("No answer from your computer — trying again in 8 s").
  String? note;
  bool cancelled = false, finished = false;
  int arrived = 0, skipped = 0, replaced = 0, bytes = 0;
  Duration took = Duration.zero;
  String where = '';
  final failures = <String>[];
}

String _took(Duration d) => d.inSeconds < 60
    ? '${d.inSeconds.clamp(1, 59)} s'
    : d.inMinutes < 60
        ? '${d.inMinutes} min'
        : '${d.inHours} h ${d.inMinutes % 60} min';

/// The upload card (web `.drv-up`). While running: "Uploading 3 of 12", a
/// green bar that moves within a large file too, the file and its MB, a line
/// saying why it is waiting when it is, and Cancel. When finished it stays
/// until OK, with what happened: a result that vanishes after two seconds is
/// one the owner, who looked away during a long upload, never sees.
class FilesUploadCard extends StatelessWidget {
  const FilesUploadCard({super.key, required this.s, this.onCancel, this.onOk});
  final FilesUploadState s;
  final VoidCallback? onCancel, onOk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final soft = theme.colorScheme.onSurfaceVariant;
    const green = Color(0xFF16A34A), amber = Color(0xFFB45309);
    final small = TextStyle(fontSize: 12, color: soft);
    final children = <Widget>[];

    if (!s.finished) {
      final within = s.size > 0 ? s.sent / s.size : 0.0;
      children.addAll([
        Row(children: [
          Expanded(
            child: Text('Uploading ${(s.done + 1).clamp(1, s.total)} of ${s.total}',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          if (onCancel != null)
            TextButton(
              onPressed: onCancel,
              style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('Cancel'),
            ),
        ]),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: s.total == 0 ? 0 : ((s.done + within) / s.total).clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: const Color(0xFFE2E8F0),
            color: green,
          ),
        ),
        const SizedBox(height: 6),
        if (s.note != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(color: amber.withValues(alpha: .10), borderRadius: BorderRadius.circular(8)),
            child: Text(s.note!, style: const TextStyle(fontSize: 12, color: amber)),
          )
        else if (s.name.isNotEmpty)
          Text(
            s.size > 20 * 1024 * 1024 ? '${s.name} · ${filesSize(s.sent)} of ${filesSize(s.size)}' : s.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
      ]);
    } else {
      final all = s.failures.isEmpty && !s.cancelled;
      final title = s.cancelled
          ? 'Upload stopped'
          : s.arrived == 0 && s.failures.isEmpty
              ? 'Nothing new to upload'
              : s.arrived + s.skipped == s.total
                  ? (s.arrived == 1 ? 'Uploaded' : 'All ${s.arrived} uploaded')
                  : '${s.arrived} of ${s.total} uploaded';
      children.addAll([
        Row(children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: all ? green : amber, shape: BoxShape.circle),
            child: Text(all ? '✓' : '!',
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 6),
        if (s.arrived > 0)
          Text('To ${s.where} · ${filesSize(s.bytes)} · took ${_took(s.took)}',
              style: const TextStyle(fontSize: 12.5)),
        if (s.skipped > 0)
          Text('${s.skipped} already there, skipped', style: small),
        if (s.replaced > 0)
          Text('${s.replaced} replaced (old copies kept as versions)', style: small),
        if (s.failures.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(color: kDanger.withValues(alpha: .08), borderRadius: BorderRadius.circular(8)),
            child: Text(
              [
                ...s.failures.take(3),
                if (s.failures.length > 3) 'and ${s.failures.length - 3} more',
              ].join('\n'),
              style: const TextStyle(fontSize: 12, color: kDanger),
            ),
          ),
        ],
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: onOk,
            style: FilledButton.styleFrom(
                backgroundColor: green, visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 18)),
            child: const Text('OK'),
          ),
        ),
      ]);
    }

    return Material(
      elevation: 10,
      shadowColor: Colors.black38,
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

/// The one question for files already in the folder (web `.drv-up-ask`).
/// Same-name-same-size files are always skipped and only counted here.
/// Returns null for Cancel upload.
Future<String?> askFilesClash(BuildContext context,
    {required int identical, required int different, required List<String> names}) {
  final n = identical + different;
  String files(int k) => k == 1 ? '1 file' : '$k files';
  return showDialog<String>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) {
      final soft = Theme.of(ctx).colorScheme.onSurfaceVariant;
      Widget choice(String value, String label, String sub, {bool primary = false}) => Padding(
            padding: const EdgeInsets.only(top: 7),
            child: SizedBox(
              width: double.infinity,
              child: (primary ? FilledButton.new : OutlinedButton.new)(
                onPressed: () => Navigator.of(ctx).pop(value),
                style: ButtonStyle(
                  alignment: Alignment.centerLeft,
                  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 9)),
                  shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                  backgroundColor: primary ? const WidgetStatePropertyAll(Color(0xFF16A34A)) : null,
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  Text(sub, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w400)),
                ]),
              ),
            ),
          );
      return AlertDialog(
        title: Text('${n == 1 ? '1 file is' : '$n files are'} already there',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
              [
                if (identical > 0)
                  '${files(identical)} ${identical == 1 ? 'is' : 'are'} the same (same name and size) and ${identical == 1 ? 'is' : 'are'} always skipped.',
                '${files(different)} ${different == 1 ? 'has' : 'have'} the same name but ${different == 1 ? 'is' : 'are'} different.',
              ].join(' '),
              style: TextStyle(fontSize: 13, color: soft, height: 1.4),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
              child: Text(
                  [...names.take(3), if (names.length > 3) 'and ${names.length - 3} more'].join('\n'),
                  style: const TextStyle(fontSize: 12.5)),
            ),
            choice('skip', 'Skip them', 'Upload only the new files', primary: true),
            choice('replace', different == 1 ? 'Replace the different one' : 'Replace the $different different ones',
                'The old copies are kept as earlier versions'),
            choice('keep', 'Keep both', 'New ones get a name like "${_example(names)}"'),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel upload')),
          ]),
        ),
      );
    },
  );
}

String _example(List<String> names) {
  final n = names.isEmpty ? 'file.pdf' : names.first;
  final dot = n.lastIndexOf('.');
  return dot > 0 ? '${n.substring(0, dot)} (2)${n.substring(dot)}' : '$n (2)';
}
