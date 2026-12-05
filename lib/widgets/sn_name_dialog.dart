/// The one small "give it a name" dialog, and the small confirm dialog —
/// the phone half of the web's `NameDialog` (ui.tsx, `Sheet size="sm"`,
/// `.nf-*`) and the bin's "Delete forever?" box.
///
/// A compact centred card: the title with a close button, a coloured icon
/// tile beside one field, a line saying where the thing goes, and Cancel /
/// action side by side. Enter submits. It stays centred rather than rising
/// from the bottom because it is one field and two buttons — a sheet would
/// put the field under the keyboard's top edge on a small phone.
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'sn_tone.dart';

/// The icon and colours for the thing being named (web `NameIc` + `.nf-ic`).
class SnNameKind {
  const SnNameKind(this.icon, this.bg, this.fg);
  final IconData icon;
  final Color bg, fg;

  static const folder = SnNameKind(Icons.folder_rounded, Color(0xFFFEF3C7), Color(0xFFD97706));
  static const file = SnNameKind(Icons.description_outlined, Color(0xFFDCFCE7), Color(0xFF16A34A));
  static const album = SnNameKind(Icons.photo_library_outlined, Color(0xFFE0E7FF), Color(0xFF4F46E5));
  static const person = SnNameKind(Icons.person_outline_rounded, Color(0xFFFCE7F3), Color(0xFFDB2777));
  static const text = SnNameKind(Icons.title_rounded, Color(0xFFE0F2FE), Color(0xFF0284C7));
  static const sheet = SnNameKind(Icons.table_chart_outlined, Color(0xFFDCFCE7), Color(0xFF15803D));
}

/// Ask for a name. Returns the trimmed text, or null if cancelled.
///
/// [label] sits above the field; [placeholder] is the hint inside it; [hint]
/// and [where] ("In My files › Tax") form the grey line beneath. The action
/// stays disabled while the field is empty or — unless [allowSame] — still
/// equal to [initial], so Rename cannot "save" an unchanged name.
Future<String?> showSnNameDialog(
  BuildContext context, {
  required String title,
  String label = 'Name',
  String initial = '',
  String? placeholder,
  String? hint,
  String? where,
  String cta = 'Save',
  IconData? icon,
  Color? iconBg,
  Color? iconFg,
  Color? tone,
  int maxLength = 160,
  bool allowSame = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => SnNameDialog(
      title: title,
      label: label,
      initial: initial,
      placeholder: placeholder,
      hint: hint,
      where: where,
      cta: cta,
      icon: icon,
      iconBg: iconBg ?? const Color(0xFFFEF3C7),
      iconFg: iconFg ?? const Color(0xFFD97706),
      tone: tone ?? kSnTone,
      maxLength: maxLength,
      allowSame: allowSame,
    ),
  );
}

class SnNameDialog extends StatefulWidget {
  const SnNameDialog({
    super.key,
    required this.title,
    this.label = 'Name',
    this.initial = '',
    this.placeholder,
    this.hint,
    this.where,
    this.cta = 'Save',
    this.icon,
    this.iconBg = const Color(0xFFFEF3C7),
    this.iconFg = const Color(0xFFD97706),
    this.tone = kSnTone,
    this.maxLength = 160,
    this.allowSame = false,
  });
  final String title, label, initial, cta;
  final String? placeholder, hint, where;
  final IconData? icon;
  final Color iconBg, iconFg, tone;
  final int maxLength;
  final bool allowSame;

  @override
  State<SnNameDialog> createState() => _SnNameDialogState();
}

class _SnNameDialogState extends State<SnNameDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void initState() {
    super.initState();
    _c.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool get _ok {
    final v = _c.text.trim();
    return v.isNotEmpty && (widget.allowSame || v != widget.initial.trim());
  }

