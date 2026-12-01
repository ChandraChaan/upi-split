import 'package:cloud_firestore/cloud_firestore.dart' show Timestamp;

/// The numbers on the owner console, worked out from three small sets of
/// documents: `usage` (when each account last opened Shop), `users` (which
/// shop each account belongs to) and the top-level `businesses` documents.
/// Pure functions over plain rows, so they are tested without Firebase
/// (test/kirana/owner_stats_test.dart).

/// The privacy policy promises a flagged shop is erased within this long.
const erasureWindow = Duration(days: 30);

DateTime? _time(Object? v) => switch (v) {
  final Timestamp t => t.toDate(),
  final DateTime d => d,
  _ => null,
};

String _text(Object? v) => v is String ? v : '';

DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

/// Whole calendar days from [from] to [to]; negative when [to] is earlier.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// One account's `usage/{uid}` document.
class UsageRow {
  const UsageRow({
    required this.uid,
    this.lastSeen,
    this.version = '',
    this.os = '',
    this.lang = '',
  });

  factory UsageRow.fromMap(String uid, Map<String, dynamic> m) => UsageRow(
    uid: uid,
    lastSeen: _time(m['lastSeen']),
    version: _text(m['v']),
    os: _text(m['os']),
    lang: _text(m['lang']),
  );

  final String uid;
  final DateTime? lastSeen;
  final String version;
  final String os;
  final String lang;
}

/// A top-level `businesses/{id}` document. Nothing below it is read.
class ShopDoc {
  const ShopDoc({
    required this.id,
    this.name = '',
    this.createdAt,
    this.deletionRequestedAt,
  });

  factory ShopDoc.fromMap(String id, Map<String, dynamic> m) => ShopDoc(
    id: id,
    name: _text(m['name']),
    createdAt: _time(m['createdAt']),
    deletionRequestedAt: _time(m['deletionRequestedAt']),
  );

  final String id;
  final String name;
  final DateTime? createdAt;

  /// Set when the owner deleted their account (docs/ACCOUNT_DELETION.md).
  final DateTime? deletionRequestedAt;

  bool get toErase => deletionRequestedAt != null;
  DateTime? get eraseBy => deletionRequestedAt?.add(erasureWindow);

  /// Days until the promised erasure date; negative once it has passed.
  int? daysLeft(DateTime now) {
    final by = eraseBy;
    return by == null ? null : daysBetween(now, by);
  }
}

/// A shop with what its accounts report.
class ShopRow {
  const ShopRow({
    required this.shop,
    required this.users,
    this.lastSeen,
    this.versions = const [],
  });

  final ShopDoc shop;

  /// Accounts whose profile points at this shop: the owner and their staff.
  final int users;

  /// The most recent time any of them opened Shop, if any reports yet.
  final DateTime? lastSeen;
  final List<String> versions;
}

class Share {
  const Share(this.label, this.count);
  final String label;
  final int count;
}

class DayCount {
  const DayCount(this.day, this.count);
  final DateTime day;
  final int count;
}

class OwnerStats {
  const OwnerStats({
    required this.users,
    required this.reporting,
    required this.activeToday,
    required this.active7,
    required this.active30,
    required this.shops,
    required this.newShops7,
    required this.newShops30,
    required this.activeShops7,
    required this.toErase,
    required this.eraseDueSoon,
    required this.eraseOverdue,
    required this.versions,
    required this.platforms,
    required this.languages,
    required this.shopSizes,
    required this.newShopsByDay,
  });

  /// Accounts that belong to a shop.
  final int users;

  /// Accounts on a version that reports usage. The rest are on older builds.
  final int reporting;
  final int activeToday;
  final int active7;
  final int active30;

  /// Shops not waiting to be erased.
  final int shops;
  final int newShops7;
  final int newShops30;

  /// Shops where someone opened Shop in the last 7 days.
  final int activeShops7;
  final int toErase;

  /// Flagged shops with 7 days or fewer left, including overdue ones.
  final int eraseDueSoon;
  final int eraseOverdue;
  final List<Share> versions;
  final List<Share> platforms;
  final List<Share> languages;
  final List<Share> shopSizes;

  /// New shops for each of the last 14 days, oldest first.
  final List<DayCount> newShopsByDay;

  int get notReporting => users > reporting ? users - reporting : 0;
}

/// Counts [values] and sorts the largest first. Blank values count as [blank].
List<Share> shares(Iterable<String> values, {String blank = 'unknown'}) {
  final counts = <String, int>{};
  for (final v in values) {
    final key = v.trim().isEmpty ? blank : v.trim();
    counts[key] = (counts[key] ?? 0) + 1;
  }
  return [for (final e in counts.entries) Share(e.key, e.value)]..sort(
    (a, b) => b.count != a.count
        ? b.count.compareTo(a.count)
        : a.label.compareTo(b.label),
  );
}

