/// What the eight record modules are, described once.
///
/// WHY A SPEC AND NOT EIGHT SCREENS
/// Every one of them is the same shape on the server: GET `/api/<key>` returns a
/// list, POST creates, DELETE removes. Writing eight nearly-identical screens
/// would mean eight places for a fix to be applied and seven of them to be
/// forgotten in — and the web app has already been bitten by exactly that kind
/// of drift. One generic list and one generic form read this table instead.
///
/// The order matters: it is the order they appear on the Records screen, and it
/// is roughly how often a person opens them, not alphabetical.
///
/// The colours are NOT chosen here. They are the web app's per-module accents —
/// --c-expenses, --c-loans and the rest from index.css — so a module is the same
/// colour in the hand as on the laptop. The first version invented its own, and
/// the same module was two different colours depending on which screen you were
/// looking at.
library;

import 'package:flutter/material.dart';

import 'theme.dart';

enum FieldKind { text, number, money, date, time, note, choice, toggle, master, day, search, expiry }

/// Banks that issue credit cards in India, for the card's bank picker. The
/// same list as the server's cards.ISSUERS and the web's ISSUERS; any other
/// name can still be typed.
const kCardIssuers = [
  'HDFC Bank', 'ICICI Bank', 'SBI Card', 'Axis Bank', 'Kotak Mahindra Bank',
  'American Express', 'IndusInd Bank', 'IDFC FIRST Bank', 'Yes Bank', 'RBL Bank',
  'AU Small Finance Bank', 'Federal Bank', 'Standard Chartered', 'HSBC',
  'Bank of Baroda (BOBCARD)', 'Punjab National Bank', 'Canara Bank',
  'Union Bank of India', 'Bank of India', 'Indian Bank', 'Central Bank of India',
  'IDBI Bank', 'Indian Overseas Bank', 'UCO Bank', 'Bank of Maharashtra',
  'Punjab & Sind Bank', 'DBS Bank', 'South Indian Bank', 'Karur Vysya Bank',
  'City Union Bank', 'Karnataka Bank', 'Tamilnad Mercantile Bank', 'Bandhan Bank',
  'Equitas Small Finance Bank', 'Ujjivan Small Finance Bank', 'Jana Small Finance Bank',
  'Utkarsh Small Finance Bank', 'Suryoday Small Finance Bank', 'SBM Bank India',
  'Citibank', 'Dhanlaxmi Bank', 'J&K Bank', 'Saraswat Bank',
];

class ModuleField {
  const ModuleField(this.key, this.label, this.kind,
      {this.choices = const [],
      this.required = false,
      this.hint,
      this.masterType,
      this.dayAsDate = false,
      this.editOnly = false});
  final String key;

  /// Shown only when editing a saved record (the card's bill dates exist
  /// only once the card does).
  final bool editOnly;
  final String label;
  final FieldKind kind;

  /// For FieldKind.master — which of the user's lists to offer, matching
  /// `masters.py::MASTER_TYPES`. The value SAVED is still the label, because
  /// that is what these record columns hold and what the web app writes; the
  /// list only decides what is easy to pick.
  final String? masterType;

  /// For FieldKind.day: the column holds a full date (the next one falling
  /// on the picked day), not the bare day number.
  final bool dayAsDate;

  /// EVERY value here must be one the column will accept.
  ///
  /// This is not a style note. Four of these lists were written from memory and
  /// all four were wrong against the real schema — to-dos offered priority
  /// "normal" where the column is enum('low','medium','high'), status "open"
  /// where it is enum('pending','done'), insurance "half-yearly" where it is
  /// half_yearly, and cards offered active/closed for a column that has no such
  /// value. Each one saved fine in the form and was refused by MySQL, which the
  /// phone showed as a bare failure with nothing to do about it. Read the enum
  /// before adding to one of these.
  final List<String> choices;
  final bool required;

  /// Shown under the field. For the ones where the app knows something the
  /// person does not — that a time is what turns a note into an alarm.
  final String? hint;
}

