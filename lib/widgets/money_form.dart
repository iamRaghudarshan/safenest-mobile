/// The coloured, centred form popup every Add / Edit opens in — the phone half
/// of the web's `Sheet tone={…}` (ui.tsx, `.sheet.toned` in bold.css).
///
/// The web opens each record form in the colour of the page it belongs to: a
/// gradient header with a soft white circle, field labels and focus rings in
/// the module's tone, the chosen segment and chips filled with it, and a solid
/// Save button. Here it is a centred dialog rather than a sheet from the bottom,
/// as the user approved: the module colour frames the form, and the list stays
/// visible around it.
///
/// [moneyToneTheme] does most of the work: inside the popup the theme's
/// primary IS the module colour, so a Switch, a ChoiceChip, a SegmentedButton
/// or a text field's focus ring take the tone without each call site saying so.
library;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'sn_tone.dart';

/// The theme inside a toned form: [tone] as primary, labels and focus rings in
/// it. Dark mode keeps its surfaces; only the accents change.
ThemeData moneyToneTheme(ThemeData base, Color tone) {
  final dark = base.brightness == Brightness.dark;
  final label = moneyLabelColour(base, tone);
  final r = BorderRadius.circular(10);
  final surface = base.colorScheme.surface;
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      primary: tone,
      onPrimary: Colors.white,
      secondary: tone,
      onSecondary: Colors.white,
      secondaryContainer: snMix(tone, dark ? 0.32 : 0.16, surface),
      onSecondaryContainer: dark ? Colors.white : snInk(tone),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      floatingLabelStyle: TextStyle(color: label, fontWeight: FontWeight.w700),
      focusedBorder: OutlineInputBorder(
        borderRadius: r,
        borderSide: BorderSide(color: tone, width: 2),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: tone,
      selectionHandleColor: tone,
      selectionColor: tone.withValues(alpha: 0.28),
    ),
  );
}

/// `.sheet.toned .field label` — the module colour pulled towards slate.
Color moneyLabelColour(ThemeData theme, Color tone) =>
    theme.brightness == Brightness.dark
        ? snMix(tone, 0.55, Colors.white)
        : snMix(tone, 0.7, const Color(0xFF334155));

/// Open a toned form. [builder] is the body; it may `Navigator.pop` a result.
Future<T?> showMoneyForm<T>(
  BuildContext context, {
  required Color tone,
  required String title,
  String? subtitle,
  IconData? icon,
  List<Widget> headerActions = const [],
  required WidgetBuilder builder,
}) {
  return showDialog<T>(
    context: context,
    builder: (ctx) => MoneyFormDialog(
      tone: tone,
      title: title,
      subtitle: subtitle,
      icon: icon,
      headerActions: headerActions,
      child: Builder(builder: builder),
    ),
  );
}

/// The popup frame: gradient header, scrolling toned body.
class MoneyFormDialog extends StatelessWidget {
  const MoneyFormDialog({
    super.key,
    required this.tone,
    required this.title,
    required this.child,
    this.subtitle,
    this.icon,
    this.headerActions = const [],
    this.padding = const EdgeInsets.fromLTRB(18, 16, 18, 18),
  });

  final Color tone;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final List<Widget> headerActions;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      backgroundColor: theme.colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoneyFormHeader(
              tone: tone,
              title: title,
              subtitle: subtitle,
              icon: icon,
              actions: headerActions,
            ),
            Flexible(
              child: Theme(
                data: moneyToneTheme(theme, tone),
                child: SingleChildScrollView(padding: padding, child: child),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// `.sheet.toned .sheet-head` — the gradient strip with the title and ✕.
class MoneyFormHeader extends StatelessWidget {
  const MoneyFormHeader({
    super.key,
    required this.tone,
    required this.title,
    this.subtitle,
    this.icon,
    this.actions = const [],
  });
  final Color tone;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: const Alignment(-1, -0.4),
          end: const Alignment(1, 0.4),
          colors: [snMix(tone, 0.88, Colors.black), tone, snMix(tone, 0.7, Colors.white)],
          stops: const [0, 0.6, 1],
        ),
      ),
      child: Stack(children: [
        const Positioned(right: -30, top: -50, child: SnHeaderCircle(size: 140, opacity: 0.12)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            if (icon != null) ...[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: Colors.white),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 18, height: 1.2, fontWeight: FontWeight.w800)),
                if (subtitle != null)
                  Text(subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 12.5)),
              ]),
            ),
            for (final a in actions) a,
            const SizedBox(width: 4),
            MoneyHeaderButton(
              icon: Icons.close_rounded,
              tooltip: 'Close',
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ]),
        ),
      ]),
    );
  }
}

