// A field that opens a searchable list (the card's bank, 17 Dec 2026).
// Typing narrows the list; a name that is not on it can still be used; a
// chosen value can be removed. The web's SearchSelect in Cards.tsx is the
// same control.
import 'package:flutter/material.dart';

/// What the sheet returns: [value] null with [cleared] true means "remove".
class _Picked {
  const _Picked(this.value, {this.cleared = false});
  final String? value;
  final bool cleared;
}

class SearchPickField extends StatelessWidget {
  const SearchPickField({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.title = 'Select',
    this.placeholder = 'Select',
    this.tone,
  });

  final String? value;
  final List<String> options;
  final ValueChanged<String?> onChanged;
  final String title;
  final String placeholder;
  final Color? tone;

  Future<void> _open(BuildContext context) async {
    final got = await showModalBottomSheet<_Picked>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SearchSheet(title: title, options: options, value: value, tone: tone),
    );
    if (got == null) return;
    onChanged(got.cleared ? null : got.value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final has = (value ?? '').isNotEmpty;
    return InkWell(
      key: const ValueKey('search-pick'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => _open(context),
      child: InputDecorator(
        decoration: const InputDecoration(isDense: true, suffixIcon: Icon(Icons.expand_more_rounded)),
        child: Text(has ? value! : placeholder,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 15, color: has ? scheme.onSurface : scheme.onSurfaceVariant)),
      ),
    );
  }
}

class _SearchSheet extends StatefulWidget {
  const _SearchSheet({required this.title, required this.options, this.value, this.tone});
  final String title;
  final List<String> options;
  final String? value;
  final Color? tone;

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needle = _q.text.trim().toLowerCase();
    final list = needle.isEmpty
        ? widget.options
        : widget.options.where((o) => o.toLowerCase().contains(needle)).toList();
    final typed = _q.text.trim();
    final extra = typed.isNotEmpty && !widget.options.any((o) => o.toLowerCase() == needle) ? typed : null;
    final tone = widget.tone ?? Theme.of(context).colorScheme.primary;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const ValueKey('search-pick-query'),
              controller: _q,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Type to search'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (list.length == 1) Navigator.pop(context, _Picked(list.first));
                if (list.isEmpty && extra != null) Navigator.pop(context, _Picked(extra));
              },
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView(children: [
              for (final o in list)
                ListTile(
                  dense: true,
                  title: Text(o),
                  trailing: o == widget.value ? Icon(Icons.check_rounded, color: tone) : null,
                  onTap: () => Navigator.pop(context, _Picked(o)),
                ),
              if (extra != null)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.add_rounded),
                  title: Text('Use "$extra"'),
                  onTap: () => Navigator.pop(context, _Picked(extra)),
                ),
              if (list.isEmpty && extra == null)
                const Padding(padding: EdgeInsets.all(16), child: Text('No bank matches')),
              if ((widget.value ?? '').isNotEmpty)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.close_rounded),
                  title: const Text('Remove'),
                  onTap: () => Navigator.pop(context, const _Picked(null, cleared: true)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