/// 'half_yearly' -> 'Half yearly'. The stored value is what the column wants;
/// this is only what it is called on screen, so no parallel list of labels can
/// drift out of step with the list of values above it.
String prettyChoice(String v) {
  if (v.isEmpty) return v;
  final words = v.replaceAll('_', ' ').replaceAll('-', ' ');
  return words[0].toUpperCase() + words.substring(1);
}

class ModuleSpec {
  const ModuleSpec({
    required this.key,
    required this.label,
    required this.icon,
    required this.colour,
    required this.fields,
    required this.titleField,
    this.subtitleField,
    this.amountField,
    this.dateField,
    this.blurb = '',
  });

  /// Matches the API path and the permission key — /api/expenses is guarded by
  /// module_key "expenses". They are the same string on purpose.
  final String key;
  final String label;
  final IconData icon;
  final Color colour;
  final List<ModuleField> fields;

  /// Which field to show as the headline of a row, and what to put beside it.
  final String titleField;
  final String? subtitleField;
  final String? amountField;
  final String? dateField;
  final String blurb;
}

const kModules = <ModuleSpec>[
  ModuleSpec(
    key: 'expenses',
    label: 'Expenses',
    icon: Icons.receipt_long_outlined,
    colour: Color(0xFFC2410C),
    titleField: 'category',
    subtitleField: 'note',
    amountField: 'amount',
    dateField: 'txn_date',
    blurb: 'What went out, and what came in',
    fields: [
      ModuleField('kind', 'Kind', FieldKind.choice,
          choices: ['expense', 'income'], required: true),
      // The user's own expense categories, with their emoji — not a blank
      // box. Typing "food" here where the laptop stored "Food & Dining" makes
      // one category into two, and every total that adds them up is then wrong.
      ModuleField('category', 'Category', FieldKind.master,
          required: true, masterType: 'expense_category'),
      ModuleField('amount', 'Amount', FieldKind.money, required: true),
      ModuleField('method', 'Paid by', FieldKind.text),
      ModuleField('txn_date', 'Date', FieldKind.date, required: true),
      ModuleField('note', 'Note', FieldKind.note),
    ],
  ),
  ModuleSpec(
    key: 'reminders',
    label: 'Reminders',
    icon: Icons.notifications_outlined,
    colour: Color(0xFF6D28D9),
    titleField: 'title',
    dateField: 'due_date',
    blurb: 'Things with a date attached',
    fields: [
      ModuleField('title', 'What', FieldKind.text, required: true),
      ModuleField('due_date', 'What day', FieldKind.date, required: true),
      // The field this whole change is about. Optional, and it has to stay
      // optional: a reminder with no time arrives with the daily summary, which
      // is how every reminder in this app worked until now. Filling it in is
      // what asks to be told at a particular hour instead.
      ModuleField('due_time', 'What time', FieldKind.time,
          hint: 'Leave empty to hear about it with the daily summary'),
      ModuleField('recurrence', 'Repeats', FieldKind.choice,
          choices: ['none', 'daily', 'weekly', 'monthly', 'yearly']),
      // Which module it belongs to. The web app groups the list by this and the
      // phone did not offer it at all, so everything added here landed in
      // "General" and could not be moved out of it from the phone.
      ModuleField('module_ref', 'Belongs to', FieldKind.choice, choices: [
        'general', 'loans', 'cards', 'insurance', 'investments', 'expenses', 'todo'
      ]),
      ModuleField('notify_push', 'Notify me', FieldKind.toggle),
      ModuleField('notify_email', 'Email me too', FieldKind.toggle),
    ],
  ),
  ModuleSpec(
    key: 'todos',
    label: 'To-dos',
    icon: Icons.checklist_outlined,
    colour: Color(0xFF0E7490),
    titleField: 'title',
    subtitleField: 'status',
    dateField: 'due_date',
    blurb: 'The list',
    fields: [
      ModuleField('title', 'What', FieldKind.text, required: true),
      // 'medium', not 'normal' — enum('low','medium','high').
      ModuleField('priority', 'Priority', FieldKind.choice,
          choices: ['low', 'medium', 'high']),
      ModuleField('due_date', 'By when', FieldKind.date),
      // No 'yearly'. Unlike reminders, this column stops at monthly, and
      // offering a fifth value would be a save that fails at the database.
      ModuleField('recurrence', 'Repeats', FieldKind.choice,
          choices: ['none', 'daily', 'weekly', 'monthly']),
      // 'pending', not 'open' — enum('pending','done').
      ModuleField('status', 'Status', FieldKind.choice,
          choices: ['pending', 'done']),
    ],
  ),
  ModuleSpec(
    key: 'cards',
    label: 'Cards',
    icon: Icons.credit_card_outlined,
    colour: Color(0xFFBE185D),
    titleField: 'bank',
    subtitleField: 'last4',
    // Not statement_amount: nothing in the product ever writes that column, so
    // it is blank on every card and made the row look like it had failed to load.
    amountField: 'credit_limit',
    dateField: 'next_due_fmt',
    blurb: 'Credit cards and what is due',
    // Exactly cards.py's FIELDS, and no more. (`statement_amount` is accepted
    // again from 11 Dec 2026 — cards.py FIELDS now lists it.) `statement_amount` and `status`
    // were both offered here and neither is accepted by the endpoint — they were
    // dropped on the floor, so typing a statement amount appeared to work and
    // then the value was simply gone.
    fields: [
      // Nine banks are seeded per user, each with its brand colour. The web
      // app's card form never used them either; the list has been sitting
      // behind /api/masters unread.
      // `bank` holds the card's own NAME ("HDFC Swiggy"): every screen and
      // alert reads it. The bank itself is issuer_bank, picked from a list.
      ModuleField('bank', 'Card name', FieldKind.text,
          required: true, hint: 'What you call it, e.g. HDFC Swiggy'),
      // The fixed list plus the person's own Banks list from Masters (18 Dec
      // 2026: "Slice is added in master but not in the bank list").
      ModuleField('issuer_bank', 'Bank', FieldKind.search, choices: kCardIssuers, masterType: 'bank'),
      ModuleField('network', 'Card type', FieldKind.choice,
          choices: ['RuPay', 'Visa', 'Mastercard', 'American Express', 'Diners Club']),
      // Month and year together; saved as expiry_month and expiry_year.
      ModuleField('expiry_month', 'Valid thru', FieldKind.expiry),
      ModuleField('last4', 'Last 4 digits', FieldKind.text),
      ModuleField('credit_limit', 'Limit', FieldKind.money),
      // Two different days on a real card: the statement (bill) is made on
      // one and must be paid about twenty days later, on the other.
      ModuleField('billing_day', 'Bill date', FieldKind.day,
          hint: 'The statement date on your bill'),
      ModuleField('due_date', 'Payment due date', FieldKind.day,
          dayAsDate: true),
      // The latest bill's dates, filled in from the card (worked out from
      // the two days). Change one only when the statement shows a different
      // date; it applies to that bill alone (cards.py _apply_cycle_edit).
      // Shown on add and edit once both days are picked (module_list_screen
      // _shown / _cardSync).
      ModuleField('cycle_auto', 'Automatic dates', FieldKind.toggle,
          hint: 'On: worked out from the two days. Turn on again to undo your changes.'),
      ModuleField('period_from', 'Bill period from', FieldKind.date),
      ModuleField('period_to', 'Bill period to', FieldKind.date),
      ModuleField('last_bill', 'Statement date', FieldKind.date),
      ModuleField('pay_by', 'Payment due date', FieldKind.date),
      ModuleField('statement_amount', "This month's bill", FieldKind.money),
    ],
  ),
  ModuleSpec(
    key: 'loans',
    label: 'Loans',
    icon: Icons.account_balance_outlined,
    colour: Color(0xFF4338CA),
    titleField: 'lender',
    subtitleField: 'loan_type',
    amountField: 'outstanding',
    dateField: 'next_due_date',
    blurb: 'What is owed, and the next instalment',
    fields: [
      ModuleField('lender', 'Lender', FieldKind.master,
          required: true, masterType: 'bank'),
      ModuleField('loan_type', 'Kind', FieldKind.text),
      ModuleField('principal', 'Principal', FieldKind.money),
      ModuleField('interest_rate', 'Interest %', FieldKind.number),
      ModuleField('emi', 'Instalment', FieldKind.money),
      ModuleField('tenure_months', 'Months', FieldKind.number),
      ModuleField('outstanding', 'Outstanding', FieldKind.money),
      // Both accepted by loans.py and both simply left out here, so a loan added
      // from the phone lost its start date and any note the person wrote about it.
      ModuleField('start_date', 'Started', FieldKind.date),
      ModuleField('next_due_date', 'Next due', FieldKind.date),
      ModuleField('status', 'Status', FieldKind.choice,
          choices: ['active', 'closed']),
      ModuleField('notes', 'Notes', FieldKind.note),
    ],
  ),
  ModuleSpec(
    key: 'insurance',
    label: 'Insurance',
    icon: Icons.health_and_safety_outlined,
    colour: Color(0xFF0369A1),
    titleField: 'provider',
    subtitleField: 'policy_no',
    amountField: 'premium',
    dateField: 'renewal_date',
    blurb: 'Policies and when they renew',
    fields: [
      ModuleField('provider', 'Provider', FieldKind.text, required: true),
      ModuleField('policy_type', 'Kind', FieldKind.text),
      ModuleField('policy_no', 'Policy number', FieldKind.text),
      ModuleField('premium', 'Premium', FieldKind.money),
      ModuleField('sum_assured', 'Sum assured', FieldKind.money),
      // half_yearly with an underscore. The hyphen version is not a value this
      // column has, and prettyChoice() is what makes it read properly on screen.
      ModuleField('frequency', 'Paid', FieldKind.choice,
          choices: ['monthly', 'quarterly', 'half_yearly', 'yearly']),
      ModuleField('renewal_date', 'Renews', FieldKind.date),
    ],
  ),
  ModuleSpec(
    key: 'investments',
    label: 'Investments',
    icon: Icons.trending_up_outlined,
    colour: Color(0xFF047857),
    titleField: 'name',
    subtitleField: 'broker',
    amountField: 'current_value',
    dateField: 'maturity_date',
    blurb: 'What it was worth, and what it is worth',
    fields: [
      ModuleField('name', 'What', FieldKind.text, required: true),
      ModuleField('broker', 'Where', FieldKind.text),
      ModuleField('invest_type', 'Kind', FieldKind.text),
      ModuleField('invested_amount', 'Invested', FieldKind.money),
      ModuleField('current_value', 'Worth now', FieldKind.money),
      ModuleField('units', 'Units', FieldKind.number),
      ModuleField('maturity_date', 'Matures', FieldKind.date),
    ],
  ),
];

