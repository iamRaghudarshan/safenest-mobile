/// One list and one sheet, for all seven record modules.
///
/// WHAT WAS MISSING, and it was most of the screen: you could add a record and
/// long-press to delete one, and that was all. There was no way to EDIT
/// anything, no filter, and no way to mark a card or a loan paid. Every web
/// screen does all four — tap a row, a sheet opens filled in, save or delete
/// from inside it — so the phone was not a smaller version of the web app, it
/// was a much emptier one.
///
/// A SHEET, not a pushed page, because that is what the web app uses and because
/// on a phone a sheet keeps the list visible behind it. Add and edit are the
/// same sheet: an empty one is an add, a filled one is an edit, and having two
/// would mean fixing every field twice.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';

import '../alarms.dart';
import '../api.dart';
import '../modules.dart';
import '../dates.dart';
import '../offline/autosync.dart';
import '../offline/notice.dart';
import '../offline/records.dart';
import '../offline/sync.dart';
import '../masters.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets/bold_empty.dart';
import '../widgets/brand_button.dart';
import '../widgets/card_face.dart';
import '../widgets/expense_calendar.dart';
import '../widgets/master_picker.dart';
import '../widgets/money_banner.dart';
import '../widgets/money_form.dart';
import '../widgets/pill.dart';
import '../widgets/skeleton.dart';
import '../widgets/sn_banner.dart';
import '../widgets/sn_menu.dart';
import '../widgets/sn_name_dialog.dart';
import '../widgets/search_pick.dart';
import '../card_filters.dart';
import '../widgets/card_wallet.dart';
import '../widgets/sn_pickers.dart';
import '../widgets/smart_tips.dart';
import '../widgets/cards_overview.dart';