  void _submit() {
    if (_ok) Navigator.of(context).pop(_c.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final tone = widget.tone;
    final note = [if (widget.where != null) widget.where!, if (widget.hint != null) widget.hint!].join(' · ');
    return SnSmallDialog(
      title: widget.title,
      tone: tone,
      body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (widget.icon != null) ...[
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(color: widget.iconBg, borderRadius: BorderRadius.circular(14)),
              child: Icon(widget.icon, size: 24, color: widget.iconFg),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: dark ? snMix(tone, 0.5, Colors.white) : snMix(tone, 0.7, const Color(0xFF334155)),
                  )),
              const SizedBox(height: 5),
              TextField(
                controller: _c,
                autofocus: true,
                maxLength: widget.maxLength,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                style: const TextStyle(fontSize: 16),
                decoration: InputDecoration(
                  hintText: widget.placeholder,
                  counterText: '',
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: tone, width: 2),
                  ),
                ),
              ),
            ]),
          ),
        ]),
        if (note.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: 8, left: widget.icon != null ? 62 : 0),
            child: Text(note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant)),
          ),
      ]),
      actions: [
        SnDialogButton(label: 'Cancel', onTap: () => Navigator.of(context).pop()),
        SnDialogButton(label: widget.cta, primary: true, tone: tone, onTap: _ok ? _submit : null),
      ],
    );
  }
}

/// Ask a yes/no question in the same small dialog. Returns true on confirm.
///
/// [message] may be a String or an InlineSpan (for a bold count, say);
/// [leading] is an optional picture of the thing at stake (the bin shows the
/// item's thumbnail). [danger] paints the confirm button red.
Future<bool> showSnConfirm(
  BuildContext context, {
  required String title,
  required Object message,
  String confirmLabel = 'Delete',
  String cancelLabel = 'Cancel',
  bool danger = true,
  Color? tone,
  Widget? leading,
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final style = TextStyle(fontSize: 14, height: 1.4, color: theme.colorScheme.onSurfaceVariant);
      return SnSmallDialog(
        title: title,
        tone: tone ?? kSnTone,
        body: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (leading != null) ...[leading, const SizedBox(height: 12)],
          message is InlineSpan
              ? Text.rich(TextSpan(style: style, children: [message]))
              : Text('$message', style: style),
        ]),
        actions: [
          SnDialogButton(label: cancelLabel, onTap: () => Navigator.of(ctx).pop(false)),
          SnDialogButton(
            label: confirmLabel,
            primary: true,
            tone: danger ? kDanger : (tone ?? kSnTone),
            onTap: () => Navigator.of(ctx).pop(true),
          ),
        ],
      );
    },
  );
  return r ?? false;
}

/// The frame both small dialogs share (web `.sheet.sm` + `.nf-acts`): a
/// rounded card up to 440dp wide, title and ✕, body, a rule, then the
/// buttons right-aligned.
class SnSmallDialog extends StatelessWidget {
  const SnSmallDialog({
    super.key,
    required this.title,
    required this.body,
    required this.actions,
    this.tone = kSnTone,
  });
  final String title;
  final Widget body;
  final List<Widget> actions;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      backgroundColor: theme.colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 10, 12, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Text(title,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20),
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ]),
            const SizedBox(height: 8),
            Padding(padding: const EdgeInsets.only(right: 8), child: body),
            const SizedBox(height: 14),
            Divider(height: 1, color: theme.colorScheme.outlineVariant),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              // A Wrap, not a Row: "Delete forever" beside Cancel fits a phone
              // in English, but a larger text size or a longer label must drop
              // to a second line rather than run off the card.
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// `.nf-acts .btn` — 44dp tall, at least 96 wide; primary is filled in [tone].
class SnDialogButton extends StatelessWidget {
  const SnDialogButton({super.key, required this.label, required this.onTap, this.primary = false, this.tone = kSnTone});
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    const size = Size(96, 44);
    const text = TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700);
    if (primary) {
      return FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: tone,
          foregroundColor: Colors.white,
          disabledBackgroundColor: tone.withValues(alpha: 0.45),
          disabledForegroundColor: Colors.white,
          minimumSize: size,
          shape: shape,
          textStyle: text,
        ),
        child: Text(label),
      );
    }
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: size,
        shape: shape,
        textStyle: text,
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Text(label),
    );
  }
}