ModuleSpec? moduleByKey(String key) {
  for (final m in kModules) {
    if (m.key == key) return m;
  }
  return null;
}

/// What a module is CALLED, which is not what it is keyed by.
///
/// The key is in `user_modules` on the server, in the storage path under
/// PRIVATE_ROOT, and in the API route that `guard()` protects — 'documents'
/// appears over forty times in this app alone. So the key never changes and
/// the name is free, which is the only reason renaming two modules is a
/// morning's work rather than a migration.
///
/// ONE PLACE, because the names were in eight: the Modules grid, the
/// navigation bar, Collections, the Documents screen's three titles, the
/// gallery's album picker and vivid Home. Eight copies of a word is eight
/// chances for a rename to be seven-eighths done.
String moduleName(String key) => switch (key) {
      // "Files" and "Media" everywhere, phone and web alike, at the owner's
      // request (4 Dec 2026): Files holds folders, versions and a trash;
      // Media holds photos and videos.
      'documents' => 'Files',
      'gallery' => 'Media',
      _ => _specName(key),
    };

/// The same module in a space too tight for the full name — a navigation tab
/// beside five one-word labels, or a chip. Both names are one word now, so
/// this matches moduleName; it stays so callers need not change.
String moduleShortName(String key) => moduleName(key);

