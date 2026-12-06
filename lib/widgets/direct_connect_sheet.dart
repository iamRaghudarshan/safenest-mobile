/// "You're on the same network as your SafeNest computer. Connect directly?"
///
/// Asked once per visit to the home Wi-Fi (unless the answer is remembered),
/// and only AFTER the computer has proven it is this account's own — see
/// connect_route.dart. The question is never about safety; by the time it is
/// asked, the direct route is known to be the real computer. It is about the
/// person's preference, which is why "Remember my choice" turns into the
/// Profile setting rather than living anywhere hidden.
library;

import 'package:flutter/material.dart';

import '../connect_route.dart';
import '../session.dart';
import '../theme.dart';
import 'sn_name_dialog.dart';
import 'sn_tone.dart';

String directModeLabel(DirectMode m) => switch (m) {
      DirectMode.ask => 'Ask',
      DirectMode.always => 'Always',
      DirectMode.never => 'Never',
    };

/// The Profile connection row.
String connectionStatusText(Session s) => s.connectedDirectly
    ? 'Connected directly (home Wi-Fi)'
    : 'Connected over the internet';

/// Show the question. Returns the answer; the x (or tapping outside) is
/// "Keep using internet" for this visit, never null — null is reserved for
/// "could not ask at all", which the Session treats differently.
Future<DirectAnswer> showDirectConnectSheet(BuildContext context) async {
  final r = await showDialog<DirectAnswer>(
    context: context,
    builder: (_) => const DirectConnectSheet(),
  );
  return r ?? const DirectAnswer(connect: false);
}

class DirectConnectSheet extends StatefulWidget {
  const DirectConnectSheet({super.key});

  @override
  State<DirectConnectSheet> createState() => _DirectConnectSheetState();
}

class _DirectConnectSheetState extends State<DirectConnectSheet> {
  bool _remember = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = TextStyle(
        fontSize: 14, height: 1.4, color: theme.colorScheme.onSurfaceVariant);
    return SnSmallDialog(
      title: 'Connect directly?',
      tone: kSnTone,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: kOk.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.wifi_rounded, color: kOk, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                "You're on the same network as your SafeNest computer. "
                'Connect directly? Faster, and works without internet.',
                style: style,
              ),
            ),
          ]),
          const SizedBox(height: 10),
          InkWell(
            key: const Key('direct-remember'),
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _remember = !_remember),
            child: Row(children: [
              Checkbox(
                value: _remember,
                onChanged: (v) => setState(() => _remember = v ?? false),
              ),
              Text('Remember my choice',
                  style: TextStyle(
                      fontSize: 14, color: theme.colorScheme.onSurface)),
            ]),
          ),
        ],
      ),
      actions: [
        SnDialogButton(
          label: 'Keep using internet',
          onTap: () => Navigator.of(context)
              .pop(DirectAnswer(connect: false, remember: _remember)),
        ),
        SnDialogButton(
          label: 'Connect directly',
          primary: true,
          onTap: () => Navigator.of(context)
              .pop(DirectAnswer(connect: true, remember: _remember)),
        ),
      ],
    );
  }
}