/// Credit cards in the order the tabs ask (web Cards.tsx `orderCards`).
/// 'due': unpaid bills by days left, paid ones last. 'free': the most free
/// days first, the card to spend on today. Ties keep the server's order.
List<Map<String, dynamic>> orderCardRows(List<Map<String, dynamic>> rows, String order) {
  int? n(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
  final idx = [for (var i = 0; i < rows.length; i++) i];
  int dueKey(Map<String, dynamic> c) {
    final paid = c['paid_this_month'] == true || c['paid'] == true;
    return (paid ? 1000000 : 0) + (n(c['days_left'] ?? c['days_until']) ?? 0);
  }
  idx.sort((a, b) {
    final ra = rows[a], rb = rows[b];
    final c = order == 'free'
        ? (n(rb['free_days']) ?? -1).compareTo(n(ra['free_days']) ?? -1)
        : dueKey(ra).compareTo(dueKey(rb));
    return c != 0 ? c : a.compareTo(b);
  });
  return [for (final i in idx) rows[i]];
}

class ModuleListScreen extends StatefulWidget {
  const ModuleListScreen({
    super.key,
    required this.spec,
    this.embedded = false,
    this.initialRows,
    this.openId,
    this.startNew = false,
  });
  final ModuleSpec spec;

  /// Open the Add form as soon as the list has loaded — a Home shortcut such
  /// as "Add spend" lands on the form, not on a list to find + in.
  final bool startNew;

  /// A record to open as soon as the list has loaded — set when a search
  /// result is tapped, so the tap lands on the thing found and not on a list
  /// the person must search a second time.
  final int? openId;

  /// True when this IS a tab rather than a screen pushed on top of one — a tab
  /// with a back arrow is a tab that looks broken.
  final bool embedded;

  /// Rows to start from instead of fetching, so a test can lay the screen and
  /// its sheet out without a server. Same device the Dashboard uses; the forms
  /// grew from four fields to seven and nothing here could be laid out to check
  /// whether they still fit a small phone.
  final List<Map<String, dynamic>>? initialRows;

  @override
  State<ModuleListScreen> createState() => _ModuleListScreenState();
}

class _ModuleListScreenState extends State<ModuleListScreen> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  ApiError? _err;
  String _filter = '';

  /// Expenses: the month on the calendar (first of it), and the live rows the
  /// day popup re-reads after each save so it never shows a stale day.
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  final ValueNotifier<List<Map<String, dynamic>>> _live = ValueNotifier(const []);

  /// True when the computer could not be reached and this list is what the
  /// phone last saw. Shown, never hidden: figures presented as current when
  /// they are a week old are worse than an error message.
  bool _fromCache = false;
  DateTime? _asOf;
  CacheReason? _why;
  String? _whyDetail;
  // Reminders/to-dos: false shows the PENDING list, true the COMPLETED one. They
  // are separate views — a finished reminder leaves the page rather than sinking
  // to the bottom of it.
  bool _showCompleted = false;

  /// Whether we've already asked the OS for notification permission this run —
  /// static so opening Reminders repeatedly does not re-prompt. Local alarms are
  /// dropped silently without it, so this is the fix for "reminders don't ring".
  static bool _askedAlarmPermission = false;

  /// Only Expenses is a calendar: it is the one module where "what did a day
  /// cost" is a question, and it has a real date to hang a grid on. As on the
  /// web, it IS the page — the latest entries sit under it instead of a list.
  bool get _hasCalendar => widget.spec.key == 'expenses';

  /// Cards and loans can be marked paid; the others have no such idea.
  /// The card `/api/cards/overview` says to spend on today.
  int? _bestCardId;

  /// Due soonest ('due') or Most free days ('free'); kept between visits.
  String _cardOrder = 'due';

  void _setCardOrder(String v) {
    setState(() => _cardOrder = v);
    SharedPreferences.getInstance().then((p) => p.setString('cards.order', v));
  }

  /// Cards: bill / bank / card type / validity filters and group by bank.
  /// The search box feeds [CardFilter.query]. Group by bank is kept between
  /// visits; the filters are not, so a card is never hidden by last week's.
  CardFilter _cardFilter = CardFilter.none;
  bool _cardGroup = false;

  void _setCardGroup(bool v) {
    setState(() => _cardGroup = v);
    SharedPreferences.getInstance().then((p) => p.setBool('cards.group', v));
  }

  bool get _cardFiltering => _filter.isNotEmpty || _cardFilter.active;

  bool get _payable => widget.spec.key == 'cards' || widget.spec.key == 'loans';

  /// Reminders and to-dos can be ticked off, and could not be from this app at
  /// all. Both have had a /toggle endpoint since the beginning; nothing here
  /// called it, so the only way to finish something was to delete it — which
  /// also threw away the record that it had ever been done.
  bool get _tickable =>
      widget.spec.key == 'reminders' || widget.spec.key == 'todos';

  int get _pendingCount => _rows.where((r) => !_isDone(r)).length;
  int get _doneCount => _rows.where((r) => _isDone(r)).length;

  /// Done, for whichever of the two it is. Reminders carry is_done (0/1) and
  /// to-dos carry status ('pending'/'done'); they are not the same field and
  /// there is no third thing to fall back on.
  bool _isDone(Map<String, dynamic> r) =>
      r['is_done'] == 1 || r['is_done'] == true || r['status'] == 'done';

  @override
  void initState() {
    super.initState();
    if (widget.spec.key == 'cards') {
      SharedPreferences.getInstance().then((p) {
        final v = p.getString('cards.order');
        if (mounted && (v == 'due' || v == 'free')) setState(() => _cardOrder = v!);
        if (mounted && p.getBool('cards.group') == true) setState(() => _cardGroup = true);
      });
    }
    if (widget.initialRows != null) {
      _rows = widget.initialRows!;
      _live.value = _rows;
      _loading = false;
      return;
    }
    _load();
  }

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // Through the offline layer: it fetches when the computer is reachable
      // and falls back to what this phone last saw when it is not, with
      // anything typed offline already applied on top.
      final loaded = await context.read<OfflineRecords>().list(
        context.read<Session>().api,
        widget.spec.key,
      );
      // GONE BY THE TIME IT ANSWERED. The fetch is slow by design — it waits on
      // the computer being reachable before falling back to the cache — so
      // leaving the list before it lands is ordinary, not an edge case. Without
      // the guard the state object is dead and setState throws into the zone,
      // which surfaced as one run in nine of the whole test suite failing
      // somewhere else entirely.
      //
      // IT GUARDS THE setState, NOT THE WHOLE METHOD. Returning here instead
      // would also skip the alarm sync below, and that has to happen whether
      // or not the list is still on screen: its job is to stop a reminder
      // deleted on the computer from still going off on the phone, and
      // "the user navigated away while it loaded" is no reason to keep ringing.
      _rows = loaded.rows;
      if (mounted) _live.value = _rows;
      if (mounted) {
        setState(() {
          _fromCache = loaded.fromCache;
          _asOf = loaded.asOf;
          _why = loaded.why;
          _whyDetail = loaded.detail;
          _loading = false;
          _err = null;
        });
        _openTarget();
      }
      // ALARMS FOLLOW THE SERVER. Re-scheduled from the rows just fetched, so
      // a reminder deleted or re-timed on the computer stops ringing here —
      // otherwise the phone keeps a schedule set days ago and goes off for
      // something already done, which is how people learn to ignore it.
      //
      // Only for reminders, and never blocking the list: an alarm that could
      // not be scheduled must not stop somebody seeing what is due.
      if (widget.spec.key == 'reminders') {
        // Ask for notification permission the first time reminders are seen, not
        // only from a settings toggle almost nobody finds — without it the OS
        // silently drops every alarm we schedule, which IS "reminders don't
        // notify". Once per session; then schedule from the fetched rows.
        unawaited(() async {
          try {
            if (!_askedAlarmPermission) {
              _askedAlarmPermission = true;
              await Alarms.instance.requestPermission();
            }
            await Alarms.instance.syncFrom(_rows);
          } catch (_) {
            /* best effort; the in-app bell still lists it */
          }
        }());
      }
    } on ApiError catch (e) {
      // Same reasoning as above: a failure can arrive after the screen has
      // gone just as easily as a success can.
      if (!mounted) return;
      setState(() {
        _err = e;
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _shown {
    if (widget.spec.key == 'cards') {
      return filterCards(orderCardRows(_rows, _cardOrder), _cardFilter.copyWith(query: _filter));
    }
    var out = _rows;
    if (_filter.isNotEmpty) {
      final q = _filter.toLowerCase();
      out = _rows.where((r) {
        // Searches every field rather than just the title: looking for "HDFC"
        // should find a card whose bank it is, even though the row is titled by
        // something else.
        return r.values.any((v) => '$v'.toLowerCase().contains(q));
      }).toList();
    }
    if (widget.spec.key == 'cards') return orderCardRows(out, _cardOrder);
    if (!_tickable) return out;

    // Pending and Completed are separate views. Only the chosen half is shown —
    // "what is still outstanding" is the question the pending list answers, and a
    // reminder you have dealt with should be off it.
    out = out.where((r) => _isDone(r) == _showCompleted).toList();

    // Finished things sink, and what is late rises. The server returns reminders
    // in is_done then due_date order and to-dos in status then due_date order,
    // which is close — but a list you have been ticking through redraws with the
    // done ones still sitting where they were until the next reload, and the
    // item you just completed staying at the top reads as the tap not working.
    final sorted = [...out];
    sorted.sort((a, b) {
      final da = _isDone(a), db = _isDone(b);
      if (da != db) return da ? 1 : -1;
      final ka = a['days'] is num ? (a['days'] as num).toInt() : 1 << 30;
      final kb = b['days'] is num ? (b['days'] as num).toInt() : 1 << 30;
      return ka.compareTo(kb);
    });
    return sorted;
  }

  String _money(dynamic v) {
    final n = v is num ? v : num.tryParse('${v ?? ''}');
    if (n == null) return '';
    return NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    ).format(n);
  }


  bool _openedTarget = false;

  /// Opens [widget.openId] once, after the first load that contains it.
  void _openTarget() {
    if (widget.startNew && !_openedTarget && mounted) {
      _openedTarget = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSheet();
      });
      return;
    }
    final id = widget.openId;
    if (id == null || _openedTarget || !mounted) return;
    _openedTarget = true;
    for (final r in _rows) {
      if ('${r['id']}' == '$id') {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openSheet(r);
        });
        return;
      }
    }
  }

  Future<void> _openSheet([Map<String, dynamic>? existing]) async {
    // Object? and NOT bool. The sheet answers `true` when the computer took the
    // record and `'queued'` when it is being held on this phone, and a route
    // typed <bool> cannot carry the second one -- it arrived as null, so
    // `saved == true` was false, the list never reloaded, and a record saved
    // offline simply did not appear. It was queued correctly the whole time;
    // nothing showed it. Reported as "saving offline does not work".
    // Expenses add and edit through the day popup, as on the web: one place
    // for a date's entries rather than a second, different form.
    if (_hasCalendar) {
      final d = existing == null ? null : parseDate('${existing[widget.spec.dateField] ?? ''}');
      return _openDay(d ?? _defaultDay(), editing: existing);
    }
    final s = widget.spec;
    final title = '${existing?[s.titleField] ?? ''}'.trim();
    final saved = await showMoneyForm<Object?>(
      context,
      tone: _tone,
      icon: s.icon,
      title: existing == null ? 'Add to ${s.label}' : (title.isEmpty ? 'Edit' : 'Edit $title'),
      subtitle: existing == null ? s.blurb : s.label,
      builder: (_) => _RecordSheet(spec: s, existing: existing, tone: _tone),
    );
    if (saved == null || saved == false) return;
    _afterWrite(saved == 'queued', existing == null ? 'Added' : 'Saved');
  }

  /// The module's colour, as the skin paints it (web `--mod`).
  Color get _tone => _hasCalendar ? kExpenseTone : context.skin.module(widget.spec.key);

  bool get _isThisMonth {
    final n = DateTime.now();
    return _month.year == n.year && _month.month == n.month;
  }

  /// A tip drawn from the records, above the list: which loan to pay off
  /// first, or which card to use today. Hidden while searching.
  Widget? get _tip {
    if (_filter.isNotEmpty || _cardFilter.active) return null;
    final api = context.read<Session>().api;
    Future<Map<String, dynamic>> get(String path) async =>
        Map<String, dynamic>.from(await api.get(path) as Map);
    switch (widget.spec.key) {
      case 'loans':
        return PayoffOrder(
          key: const ValueKey('payoff-order'),
          load: () => get('/api/loans/plan'),
          version: _rows,
          onOpen: (id) {
            final r = _rows.where((x) => '${x['id']}' == '$id');
            if (r.isNotEmpty) _openSheet(r.first);
          },
        );
      case 'cards':
        // Design of 15 Dec 2026 (same as the web): Use today, Pay next, then
        // the cards, each carrying its own dates and free days.
        Map<String, dynamic>? row(int id) {
          final r = _rows.where((x) => '${x['id']}' == '$id');
          return r.isEmpty ? null : r.first;
        }
        return CardsOverview(
          key: const ValueKey('cards-overview-host'),
          load: () => get('/api/cards/overview'),
          rows: [for (final r in _rows) Map<String, dynamic>.from(r)],
          version: _rows,
          onPay: (id) {
            final r = row(id);
            if (r != null) _pay(r, paid: true);
          },
          onOpen: (id) {
            final r = row(id);
            if (r != null) _openSheet(r);
          },
          onBest: (id) {
            if (mounted && id != _bestCardId) setState(() => _bestCardId = id);
          },
        );
    }
    return null;
  }

  /// Today on this month, otherwise the 1st of the month on screen (web: the
  /// banner's Add entry).
  DateTime _defaultDay() {
    final n = DateTime.now();
    return n.year == _month.year && n.month == _month.month
        ? DateTime(n.year, n.month, n.day)
        : _month;
  }

  Future<void> _openDay(DateTime day, {Map<String, dynamic>? editing}) {
    return showExpenseDayPopup(
      context,
      date: day,
      rows: _live,
      editing: editing,
      onSave: _saveExpense,
      onDelete: (r) => _remove(r, reload: true),
      suggestCategory: (note) async {
        final r = await context.read<Session>().api.get('/api/expenses/suggest', {'note': note});
        final s = r is Map ? r['suggestion'] : null;
        return s is Map && '${s['category'] ?? ''}'.isNotEmpty ? '${s['category']}' : null;
      },
      // The user's own expense categories (Masters), with their emoji; income
      // has no master list, so it keeps the web's fixed chips.
      categoryBuilder: (ctx, kind, value, onChanged) => kind == 'income'
          ? _IncomeCategories(value: value, onChanged: onChanged)
          : MasterPicker(
              key: const ValueKey('exp-cat-master'),
              type: 'expense_category',
              label: 'Category',
              value: value,
              onChanged: onChanged,
            ),
    );
  }

  Future<String?> _saveExpense(Map<String, dynamic> body, Map<String, dynamic>? existing) async {
    try {
      final where = await context.read<OfflineRecords>().save(
        context.read<Session>().api,
        'expenses',
        id: existing == null ? null : (existing['id'] as num).toInt(),
        body: body,
        baseUpdatedAt: '${existing?['updated_at'] ?? ''}'.isEmpty ? null : '${existing!['updated_at']}',
      );
      await _load();
      _afterWrite(
        where == Saved.queued,
        existing != null ? 'Entry updated' : '${body['kind'] == 'income' ? 'Income' : 'Expense'} added',
        reload: false,
      );
      return null;
    } on ApiError catch (e) {
      return e.message;
    }
  }

  /// Delete one record, through the offline layer. Returns the refusal, if any.
  Future<String?> _remove(Map<String, dynamic> row, {bool reload = true}) async {
    try {
      final where = await context.read<OfflineRecords>().remove(
        context.read<Session>().api,
        widget.spec.key,
        (row['id'] as num).toInt(),
      );
      if (reload) await _load();
      _afterWrite(where == Saved.queued, 'Deleted', reload: false);
      return null;
    } on ApiError catch (e) {
      return e.message;
    }
  }

  /// Confirm, then delete — the row's ⋮ menu.
  Future<void> _confirmDelete(Map<String, dynamic> row) async {
    final s = widget.spec;
    final name = '${row[s.titleField] ?? ''}'.trim();
    final ok = await showSnConfirm(
      context,
      title: 'Delete this?',
      message: '${name.isEmpty ? 'This record' : '“$name”'} is removed from your computer as well.',
      tone: _tone,
    );
    if (!ok || !mounted) return;
    final err = await _remove(row);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  /// After any write: reload, and say where it went. Two different promises,
  /// and they must not read the same — "Saved" when the computer has it,
  /// something that mentions this phone when it does not.
  void _afterWrite(bool queued, String done, {bool reload = true}) {
    if (reload) _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(queued ? 'Saved on this phone — send it with Sync' : done),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: queued ? 4 : 2),
      ),
    );
    if (queued) {
      // The badge and the Home banner both read this, so refresh it now rather
      // than leaving them a count behind until something else happens to look.
      unawaited(context.read<SyncService>().refreshPending());
      // AND IT GOES UP BY ITSELF. Before this, anything saved with the computer
      // away sat in the queue until somebody opened the Sync screen and pressed
      // the button — the snackbar above said as much, and it should not have
      // had to.
      context.read<AutoSync>().somethingQueued();
    }
  }

  /// The tinted badges on a row: when it is due, whether it is paid, how
  /// urgent it is. Transcribed from format.ts::dueLabel, which the web list uses
  /// for exactly the same job — same wording, same thresholds, same tones, so a
  /// reminder reading "2d overdue" in red on the laptop reads the same here.
  List<Widget> _badges(
    Map<String, dynamic> r,
    int? days,
    bool late,
    bool done,
  ) {
    final out = <Widget>[];

    if (_payable) {
      final paid = r['paid_this_month'] == true;
      out.add(
        Pill(
          paid ? 'Paid this month' : 'Not paid',
          tone: paid ? PillTone.ok : PillTone.warn,
          icon: paid ? Icons.check_circle_outline : Icons.schedule,
        ),
      );
    }

    // A finished thing needs no urgency badge; saying "3d overdue" next to
    // something already ticked off is just wrong.
    if (!done && days != null) {
      if (days < 0) {
        out.add(
          Pill(
            '${days.abs()}d overdue',
            tone: PillTone.danger,
            icon: Icons.priority_high,
          ),
        );
      } else if (days == 0) {
        out.add(
          const Pill(
            'Due today',
            tone: PillTone.danger,
            icon: Icons.today_outlined,
          ),
        );
      } else if (days == 1) {
        out.add(const Pill('Due tomorrow', tone: PillTone.warn));
      } else if (days <= 7) {
        out.add(Pill('In $days days', tone: PillTone.warn));
      }
      // Beyond a week is not news, and a row of grey pills on everything makes
      // the coloured ones stop meaning anything.
    }

    if (!done && '${r['time_fmt'] ?? ''}'.isNotEmpty) {
      out.add(
        Pill(
          '${r['time_fmt']}',
          tone: PillTone.brand,
          icon: Icons.notifications_active_outlined,
        ),
      );
    }

    if (widget.spec.key == 'todos' && !done) {
      final p = '${r['priority'] ?? ''}';
      if (p == 'high') {
        out.add(const Pill('High', tone: PillTone.danger));
      } else if (p == 'low') {
        out.add(const Pill('Low', tone: PillTone.muted));
      }
      // 'medium' is the default and the common case — a badge on nearly every
      // row is noise, not information.
    }

    final rec = '${r['recurrence'] ?? 'none'}';
    if (rec != 'none' && rec.isNotEmpty && rec != 'null') {
      out.add(
        Pill(prettyChoice(rec), tone: PillTone.muted, icon: Icons.repeat),
      );
    }

    return out;
  }

  Future<void> _pay(Map<String, dynamic> row, {required bool paid}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<Session>().api.post(
        '/api/${widget.spec.key}/${row['id']}/${paid ? 'pay' : 'unpay'}',
        {},
      );
      _load();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _toggle(Map<String, dynamic> row) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<Session>().api.post(
        '/api/${widget.spec.key}/${row['id']}/toggle',
        {},
      );
      _load();
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = _body(context);
    return SnStatusBand(
      colours: _bannerColours,
      child: Scaffold(
      floatingActionButton: _fab(context),
      // The banner IS the header (web `.mod-band`): name, the figures that
      // matter for this module, and Add. It scrolls away with the list rather
      // than holding a third of a small phone's height for ever.
      body: SafeArea(
        bottom: false,
        child: NestedScrollView(
          headerSliverBuilder: (_, _) => [SliverToBoxAdapter(child: _banner(context))],
          body: body,
        ),
      ),
      ),
    );
  }

  SnBannerColours get _bannerColours =>
      _hasCalendar ? SnBannerColours.expenses : SnBannerColours.fromTone(_tone);

  /// `.mod-band` / `.exp-band` — the module's coloured banner.
  Widget _banner(BuildContext context) {
    final s = widget.spec;
    final onBack = widget.embedded ? null : () => Navigator.of(context).maybePop();
    if (_hasCalendar) {
      final t = expenseMonthTotals(
        _rows,
        month: _month,
        dateField: s.dateField ?? 'txn_date',
        amountField: s.amountField ?? 'amount',
      );
      return SnModuleBanner(
        key: const ValueKey('module-banner'),
        bleed: true,
        title: s.label,
        icon: Icons.account_balance_wallet_outlined,
        subtitle: 'Tap any day to add or see entries',
        colours: SnBannerColours.expenses,
        onBack: onBack,
        onNew: () => _openDay(_defaultDay()),
        newLabel: 'Add entry',
        stats: expenseBannerStats(t),
        bottom: ExpenseMonthBar(month: _month, onChanged: (m) => setState(() => _month = m)),
      );
    }
    final info = moduleBannerInfo(s.key, _rows);
    return SnModuleBanner(
      key: const ValueKey('module-banner'),
      bleed: true,
      title: s.label,
      icon: s.icon,
      subtitle: info.subtitle,
      colours: SnBannerColours.fromTone(_tone),
      onBack: onBack,
      onNew: () => _openSheet(),
      newLabel: 'Add',
      stats: info.stats,
      // Search only once there is enough to search through; on a short list
      // the field is just height.
      searchHint: s.key == 'cards' ? 'Search name, bank or last 4 digits' : 'Search ${s.label.toLowerCase()}',
      onSearchChanged: _rows.length > 5 || (s.key == 'cards' && _rows.length > 1) ? (v) => setState(() => _filter = v.trim()) : null,
    );
  }

  Widget _fab(BuildContext context) {
    final s = widget.spec;
    return Container(
      width: 58,
      height: 58,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        // In the MODULE's colour: the Add button on Expenses is orange like
        // its banner, not the app's blue.
        gradient: boldFill(_tone),
        boxShadow: [
          BoxShadow(
            color: _tone.withValues(alpha: 0.40),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: Semantics(
          button: true,
          label: 'Add to ${s.label}',
          child: Tooltip(
            message: 'Add to ${s.label}',
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => _openSheet(),
              child: const Icon(Icons.add, size: 30, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }

  void _clearCardFilters() => setState(() => _cardFilter = CardFilter.none);

  /// A Filters button (with how many are set) that opens one sheet holding
  /// every filter, Group by bank and Reset; what is set shows as removable
  /// chips beside it, with Reset all. Search stays in the banner.
  Widget _cardFilterBar(ThemeData theme, int shown) {
    final f = _cardFilter;
    final cs = theme.colorScheme;
    const pink = Color(0xFFDB2777);
    String label(List<(String, String)> opts, String v) => opts.firstWhere((o) => o.$1 == v, orElse: () => (v, v)).$2;
    final tags = <(String, CardFilter)>[
      if (f.bill.isNotEmpty) (label(kBillFilters, f.bill), f.copyWith(bill: '')),
      if (f.bank.isNotEmpty) (f.bank, f.copyWith(bank: '')),
      if (f.network.isNotEmpty) (f.network, f.copyWith(network: '')),
      if (f.expiry.isNotEmpty) (label(kExpiryFilters, f.expiry), f.copyWith(expiry: '')),
    ];
    final setCount = f.pickers;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            key: const ValueKey('cards-filters'),
            onPressed: _openCardFilters,
            icon: const Icon(Icons.tune, size: 18),
            label: Text(setCount > 0 ? 'Filters · $setCount' : 'Filters'),
            style: OutlinedButton.styleFrom(
              foregroundColor: setCount > 0 || _cardGroup ? pink : cs.onSurface,
              side: BorderSide(color: setCount > 0 || _cardGroup ? pink : cs.outlineVariant),
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          for (final (t, without) in tags)
            InputChip(
              key: ValueKey('cards-tag-$t'),
              label: Text(t),
              visualDensity: VisualDensity.compact,
              onDeleted: () => setState(() => _cardFilter = without),
              onPressed: _openCardFilters,
            ),
          if (_cardFiltering) ...[
            Text('$shown of ${_rows.length}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            TextButton(
              key: const ValueKey('cards-clear'),
              onPressed: _clearCardFilters,
              style: TextButton.styleFrom(foregroundColor: pink, visualDensity: VisualDensity.compact),
              child: const Text('Reset all'),
            ),
          ],
        ],
      ),
    );
  }

  /// The Filters sheet: Bill, Bank, Card type, Valid thru as chips with
  /// counts, Group by bank, then Reset and "Show N cards". Filters apply as
  /// they are tapped, so the count on the button is always the truth.
  Future<void> _openCardFilters() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(builder: (ctx, redraw) {
          final t = Theme.of(ctx);
          final cs = t.colorScheme;
          const pink = Color(0xFFDB2777);
          void put(CardFilter v) {
            setState(() => _cardFilter = v);
            redraw(() {});
          }

          final f = _cardFilter;
          // One coloured dropdown per filter (17 Dec 2026: "inside filter all
          // this dropdown should come"). A set dropdown fills with its colour.
          Widget section(String title, String key, List<(String, String, int, bool)> opts, String value,
              CardFilter Function(String) apply,
              {required IconData icon, required Color ink, void Function(String)? pick, String? search}) {
            final on = value.isNotEmpty && key != 'order';
            void choose(String v) => pick != null ? pick(v) : put(apply(v));
            Widget option((String, String, int, bool) o) {
              final (v, label, n, warn) = o;
              return Row(children: [
                Icon(value == v ? Icons.check_circle : Icons.circle_outlined, size: 18, color: value == v ? ink : cs.outline),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(label,
                      style: TextStyle(
                          fontWeight: value == v ? FontWeight.w800 : FontWeight.w600,
                          color: warn && n > 0 ? const Color(0xFFDC2626) : null)),
                ),
                if (n >= 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: ink.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
                    child: Text('$n', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ink)),
                  ),
              ]);
            }

            // Bank (17 Dec 2026: "bank selection with search"): a list with a
            // search box on top, since a wallet can hold many banks.
            Future<void> searchPick() async {
              var q = '';
              final v = await showModalBottomSheet<String>(
                context: ctx,
                useRootNavigator: true,
                isScrollControlled: true,
                showDragHandle: true,
                builder: (c) => StatefulBuilder(builder: (c, again) {
                  final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
                  final list = [for (final o in opts) if (o.$1.isEmpty || words.every(o.$2.toLowerCase().contains)) o];
                  return Padding(
                    padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: TextField(
                            key: ValueKey('cards-$key-q'),
                            autofocus: true,
                            onChanged: (s) => again(() => q = s.trim()),
                            decoration: InputDecoration(
                              hintText: search,
                              prefixIcon: Icon(Icons.search_rounded, color: ink),
                              isDense: true,
                              filled: true,
                              fillColor: ink.withValues(alpha: 0.08),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                              focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: ink, width: 1.5)),
                            ),
                          ),
                        ),
                        if (list.length == 1)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                            child: Text('No bank matches "$q"', style: t.textTheme.bodySmall),
                          ),
                        Flexible(
                          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
                            for (final o in list)
                              Material(
                                color: value == o.$1 ? ink.withValues(alpha: 0.10) : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  key: ValueKey('cards-$key-${o.$1.isEmpty ? 'all' : o.$1}'),
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: (o.$1.isNotEmpty && o.$3 == 0 && value != o.$1) ? null : () => Navigator.pop(c, o.$1),
                                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12), child: option(o)),
                                ),
                              ),
                          ]),
                        ),
                      ]),
                    ),
                  );
                }),
              );
              if (v != null) choose(v);
            }

            final picked = opts.where((o) => o.$1 == value).firstOrNull ?? opts.first;
            final box = AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: on ? ink.withValues(alpha: 0.12) : cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    border: Border.all(color: on ? ink : cs.outlineVariant, width: on ? 1.5 : 1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(children: [
                    Icon(icon, size: 18, color: on ? ink : cs.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(picked.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w700, color: on ? ink : null)),
                    ),
                    Icon(Icons.keyboard_arrow_down_rounded, color: on ? ink : cs.onSurfaceVariant),
                  ]),
                );
            // Design "Filters button with dropdowns" (17 Dec 2026): a label
            // with the filter's colour dot, its dropdown box under it.
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
               Padding(
                padding: const EdgeInsets.only(left: 2, bottom: 5),
                child: Row(children: [
                  Container(width: 8, height: 8, decoration: BoxDecoration(color: ink, shape: BoxShape.circle)),
                  const SizedBox(width: 7),
                  Text(title, style: t.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
                ]),
               ),
               if (search != null)
                InkWell(
                  key: ValueKey('cards-$key'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: searchPick,
                  child: box,
                )
               else
               PopupMenuButton<String>(
                key: ValueKey('cards-$key'),
                position: PopupMenuPosition.under,
                constraints: const BoxConstraints(minWidth: 260),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                onSelected: choose,
                itemBuilder: (_) => [
                  for (final (v, label, n, warn) in opts)
                    PopupMenuItem<String>(
                      key: ValueKey('cards-$key-${v.isEmpty ? 'all' : v}'),
                      value: v,
                      enabled: !(v.isNotEmpty && n == 0 && value != v && key != 'order'),
                      child: option((v, label, n, warn)),
                    ),
                ],
                child: box,
               ),
              ]),
            );
          }

          int count(bool Function(Map<String, dynamic>) test) => _rows.where(test).length;
          final shown = _shown.length;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 12, 6),
                    child: Row(children: [
                      Expanded(child: Text('Filter cards', style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                      TextButton(
                        key: const ValueKey('cards-reset'),
                        onPressed: f.pickers == 0 && !_cardGroup
                            ? null
                            : () {
                                put(CardFilter(query: f.query));
                                _setCardGroup(false);
                                redraw(() {});
                              },
                        style: TextButton.styleFrom(foregroundColor: pink),
                        child: const Text('Reset all'),
                      ),
                    ]),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                      children: [
                        section('Sort by', 'order', const [('due', 'Due soonest', -1, false), ('free', 'Most free days', -1, false)],
                            _cardOrder, (_) => f, icon: Icons.swap_vert_rounded, ink: const Color(0xFF2563EB), pick: (k) {
                          _setCardOrder(k);
                          redraw(() {});
                        }),
                        section('Bill', 'bill', [
                          for (final (k, label) in kBillFilters)
                            (k, label, k.isEmpty ? _rows.length : count((c) => cardBillIs(c, k)), k == 'overdue'),
                        ], f.bill, (v) => f.copyWith(bill: v), icon: Icons.schedule_rounded, ink: const Color(0xFFDC2626)),
                        section('Bank', 'bank', [
                          ('', 'All banks', _rows.length, false),
                          for (final (b, n) in cardCounts(_rows, cardBank, kNoBank)) (b, b, n, false),
                        ], f.bank, (v) => f.copyWith(bank: v), search: 'Search bank', icon: Icons.account_balance_rounded, ink: const Color(0xFF4F46E5)),
                        section('Card type', 'network', [
                          ('', 'All types', _rows.length, false),
                          for (final (b, n) in cardCounts(_rows, cardNetwork, kNoNetwork)) (b, b, n, false),
                        ], f.network, (v) => f.copyWith(network: v), icon: Icons.credit_card_rounded, ink: const Color(0xFF0D9488)),
                        section('Valid thru', 'expiry', [
                          ('', 'Any', _rows.length, false),
                          for (final (k, label) in kExpiryFilters.skip(1))
                            (k, k == 'none' ? 'Not entered' : label, count((c) => cardExpiryIs(c, k)), k == 'expired' || k == 'soon'),
                        ], f.expiry, (v) => f.copyWith(expiry: v), icon: Icons.event_rounded, ink: const Color(0xFF9333EA)),
                        Material(
                          color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: SwitchListTile(
                            key: const ValueKey('cards-group'),
                            title: const Text('Group by bank', style: TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: const Text("Each bank's cards under its own heading"),
                            value: _cardGroup,
                            activeThumbColor: pink,
                            onChanged: (v) {
                              _setCardGroup(v);
                              redraw(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                    child: Row(children: [
                      Expanded(child: Text('$shown of ${_rows.length} cards', style: t.textTheme.bodySmall)),
                      FilledButton(
                        key: const ValueKey('cards-show'),
                        style: FilledButton.styleFrom(backgroundColor: pink, minimumSize: const Size(0, 44)),
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('Show $shown card${shown == 1 ? '' : 's'}'),
                      ),
                    ]),
                  ),
                ],
              ),
            ),
          );
        }),
      );

  /// The list, its filters and its states — everything under the app bar.
  Widget _body(BuildContext context) {
    final s = widget.spec;
    final theme = Theme.of(context);
    final rows = _shown;
    // Cards grouped by bank: each bank's heading, then its cards.
    final List<Object> items = s.key == 'cards' && _cardGroup
        ? [for (final g in groupCardsByBank(rows)) ...[g, ...g.rows]]
        : rows;
    return Column(
      children: [
        // Pending / Completed — two separate lists, defaulting to Pending. Only
        // for the tickable modules (reminders, to-dos); the others have no
        // "done" idea.
        if (_tickable && _rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text(
                    'Pending${_pendingCount > 0 ? ' ($_pendingCount)' : ''}',
                  ),
                  selected: !_showCompleted,
                  onSelected: (_) => setState(() => _showCompleted = false),
                ),
                ChoiceChip(
                  label: Text(
                    'Completed${_doneCount > 0 ? ' ($_doneCount)' : ''}',
                  ),
                  selected: _showCompleted,
                  onSelected: (_) => setState(() => _showCompleted = true),
                ),
              ],
            ),
          ),
        if (s.key == 'cards' && _rows.length > 1 && !_loading) _cardFilterBar(theme, rows.length),
        // Said out loud whenever this list did not come from the computer.
        // Silence here would present a week-old balance as today's, which is
        // worse than any error message.
        if (_fromCache && !_loading)
          OfflineNotice(why: _why, asOf: _asOf, detail: _whyDetail, onRetry: _load),
        Expanded(
          child: _loading
              // Placeholder cards, not a spinner — the shape of what is coming
              // reads as "loading" where a lone circle on a blank page reads as
              // "broken", and over a home network that wait is long enough to
              // matter.
              ? const SkeletonList()
              : _err != null
              ? _LoadError(message: _err!.message, onRetry: _load)
              : _hasCalendar
              ? RefreshIndicator(
                  onRefresh: _load,
                  child: ExpenseCalendar(
                    key: const ValueKey('expense-calendar'),
                    rows: _rows,
                    month: _month,
                    dateField: s.dateField!,
                    amountField: s.amountField!,
                    onDayTap: (d) => _openDay(d),
                    extra: _isThisMonth
                        ? ExpenseInsights(
                            key: const ValueKey('expense-insights'),
                            load: () async => Map<String, dynamic>.from(
                                await context.read<Session>().api.get('/api/expenses/insights') as Map),
                            version: _rows,
                          )
                        : null,
                  ),
                )
              : rows.isEmpty && s.key == 'cards' && _cardFiltering
              ? _NoCardsMatch(onClear: _clearCardFilters)
              : rows.isEmpty
              ? _Empty(
                  spec: s,
                  filtered: _filter.isNotEmpty,
                  onAdd: () => _openSheet(),
                )
              : s.key == 'cards'
              ? RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 96),
                    children: [
                      // Loads the best card to use today for the badge on
                      // the open card; the wallet design shows no panel.
                      if (_tip != null) Offstage(child: _tip),
                      CardWallet(
                        key: const ValueKey('card-wallet'),
                        rows: rows,
                        groups: _cardGroup ? groupCardsByBank(rows) : null,
                        colourIndex: (r) => _rows.indexWhere((x) => '${x['id']}' == '${r['id']}').clamp(0, 1 << 20),
                        bestId: _bestCardId,
                        onEdit: (r) => _openSheet(r),
                        onPay: (r, {required paid}) => _pay(r, paid: paid),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  // Cards with air between them, not flat rows divided
                  // by hairlines. A divided list is a desktop table; on a
                  // phone each record should be a thing you can tap,
                  // which means it needs edges.
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 96),
                    itemCount: items.length + (_tip == null ? 0 : 1),
                    itemBuilder: (ctx, i) {
                      final tip = _tip;
                      if (tip != null) {
                        if (i == 0) return tip;
                        i -= 1;
                      }
                      final item = items[i];
                      if (item is CardGroup) return _CardGroupHeader(group: item, money: _money);
                      final r = item as Map<String, dynamic>;
                      final amount = s.amountField == null
                          ? ''
                          : _money(r[s.amountField]);
                      // Read dates as dd-mm-yyyy, not the ISO the server
                      // stores (yyyy-mm-dd) — the raw value put the
                      // database's spelling on the card. Done defensively:
                      // most modules point dateField at a raw ISO date,
                      // but some (Cards) point it at a pre-formatted
                      // "*_fmt" value, so format only when it parses as a
                      // date and otherwise show what the server sent.
                      final rawDate = s.dateField == null
                          ? ''
                          : '${r[s.dateField] ?? ''}';
                      final parsedDate = parseDate(rawDate);
                      final date = parsedDate != null
                          ? fmtDate(parsedDate)
                          : rawDate;
                      final sub = [
                        if (s.subtitleField != null &&
                            '${r[s.subtitleField] ?? ''}'.isNotEmpty)
                          '${r[s.subtitleField]}',
                        if (date.isNotEmpty) date,
                        // An hour is the thing you scan a reminder list
                        // for, so it goes on the line rather than being
                        // reachable only by opening the record.
                        if ('${r['time_fmt'] ?? ''}'.isNotEmpty)
                          '${r['time_fmt']}',
                        if ('${r['recurrence'] ?? 'none'}' != 'none' &&
                            '${r['recurrence'] ?? ''}'.isNotEmpty)
                          prettyChoice('${r['recurrence']}'),
                      ].join(' · ');
                      // paid_this_month is what the endpoint actually
                      // returns. is_paid and paid are not fields of
                      // anything, so this tick was stuck on "unpaid" for
                      // every card and every loan however often it was
                      // pressed.
                      final paid = r['paid_this_month'] == true;
                      final done = _isDone(r);
                      // days is negative once something is late. The web
                      // app colours these; the phone showed a late
                      // reminder exactly like one due next month.
                      final days = r['days'] is num
                          ? (r['days'] as num).toInt()
                          : null;
                      final late = !done && days != null && days < 0;
                      final accent = rowAccent(s, r);
                      // Built once. It was called twice per row — once
                      // to ask whether it was empty and once to render —
                      // which is a list-length multiplier on work that
                      // allocates widgets.
                      final badges = _badges(r, days, late, done);

                      // CARDS DO NOT LOOK LIKE LIST ROWS. The web app
                      // draws an actual credit card — bank gradient,
                      // gold chip, masked number, due date and limit —
                      // and the phone was rendering the same generic
                      // row it uses for an expense.
                      if (s.key == 'cards') {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: CardFace(
                            card: r,
                            // Serial number and colour by place in the
                            // whole list, as on the web, so a search
                            // does not renumber or recolour a card.
                            index: _rows.indexWhere((x) => '${x['id']}' == '${r['id']}').clamp(0, 1 << 20),
                            best: _bestCardId != null && '${r['id']}' == '$_bestCardId',
                            onTap: () => _openSheet(r),
                            onPay: () => _pay(r, paid: !paid),
                          ),
                        );
                      }

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: BrandCard(
                          onTap: () => _openSheet(r),
                          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                          // Badges sit UNDER the row, across the whole
                          // card, rather than inside the title column.
                          // Beside the amount and the pay button they
                          // were squeezed into 41 logical pixels and
                          // every pill overflowed its own text — a
                          // horizontal row is the wrong place for
                          // something that needs to wrap.
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  // .rowitem .grip — 44px, radius 13, SOLID
                                  // colour, white 22px glyph. A 4px bar was
                                  // here before: technically the accent, but
                                  // so thin that every list read as grey.
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: accent.colour,
                                      borderRadius: BorderRadius.circular(13),
                                      boxShadow: [
                                        BoxShadow(
                                          color: accent.colour.withValues(
                                            alpha: 0.32,
                                          ),
                                          blurRadius: 10,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: Icon(
                                      accent.icon,
                                      size: 22,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  if (_tickable)
                                    // The tick is the primary action on these
                                    // two modules, so it sits first and at
                                    // full touch size rather than being an
                                    // afterthought at the end of the row.
                                    IconButton(
                                      tooltip: done ? 'Not done yet' : 'Done',
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        done
                                            ? Icons.check_circle
                                            : Icons.radio_button_unchecked,
                                        color: done
                                            ? kOk
                                            : theme.colorScheme.outline,
                                      ),
                                      onPressed: () => _toggle(r),
                                    ),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${r[s.titleField] ?? '—'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                decoration: done
                                                    ? TextDecoration.lineThrough
                                                    : null,
                                                color: done
                                                    ? theme
                                                          .colorScheme
                                                          .onSurfaceVariant
                                                    : null,
                                              ),
                                        ),
                                        if (sub.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            sub,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: late ? kDanger : null,
                                                ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (amount.isNotEmpty)
                                    Text(
                                      amount,
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                        // Tabular figures, so a column of
                                        // amounts lines up on the decimal
                                        // instead of jittering per row.
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                        // The row's accent, not the
                                        // module's: money coming IN reads
                                        // green and an investment that is
                                        // down reads red.
                                        color: accent.colour,
                                      ),
                                    ),
                                  if (_payable)
                                    IconButton(
                                      tooltip: paid
                                          ? 'Mark not paid'
                                          : 'Mark paid',
                                      icon: Icon(
                                        paid
                                            ? Icons.check_circle
                                            : Icons.radio_button_unchecked,
                                        color: paid
                                            ? kOk
                                            : theme.colorScheme.outline,
                                      ),
                                      onPressed: () => _pay(r, paid: !paid),
                                    ),
                                  // ⋮ — every action in one sheet, delete
                                  // last and confirmed (web row-acts).
                                  SnMoreButton<String>(
                                    tooltip: 'Actions',
                                    icon: Icons.more_vert_rounded,
                                    title: '${r[s.titleField] ?? s.label}',
                                    items: [
                                      SnMenuItem(
                                        label: 'Edit',
                                        icon: SnActIcons.edit,
                                        onTap: () => _openSheet(r),
                                      ),
                                      if (_payable)
                                        SnMenuItem(
                                          label: paid ? 'Mark not paid' : 'Mark paid',
                                          icon: paid ? Icons.undo_rounded : Icons.check_circle_outline,
                                          onTap: () => _pay(r, paid: !paid),
                                        ),
                                      if (_tickable)
                                        SnMenuItem(
                                          label: done ? 'Not done yet' : 'Mark done',
                                          icon: done ? Icons.undo_rounded : Icons.check_circle_outline,
                                          onTap: () => _toggle(r),
                                        ),
                                      SnMenuItem(
                                        label: 'Delete',
                                        icon: SnActIcons.trash,
                                        danger: true,
                                        onTap: () => _confirmDelete(r),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              if (badges.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                // Indented to the title, not to the card, so
                                // the badges read as belonging to the record
                                // rather than floating under it.
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 56,
                                    right: 4,
                                  ),
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: badges,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

/// Add or edit — the same sheet, because an empty one is an add.
class _RecordSheet extends StatefulWidget {
  const _RecordSheet({required this.spec, required this.tone, this.existing});
  final ModuleSpec spec;
  final Color tone;
  final Map<String, dynamic>? existing;

  @override
  State<_RecordSheet> createState() => _RecordSheetState();
}

class _RecordSheetState extends State<_RecordSheet> {
  final _values = <String, dynamic>{};
  final _controllers = <String, TextEditingController>{};
  bool _busy = false;
  String? _error;

  // To-do and Reminders read the date, time and repeat out of a NEW item's
  // words ("pay rent every 5th"). A field set by hand is never overwritten.
  Map<String, dynamic>? _parsed;
  final _touched = <String>{};
  final _initial = <String, dynamic>{};
  Timer? _parseT;

  bool get _editing => widget.existing != null;
  bool get _readsWords =>
      !_editing && (widget.spec.key == 'todos' || widget.spec.key == 'reminders');

  void _touch(String key) => _touched.add(key);

  /// A card's bill dates appear once both days are picked; anything else
  /// marked edit-only only when editing.
  bool _shown(ModuleField f) {
    if (_isCard && (f.key == 'cycle_auto' || _cardDates.contains(f.key))) return _cardDaysSet;
    return !f.editOnly || _editing;
  }

  /// A card's four bill dates, shown on add and edit alike.
  static const _cardDates = ['period_from', 'period_to', 'last_bill', 'pay_by'];
  bool get _isCard => widget.spec.key == 'cards';
  bool get _cardDaysSet {
    final b = _values['billing_day'], d = _values['due_date'];
    return b is int && d is int && b != d;
  }

  /// Keeps a card's dates worked out from its two days until the owner
  /// changes one of them by hand; switching Automatic back on recalculates.
  void _cardSync(String key) {
    if (!_isCard) return;
    if (_cardDates.contains(key)) {
      _values['cycle_auto'] = false;
      return;
    }
    if (key == 'cycle_auto' && _values['cycle_auto'] != true) return;
    if (key != 'cycle_auto' && _values['cycle_auto'] == false) return;
    if (!_cardDaysSet) return;
    final p = cardCyclePreview(_values['billing_day'] as int, _values['due_date'] as int, DateTime.now());
    for (final k in _cardDates) {
      _values[k] = p[k];
    }
    _values['cycle_auto'] = true;
  }

  /// Why these dates cannot be one bill, or null.
  String? _cardDatesError() {
    if (!_isCard || !_cardDaysSet) return null;
    final d = {for (final k in _cardDates) k: parseDate('${_values[k] ?? ''}')};
    if (d.values.any((v) => v == null)) return 'Fill in all four bill dates, or switch Automatic dates on';
    if (!(!d['period_from']!.isAfter(d['period_to']!) &&
        !d['period_to']!.isAfter(d['last_bill']!) &&
        d['last_bill']!.isBefore(d['pay_by']!))) {
      return 'Dates must run: period from, period to, statement date, then due date';
    }
    return null;
  }

  void _titleChanged() {
    _parseT?.cancel();
    final text = _controllers['title']?.text.trim() ?? '';
    if (text.length < 4) {
      if (_parsed != null) setState(() => _apply(null));
      return;
    }
    _parseT = Timer(const Duration(milliseconds: 350), () async {
      Map<String, dynamic>? p;
      try {
        final r = await context.read<Session>().api.get('/api/reminders/parse', {
          'text': text,
          'kind': widget.spec.key == 'todos' ? 'todo' : 'reminder',
        });
        if (r is Map && (r['found'] as List?)?.isNotEmpty == true && '${r['title'] ?? ''}'.isNotEmpty) {
          p = Map<String, dynamic>.from(r);
        }
      } catch (_) {
        return; // a hint only: the form works without it
      }
      if (!mounted || (_controllers['title']?.text.trim() ?? '') != text) return;
      setState(() => _apply(p));
    });
  }

  /// Fill the untouched fields from what was read, or put them back.
  void _apply(Map<String, dynamic>? p) {
    _parsed = p;
    for (final f in widget.spec.fields) {
      if (_touched.contains(f.key)) continue;
      final v = p == null ? null : p[f.key];
      switch (f.key) {
        case 'due_date':
        case 'due_time':
          _values[f.key] = v ?? _initial[f.key];
        case 'recurrence':
        case 'priority':
          _values[f.key] = (v != null && f.choices.contains('$v')) ? '$v' : _initial[f.key];
      }
    }
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    for (final f in widget.spec.fields) {
      final current = e?[f.key];
      switch (f.kind) {
        case FieldKind.choice:
          // A card's type is not known until picked: no default, or every
          // card would quietly become the first type in the list.
          _values[f.key] =
              current?.toString() ??
              (f.choices.isNotEmpty && !_isCard ? f.choices.first : null);
        case FieldKind.search:
          _values[f.key] = (current == null || '$current'.isEmpty) ? null : '$current';
        case FieldKind.expiry:
          int? n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
          _values['expiry_month'] = n(e?['expiry_month']);
          _values['expiry_year'] = n(e?['expiry_year']);
        case FieldKind.master:
          // Never defaulted to the first item. Pre-selecting a category means
          // every expense saved without touching the field is filed under
          // whatever happens to sort first, which is worse than being asked.
          _values[f.key] = (current == null || '$current'.isEmpty)
              ? null
              : '$current';
        case FieldKind.toggle:
          _values[f.key] = current == 1 || current == true;
        case FieldKind.date:
          _values[f.key] =
              current?.toString() ??
              (f.required ? wireDate(DateTime.now()) : null);
        case FieldKind.day:
          // A bare day number, or the day out of a stored yyyy-MM-dd.
          final t = '${current ?? ''}';
          final d = f.dayAsDate ? parseDate(t)?.day : int.tryParse(t);
          _values[f.key] = (d != null && d >= 1 && d <= 31) ? d : null;
        case FieldKind.time:
          // Never defaulted, even on a required-looking field. A time nobody
          // chose is an alarm nobody asked for, and it would go off.
          _values[f.key] = (current == null || '$current'.isEmpty)
              ? null
              : '$current';
        default:
          _controllers[f.key] = TextEditingController(
            text: current == null ? '' : '$current',
          );
      }
      _controllers.putIfAbsent(f.key, () => TextEditingController());
    }
    if (_isCard) {
      // Automatic unless this bill's dates were changed on the server (older
      // servers send no flag: automatic). A new card fills them once both
      // days are picked.
      _values['cycle_auto'] = e == null || e['cycle_auto'] != false;
      if (e == null || e['period_from'] == null) _cardSync('billing_day');
    }
    _initial.addAll(_values);
    if (_readsWords) _controllers['title']?.addListener(_titleChanged);
  }

  @override
  void dispose() {
    _parseT?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final body = <String, dynamic>{};
    final dateErr = _cardDatesError();
    if (dateErr != null) {
      setState(() => _error = dateErr);
      return;
    }
    for (final f in widget.spec.fields) {
      if (!_shown(f)) continue;
      // A card's limit or bill amount emptied on an edit is sent empty, so
      // it clears; left out, the server kept the old value.
      if (_editing && widget.spec.key == 'cards' && f.kind == FieldKind.money &&
          _controllers[f.key]!.text.trim().isEmpty) {
        body[f.key] = '';
        continue;
      }
      switch (f.kind) {
        case FieldKind.search:
          // Sent empty on an edit so a removed choice is removed.
          if (_values[f.key] != null) {
            body[f.key] = _values[f.key];
          } else if (_editing) {
            body[f.key] = '';
          }
        case FieldKind.expiry:
          final m = _values['expiry_month'], y = _values['expiry_year'];
          if ((m == null) != (y == null)) {
            setState(() => _error = 'Pick both the month and the year it is valid thru');
            return;
          }
          if (m != null || _editing) {
            body['expiry_month'] = m ?? '';
            body['expiry_year'] = y ?? '';
          }
        case FieldKind.choice when _isCard:
          if (_values[f.key] != null) {
            body[f.key] = _values[f.key];
          } else if (_editing) {
            body[f.key] = '';
          }
        case FieldKind.choice:
        case FieldKind.date:
        case FieldKind.master:
          if (_values[f.key] != null) body[f.key] = _values[f.key];
        case FieldKind.day:
          final d = _values[f.key] as int?;
          if (d != null) body[f.key] = f.dayAsDate ? wireDate(nextOnDay(d, DateTime.now())) : d;
        case FieldKind.time:
          // Sent even when empty, unlike every other field. The server only
          // clears a time when the key is PRESENT and blank — omitting it means
          // "leave it as it was", so a cleared alarm would quietly come back.
          body[f.key] = _values[f.key] ?? '';
        case FieldKind.toggle:
          body[f.key] = (_values[f.key] == true) ? 1 : 0;
        default:
          // The title without the words that became the date and repeat.
          final t = f.key == 'title' && _parsed != null
              ? '${_parsed!['title']}'.trim()
              : _controllers[f.key]!.text.trim();
          if (t.isNotEmpty) body[f.key] = t;
      }
      if (f.required && (body[f.key] == null || '${body[f.key]}'.isEmpty)) {
        setState(() => _error = '${f.label} is needed');
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final api = context.read<Session>().api;
    try {
      final where = await context.read<OfflineRecords>().save(
        api,
        widget.spec.key,
        id: _editing ? (widget.existing!['id'] as num).toInt() : null,
        body: body,
        baseUpdatedAt: '${widget.existing?['updated_at'] ?? ''}'.isEmpty
            ? null
            : '${widget.existing!['updated_at']}',
      );
      // 'queued' rather than true, so the list can say "saved on this phone"
      // instead of "saved" -- those are different promises.
      if (mounted) {
        Navigator.pop(context, where == Saved.queued ? 'queued' : true);
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
    }
  }

  Future<void> _delete() async {
    final ok = await showSnConfirm(
      context,
      title: 'Delete this?',
      message: 'It is removed from your computer as well.',
      tone: widget.tone,
    );
    if (!ok || !mounted) return;
    try {
      final where = await context.read<OfflineRecords>().remove(
        context.read<Session>().api,
        widget.spec.key,
        (widget.existing!['id'] as num).toInt(),
      );
      if (mounted) {
        Navigator.pop(context, where == Saved.queued ? 'queued' : true);
      }
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.spec;
    // The title and the module's icon are in the popup's coloured header
    // (showMoneyForm); this is only the fields and the buttons.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in s.fields.where(_shown)) ...[
          if (s.key == 'cards' && f.key == 'cycle_auto') ...[
            Text(_editing ? "Latest bill's dates" : 'Bill dates',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text('Worked out from the bill day and due day. Change any date if your statement shows a different one; it applies to this bill, and later bills stay automatic.',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 4),
          ],
          _field(f),
          if (s.key == 'cards' && f.key == 'pay_by') ...[
            const SizedBox(height: 8),
            CardDatesNote(
              from: _values['period_from'] as String?, to: _values['period_to'] as String?,
              statement: _values['last_bill'] as String?, due: _values['pay_by'] as String?,
              billDay: _values['billing_day'] as int, dueDay: _values['due_date'] as int),
          ],
          const SizedBox(height: 12),
          if (f.key == 'title' && _parsed != null) ...[
            PlainWordChips(parsed: _parsed!, showTime: s.fields.any((x) => x.key == 'due_time')),
            const SizedBox(height: 12),
          ],
          // Same day picked twice: say so (the dates need two different days).
          if (s.key == 'cards' && f.key == 'due_date' &&
              _values['billing_day'] is int && _values['billing_day'] == _values['due_date']) ...[
            CardCyclePreview(
                billDay: _values['billing_day'] as int,
                dueDay: _values['due_date'] as int,
                ink: widget.tone),
            const SizedBox(height: 12),
          ],
        ],
        if (_editing && s.key == 'loans' && '${widget.existing!['status'] ?? ''}' != 'closed') ...[
          PrepayPlanner(
            key: const ValueKey('prepay-planner'),
            load: (mode, amount) async {
              final r = await context.read<Session>().api.get('/api/loans/plan', {
                'id': '${widget.existing!['id']}',
                mode: '$amount',
              });
              final loan = r is Map ? r['loan'] : null;
              final res = loan is Map ? loan['result'] : null;
              return res is Map ? Map<String, dynamic>.from(res) : null;
            },
          ),
          const SizedBox(height: 12),
        ],
        if (_error != null) ...[
          MoneyError(_error!),
          const SizedBox(height: 10),
        ],
        MoneySaveButton(
          label: _editing ? 'Save changes' : 'Add it',
          busy: _busy,
          onPressed: _busy ? null : _save,
        ),
        if (_editing) ...[
          const SizedBox(height: 8),
          MoneyDangerButton(label: 'Delete', onPressed: _busy ? null : _delete),
        ],
      ],
    );
  }

  /// "18:30" -> "6:30 pm", matching how the server words it in a notification.
  String _readTime(String hhmm) {
    final p = hhmm.split(':');
    final h = int.tryParse(p.isNotEmpty ? p[0] : '') ?? 0;
    final m = int.tryParse(p.length > 1 ? p[1] : '') ?? 0;
    final h12 = h % 12 == 0 ? 12 : h % 12;
    return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'am' : 'pm'}';
  }

  Widget _field(ModuleField f) {
    switch (f.kind) {
      case FieldKind.choice:
        // Chips in the module's tone rather than a dropdown (web `.chips`):
        // every option visible, the chosen one filled. The VALUE stays
        // exactly what the column accepts; only the label is tidied.
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MoneyLabel(f.label),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in f.choices)
              MoneyChip(
                label: prettyChoice(c),
                selected: _values[f.key] == c,
                onTap: () => setState(() {
                  // A card's type can be taken off again (tap it twice).
                  _values[f.key] = _isCard && _values[f.key] == c ? null : c;
                  _touch(f.key);
                }),
              ),
          ]),
          if (f.hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(f.hint!, style: Theme.of(context).textTheme.bodySmall),
            ),
        ]);
      case FieldKind.search:
        final sv = _values[f.key] as String?;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MoneyLabel(f.label),
          if (f.masterType != null)
            FutureBuilder<List<MasterItem>>(
              future: context.read<Session>().masters.load(f.masterType!),
              builder: (context, snap) => SearchPickField(
                value: sv,
                options: mergeChoices(f.choices, [for (final m in snap.data ?? const <MasterItem>[]) m.label]),
                title: 'Select ${f.label.toLowerCase()}',
                tone: widget.tone,
                onChanged: (v) => setState(() {
                  _values[f.key] = v;
                  _touch(f.key);
                }),
              ),
            )
          else
          SearchPickField(
            value: sv,
            options: f.choices,
            title: 'Select ${f.label.toLowerCase()}',
            tone: widget.tone,
            onChanged: (v) => setState(() {
              _values[f.key] = v;
              _touch(f.key);
            }),
          ),
        ]);
      case FieldKind.expiry:
        final now = DateTime.now().year;
        final m = _values['expiry_month'] as int?, y = _values['expiry_year'] as int?;
        final years = {?y, for (var i = 0; i <= 10; i++) now + i}.toList()..sort();
        String? note;
        if (m != null && y != null) {
          final end = DateTime(y, m + 1, 0);
          final t = DateTime.now();
          final left = end.difference(DateTime(t.year, t.month, t.day)).inDays;
          note = left < 0
              ? 'This card has expired. Ask the bank for the renewed card.'
              : left <= 60
                  ? 'Expires in $left days. The bank usually sends a new card before then.'
                  : null;
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MoneyLabel(f.label),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int?>(
                key: const ValueKey('expiry-month'),
                initialValue: m,
                decoration: const InputDecoration(hintText: 'MM', isDense: true),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('MM')),
                  for (var i = 1; i <= 12; i++)
                    DropdownMenuItem<int?>(value: i, child: Text(i.toString().padLeft(2, '0'))),
                ],
                onChanged: (v) => setState(() => _values['expiry_month'] = v),
              ),
            ),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('/')),
            Expanded(
              child: DropdownButtonFormField<int?>(
                key: const ValueKey('expiry-year'),
                initialValue: y,
                decoration: const InputDecoration(hintText: 'YYYY', isDense: true),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('YYYY')),
                  for (final yy in years) DropdownMenuItem<int?>(value: yy, child: Text('$yy')),
                ],
                onChanged: (v) => setState(() => _values['expiry_year'] = v),
              ),
            ),
          ]),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(note,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.w600)),
            ),
        ]);
      case FieldKind.master:
        return MasterPicker(
          type: f.masterType!,
          label: f.label,
          value: _values[f.key] as String?,
          onChanged: (v) => setState(() => _values[f.key] = v),
        );
      case FieldKind.toggle:
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(f.label),
          subtitle: f.hint == null ? null : Text(f.hint!),
          value: _values[f.key] == true,
          onChanged: (v) => setState(() {
            _values[f.key] = v;
            _cardSync(f.key);
          }),
        );
      case FieldKind.time:
        // A set time can be taken back off (the field's ✕) — an alarm you
        // cannot cancel is worse than one you never set. Sent as 24-hour
        // "HH:MM" whatever the phone's clock shows.
        final tv = _values[f.key] as String?;
        final parts = (tv ?? '').split(':');
        final tod = parts.length >= 2
            ? TimeOfDay(hour: int.tryParse(parts[0]) ?? 9, minute: int.tryParse(parts[1]) ?? 0)
            : null;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SnTimeField(
            label: f.label,
            value: tod,
            tone: widget.tone,
            placeholder: 'Not set',
            onChanged: (t) => setState(() {
              _touch(f.key);
              _values[f.key] = t == null
                  ? null
                  : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
            }),
          ),
          if (f.hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(tv == null ? f.hint! : _readTime(tv), style: Theme.of(context).textTheme.bodySmall),
            ),
        ]);
      case FieldKind.day:
        final d = _values[f.key] as int?;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MoneyLabel(d == null ? f.label : '${f.label}: ${ordinal(d)} of every month'),
          if (f.hint != null && d == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6, left: 2),
              child: Text(f.hint!, style: Theme.of(context).textTheme.bodySmall),
            ),
          DayGrid(
            value: d,
            colour: widget.tone,
            onPick: (v) => setState(() {
              _touch(f.key);
              _values[f.key] = v;
              _cardSync(f.key);
            }),
          ),
        ]);
      case FieldKind.date:
        // Shown in words; STORED as yyyy-MM-dd (wireDate) — sending the
        // display form is how a date reaches the database as another day.
        final v = _values[f.key] as String?;
        return SnDateField(
          label: f.label,
          value: (v ?? '').isEmpty ? null : parseDate(v),
          tone: widget.tone,
          placeholder: 'Not set',
          clearable: !f.required,
          first: DateTime(2000),
          last: DateTime(2100),
          onChanged: (d) => setState(() {
            _touch(f.key);
            _values[f.key] = d == null ? null : wireDate(d);
            _cardSync(f.key);
          }),
        );
      default:
        return TextField(
          controller: _controllers[f.key],
          keyboardType: f.kind == FieldKind.money || f.kind == FieldKind.number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          maxLines: f.kind == FieldKind.note ? 3 : 1,
          decoration: InputDecoration(
            labelText: f.label,
            helperText: f.hint,
            prefixText: f.kind == FieldKind.money ? '₹ ' : null,
          ),
        );
    }
  }
}