String _specName(String key) {
  for (final m in kModules) {
    if (m.key == key) return m.label;
  }
  return prettyChoice(key);
}

/// The two the app is really for, in the order they should lead.
///
/// Photographs and files are what somebody opens SafeNest to find; the rest is
/// the bonus. They sort first in the Modules grid and are the first shortcuts
/// on Home.
const kMainModules = ['gallery', 'documents'];

/// EVERY module key the app can show — not just the record ones.
///
/// `kModules` is the seven modules that share the generic list-and-sheet.
/// Gallery, Documents and Vault are screens of their own and are not in it, and
/// that is the whole of the following bug:
///
///   home_screen.dart built its "allow everything" set as
///   `{...kModules.map((m) => m.key), 'vault', 'documents'}` — which omits
///   GALLERY. That set is used on three paths: an admin, a user whose
///   permissions come back empty, and a user whose permissions could not be
///   fetched. On all three the Gallery tab was filtered straight out of the
///   navigation bar, and `_open('gallery')` found no tab, no ModuleSpec and no
///   special case, so the Modules tile and the Dashboard shortcut did nothing
///   at all.
///
///   The module was never removed or disabled. It was unreachable, for the
///   administrator most of all, in every build from 0.4.0 onward.
///
/// One list, so the next screen that needs "all of them" cannot get a different
/// answer from this one.
final kAllModuleKeys = <String>{
  for (final m in kModules) m.key,
  'habits',
  'gallery',
  'documents',
  'vault',
  'notes',
  'memory',
  'track',
};