bool _within(DateTime? t, DateTime now, int days) =>
    t != null && daysBetween(t, now) >= 0 && daysBetween(t, now) < days;

/// Joins each shop with the accounts that belong to it. [userShops] maps an
/// account id to its shop id. Most recently opened first; shops that have
/// never reported come last, newest first.
List<ShopRow> shopRows({
  required List<ShopDoc> shops,
  required Map<String, String> userShops,
  required List<UsageRow> usage,
}) {
  final usageByUid = {for (final u in usage) u.uid: u};
  final members = <String, List<String>>{};
  userShops.forEach((uid, shopId) => (members[shopId] ??= []).add(uid));
  final rows = [
    for (final shop in shops)
      () {
        final uids = members[shop.id] ?? const <String>[];
        final seen = [
          for (final uid in uids)
            if (usageByUid[uid] != null) usageByUid[uid]!,
        ];
        DateTime? last;
        for (final u in seen) {
          final t = u.lastSeen;
          if (t != null && (last == null || t.isAfter(last))) last = t;
        }
        return ShopRow(
          shop: shop,
          users: uids.length,
          lastSeen: last,
          versions: [
            for (final s in shares(seen.map((u) => u.version))) s.label,
          ],
        );
      }(),
  ];
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  return rows..sort((a, b) {
    final byUse = (b.lastSeen ?? epoch).compareTo(a.lastSeen ?? epoch);
    if (byUse != 0) return byUse;
    final byAge = (b.shop.createdAt ?? epoch).compareTo(
      a.shop.createdAt ?? epoch,
    );
    return byAge != 0 ? byAge : a.shop.name.compareTo(b.shop.name);
  });
}

OwnerStats ownerStats({
  required List<ShopDoc> shops,
  required Map<String, String> userShops,
  required List<UsageRow> usage,
  required DateTime now,
}) {
  final rows = shopRows(shops: shops, userShops: userShops, usage: usage);
  final open = [
    for (final r in rows)
      if (!r.shop.toErase) r,
  ];
  final flagged = [
    for (final r in rows)
      if (r.shop.toErase) r.shop,
  ];
  int active(int days) =>
      usage.where((u) => _within(u.lastSeen, now, days)).length;
  int created(int days) =>
      open.where((r) => _within(r.shop.createdAt, now, days)).length;
  final today = _day(now);
  return OwnerStats(
    users: userShops.length,
    reporting: usage.where((u) => userShops.containsKey(u.uid)).length,
    activeToday: active(1),
    active7: active(7),
    active30: active(30),
    shops: open.length,
    newShops7: created(7),
    newShops30: created(30),
    activeShops7: open.where((r) => _within(r.lastSeen, now, 7)).length,
    toErase: flagged.length,
    eraseDueSoon: flagged.where((s) => s.daysLeft(now)! <= 7).length,
    eraseOverdue: flagged.where((s) => s.daysLeft(now)! < 0).length,
    versions: shares(usage.map((u) => u.version)),
    platforms: shares(usage.map((u) => u.os)),
    languages: shares(usage.map((u) => u.lang)),
    shopSizes: shares(open.map((r) => shopSize(r.users))),
    newShopsByDay: [
      for (var back = 13; back >= 0; back--)
        () {
          final day = DateTime(today.year, today.month, today.day - back);
          return DayCount(
            day,
            open.where((r) {
              final at = r.shop.createdAt;
              return at != null && daysBetween(at, day) == 0;
            }).length,
          );
        }(),
    ],
  );
}

String shopSize(int users) => switch (users) {
  0 => 'no accounts',
  1 => '1 person',
  2 || 3 => '2 to 3 people',
  _ => '4 or more',
};

/// "today", "yesterday", "5 days ago", or "not yet" for an account or shop
/// that has not reported.
String seenAgo(DateTime? t, DateTime now) {
  if (t == null) return 'not yet';
  final days = daysBetween(t, now);
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  return '$days days ago';
}

/// "erase within 4 days", "erase today", "3 days overdue".
String erasureLabel(int daysLeft) {
  if (daysLeft < 0) {
    return '${-daysLeft} ${daysLeft == -1 ? 'day' : 'days'} overdue';
  }
  if (daysLeft == 0) return 'erase today';
  return 'erase within $daysLeft ${daysLeft == 1 ? 'day' : 'days'}';
}

/// The Firebase CLI command that erases a flagged shop.
String eraseCommand(String shopId) =>
    'firebase firestore:delete "businesses/$shopId" --recursive '
    '--project kirana-mitra-chandra';
