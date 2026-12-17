// Credit cards: search, filters and group by bank (17 Dec 2026), the same
// rules as the web screen. Pure, so every rule has a test.

const kNoBank = 'Bank not set';
const kNoNetwork = 'Type not set';

/// Bill filters, in the order the chips show them. '' is "All".
const kBillFilters = <(String, String)>[
  ('', 'All'),
  ('overdue', 'Overdue'),
  ('week', 'Due in 7 days'),
  ('unpaid', 'Not paid'),
  ('paid', 'Paid'),
];

/// Validity filters. '' is "Any".
const kExpiryFilters = <(String, String)>[
  ('', 'Any validity'),
  ('soon', 'Expiring in 60 days'),
  ('expired', 'Expired'),
  ('valid', 'Valid'),
  ('none', 'Not entered'),
];

class CardFilter {
  const CardFilter({this.query = '', this.bill = '', this.expiry = '', this.bank = '', this.network = ''});
  final String query, bill, expiry, bank, network;

  static const none = CardFilter();

  bool get active => query.trim().isNotEmpty || bill.isNotEmpty || expiry.isNotEmpty || bank.isNotEmpty || network.isNotEmpty;

  /// How many of the pickers (not the search) are set: the badge on Filters.
  int get pickers => [bill, expiry, bank, network].where((v) => v.isNotEmpty).length;

  CardFilter copyWith({String? query, String? bill, String? expiry, String? bank, String? network}) => CardFilter(
        query: query ?? this.query,
        bill: bill ?? this.bill,
        expiry: expiry ?? this.expiry,
        bank: bank ?? this.bank,
        network: network ?? this.network,
      );
}

int? _int(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
String _s(dynamic v) => '${v ?? ''}'.trim();

bool cardPaid(Map<String, dynamic> c) => c['paid'] == true || (c['paid'] == null && c['paid_this_month'] == true);
String cardBank(Map<String, dynamic> c) => _s(c['issuer_bank']).isEmpty ? kNoBank : _s(c['issuer_bank']);
String cardNetwork(Map<String, dynamic> c) => _s(c['network']).isEmpty ? kNoNetwork : _s(c['network']);

bool cardBillIs(Map<String, dynamic> c, String f) {
  final paid = cardPaid(c);
  final left = _int(c['days_left']);
  switch (f) {
    case 'overdue':
      return !paid && left != null && left < 0;
    case 'week':
      return !paid && left != null && left >= 0 && left <= 7;
    case 'unpaid':
      return !paid;
    case 'paid':
      return paid;
  }
  return true;
}

bool cardExpiryIs(Map<String, dynamic> c, String f) {
  final has = _s(c['expiry']).isNotEmpty;
  final expired = c['expired'] == true;
  switch (f) {
    case 'soon':
      return c['expires_soon'] == true && !expired;
    case 'expired':
      return expired;
    case 'valid':
      return has && !expired;
    case 'none':
      return !has;
  }
  return true;
}

/// Every word typed must appear in the card's name, bank, type, last four
/// digits or validity — so "hdfc 7103" finds one card.
bool cardMatchesSearch(Map<String, dynamic> c, String q) {
  final hay = [c['bank'], c['issuer_bank'], c['network'], c['last4'], c['expiry']]
      .map(_s)
      .where((s) => s.isNotEmpty)
      .join(' ')
      .toLowerCase();
  return q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(hay.contains);
}

List<Map<String, dynamic>> filterCards(List<Map<String, dynamic>> rows, CardFilter f) => rows
    .where((c) =>
        (f.query.trim().isEmpty || cardMatchesSearch(c, f.query)) &&
        cardBillIs(c, f.bill) &&
        cardExpiryIs(c, f.expiry) &&
        (f.bank.isEmpty || cardBank(c) == f.bank) &&
        (f.network.isEmpty || cardNetwork(c) == f.network))
    .toList();

int _lastFirst(String a, String b, String last) {
  if (a == last && b != last) return 1;
  if (b == last && a != last) return -1;
  return a.toLowerCase().compareTo(b.toLowerCase());
}

/// Each value with how many cards have it, A to Z, "not set" last.
List<(String, int)> cardCounts(List<Map<String, dynamic>> rows, String Function(Map<String, dynamic>) key, String last) {
  final m = <String, int>{};
  for (final r in rows) {
    m.update(key(r), (n) => n + 1, ifAbsent: () => 1);
  }
  final out = m.entries.map((e) => (e.key, e.value)).toList();
  out.sort((a, b) => _lastFirst(a.$1, b.$1, last));
  return out;
}

class CardGroup {
  const CardGroup(this.bank, this.rows);
  final String bank;
  final List<Map<String, dynamic>> rows;

  num get limit => rows.fold<num>(0, (a, c) => a + (num.tryParse('${c['credit_limit'] ?? ''}') ?? 0));
  int get toPay => rows.where((c) => !cardPaid(c)).length;
}

/// Banks A to Z, cards with no bank last; inside a bank the order is kept.
List<CardGroup> groupCardsByBank(List<Map<String, dynamic>> rows) {
  final m = <String, List<Map<String, dynamic>>>{};
  for (final r in rows) {
    m.putIfAbsent(cardBank(r), () => []).add(r);
  }
  final keys = m.keys.toList()..sort((a, b) => _lastFirst(a, b, kNoBank));
  return [for (final k in keys) CardGroup(k, m[k]!)];
}