/// The colour and glyph for ONE row, which is not always the module's own.
///
/// Every row on a screen being the same colour is what made these lists look
/// like a spreadsheet. The web app does not do that: Todos.tsx colours a task by
/// its priority (high red, medium amber, low green) and Reminders.tsx colours a
/// reminder by the module it belongs to, so a card reminder is pink and an
/// insurance one is blue. That is colour carrying meaning rather than decoration,
/// and it is the difference between scanning a list and reading it.
({Color colour, IconData icon}) rowAccent(
    ModuleSpec s, Map<String, dynamic> r) {
  switch (s.key) {
    case 'expenses':
      // Money in and money out should never be the same colour. This is the one
      // list where the wrong glance costs you a wrong belief about your month.
      final income = '${r['kind']}' == 'income';
      return (
        colour: income ? kOk : const Color(0xFFF59E0B),
        icon: income ? Icons.south_west : Icons.north_east,
      );
    case 'todos':
      const byPriority = {
        'high': kDanger,
        'medium': kWarn,
        'low': kOk,
      };
      final done = '${r['status']}' == 'done';
      return (
        colour: done ? kOk : (byPriority['${r['priority']}'] ?? kWarn),
        icon: done ? Icons.check : Icons.flag_outlined,
      );
    case 'reminders':
      // Belongs-to drives the colour, exactly as the web list does.
      final mod = '${r['module_ref'] ?? ''}';
      final owner = moduleByKey(mod == 'todo' ? 'todos' : mod);
      return (
        colour: r['is_done'] == 1 ? kOk : (owner?.colour ?? s.colour),
        icon: r['is_done'] == 1
            ? Icons.check
            : (owner?.icon ?? Icons.notifications_outlined),
      );
    case 'cards':
    case 'loans':
      // Paid is the single fact worth reading off a bill without opening it.
      final paid = r['paid_this_month'] == true;
      return (
        colour: paid ? kOk : s.colour,
        icon: paid ? Icons.check : s.icon,
      );
    case 'investments':
      // Up or down against what was put in. Green for a gain is the one colour
      // convention nobody has to be taught.
      final put = _num(r['invested_amount']);
      final now = _num(r['current_value']);
      if (put != null && now != null && put > 0) {
        final up = now >= put;
        return (
          colour: up ? kOk : kDanger,
          icon: up ? Icons.trending_up : Icons.trending_down,
        );
      }
      return (colour: s.colour, icon: s.icon);
    default:
      return (colour: s.colour, icon: s.icon);
  }
}

double? _num(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