/// Income has no master list, so its category keeps the web's fixed chips.
class _IncomeCategories extends StatelessWidget {
  const _IncomeCategories({required this.value, required this.onChanged});
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const MoneyLabel('Category'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in kIncomeCats)
            MoneyChip(
              label: c,
              leading: expenseCatMeta(c).emoji,
              colour: expenseCatMeta(c).colour,
              selected: value == c,
              onTap: () => onChanged(c),
            ),
        ]),
      ]);
}

/// `.mod-empty` — the module's own icon on its OWN colour, its purpose, and the
/// button that fixes it.
///
/// A grey outline glyph and two lines of text was what was here. The web app
/// gives this a 66px tile in the module's accent with a big soft shadow, because
/// the empty state is the FIRST thing a new customer sees in every module — it
/// is not an error condition, it is the invitation.
class _Empty extends StatelessWidget {
  const _Empty({required this.spec, required this.filtered, this.onAdd});
  final ModuleSpec spec;
  final bool filtered;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 34, 22, 20),
        child: Column(
          children: [
            if (context.skin.isBold && !filtered)
              BoldEmptyArt(
                colour: context.skin.module(spec.key),
                icon: spec.icon,
              )
            else
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  color: spec.colour,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: spec.colour.withValues(alpha: 0.38),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Icon(spec.icon, size: 30, color: Colors.white),
              ),
            const SizedBox(height: 16),
            Text(
              filtered
                  ? 'Nothing matches'
                  : 'No ${spec.label.toLowerCase()} yet',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.38,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                filtered ? 'Try a different search' : spec.blurb,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.55,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (!filtered && onAdd != null) ...[
              const SizedBox(height: 20),
              // min-width, NOT width. `.mod-empty-btn { min-width: 190px }` is
              // a floor the label may exceed; pinning it to 190 clipped
              // "Add your first" by 57 pixels on a small phone.
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 190),
                child: BrandButton(label: 'Add your first', onPressed: onAdd),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

/// NOT the empty state, and that distinction is the whole point.
///
/// Telling somebody "no loans yet" because their laptop is asleep reads as
/// "your records are gone" — alarming and untrue, in the one app where a person
/// keeps everything. The web app splits these two for exactly that reason and
/// says so in as many words; the phone showed one bare line of error text.
class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final offline = RegExp(
      r'offline|reach|connection|refused|timed out',
      caseSensitive: false,
    ).hasMatch(message);
    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 34, 22, 20),
          child: Column(
            children: [
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  color: kWarn.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Center(
                  child: Text(
                    offline ? '📡' : '⚠️',
                    style: const TextStyle(fontSize: 30),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                offline ? 'Can’t load right now' : 'Something went wrong',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.38,
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.55,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  'Your records are safe on your computer — they just cannot be '
                  'fetched at the moment.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
              const SizedBox(height: 20),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 190),
                child: BrandButton(label: 'Try again', onPressed: onRetry),
              ),
            ],
          ),
        ),
      ],
    );
  }
}