/// A frosted 40dp icon button for the form header (`.sheet-x`).
class MoneyHeaderButton extends StatelessWidget {
  const MoneyHeaderButton({super.key, required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Tooltip(
          message: tooltip,
          child: Material(
            color: Colors.white.withValues(alpha: 0.18),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 20, color: Colors.white)),
            ),
          ),
        ),
      );
}

/// A field caption in the module's tone (`.sheet.toned .field label`).
class MoneyLabel extends StatelessWidget {
  const MoneyLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 7),
      child: Row(children: [
        Expanded(
          child: Text(text,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.1,
                color: moneyLabelColour(theme, theme.colorScheme.primary),
              )),
        ),
        ?trailing,
      ]),
    );
  }
}

/// `.segment` with the chosen button filled in the tone.
class MoneySegment<T> extends StatelessWidget {
  const MoneySegment({super.key, required this.options, required this.value, required this.onChanged});
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        for (final o in options)
          Expanded(
            child: Semantics(
              button: true,
              selected: o.$1 == value,
              child: Material(
                color: o.$1 == value ? tone : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onChanged(o.$1),
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    child: Text(o.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: o.$1 == value ? Colors.white : theme.colorScheme.onSurfaceVariant,
                        )),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// A tappable chip filled with [colour] (default: the tone) when chosen —
/// `.exp-catbtn` / `.sheet.toned .chip.on`.
class MoneyChip extends StatelessWidget {
  const MoneyChip({super.key, required this.label, required this.selected, required this.onTap, this.leading, this.colour});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? leading;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = colour ?? theme.colorScheme.primary;
    return Material(
      color: selected ? c : snMix(c, 0.07, theme.colorScheme.surface),
      shape: StadiumBorder(side: BorderSide(color: selected ? c : snMix(c, 0.28, theme.colorScheme.outlineVariant))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (leading != null) ...[Text(leading!, style: const TextStyle(fontSize: 14)), const SizedBox(width: 6)],
            Text(label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : theme.colorScheme.onSurface,
                )),
          ]),
        ),
      ),
    );
  }
}

/// The solid Save button in the tone (`.sheet.toned > .btn.block`).
class MoneySaveButton extends StatelessWidget {
  const MoneySaveButton({super.key, required this.label, required this.onPressed, this.busy = false});
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final tone = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        boxShadow: onPressed == null
            ? null
            : [BoxShadow(color: tone.withValues(alpha: 0.45), blurRadius: 18, offset: const Offset(0, 8), spreadRadius: -8)],
      ),
      child: FilledButton(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: tone,
          foregroundColor: Colors.white,
          disabledBackgroundColor: tone.withValues(alpha: 0.5),
          disabledForegroundColor: Colors.white,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        child: busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            : Text(label),
      ),
    );
  }
}

/// `.sheet > .btn.danger.block` — white with a red outline.
class MoneyDangerButton extends StatelessWidget {
  const MoneyDangerButton({super.key, required this.label, required this.onPressed, this.icon = Icons.delete_outline_rounded});
  final String label;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          foregroundColor: kDanger,
          side: const BorderSide(color: Color(0xFFFECACA)),
          minimumSize: const Size.fromHeight(46),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
      );
}

/// The red box a form shows when a save is refused.
class MoneyError extends StatelessWidget {
  const MoneyError(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final err = Theme.of(context).colorScheme.error;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: err.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(kRadiusSm),
        border: Border.all(color: err.withValues(alpha: 0.4)),
      ),
      child: Row(children: [
        Icon(Icons.error_outline, color: err, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: TextStyle(color: err, fontWeight: FontWeight.w600))),
      ]),
    );
  }
}