/// A bank's heading when cards are grouped: name, cards, total limit, to pay.
class _CardGroupHeader extends StatelessWidget {
  const _CardGroupHeader({required this.group, required this.money});
  final CardGroup group;
  final String Function(dynamic) money;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final n = group.rows.length;
    final line = [
      '$n card${n == 1 ? '' : 's'}',
      if (group.limit > 0) '${money(group.limit)} limit',
      group.toPay > 0 ? '${group.toPay} to pay' : 'all paid',
    ].join(' · ');
    return Padding(
      key: ValueKey('cards-group-${group.bank}'),
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 8),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 8,
        children: [
          Text(group.bank, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          Text(line, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// Filters that leave no card: say so, and offer the way back.
class _NoCardsMatch extends StatelessWidget {
  const _NoCardsMatch({required this.onClear});
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => ListView(
        padding: const EdgeInsets.all(32),
        children: [
          const Icon(Icons.filter_alt_off_outlined, size: 40),
          const SizedBox(height: 10),
          const Text('No cards match these filters', textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Center(child: TextButton(onPressed: onClear, child: const Text('Clear filters'))),
        ],
      );
}


/// A fixed list with the person's own entries added after it (A to Z):
/// only those the list lacks, nothing twice, case ignored. The fixed list
/// keeps its order, which is most-used first.
List<String> mergeChoices(List<String> fixed, List<String> own) {
  final seen = <String>{for (final c in fixed) c.trim().toLowerCase()};
  final extra = <String>[];
  for (final o in own) {
    final t = o.trim();
    if (t.isNotEmpty && seen.add(t.toLowerCase())) extra.add(t);
  }
  extra.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [...fixed, ...extra];
}
