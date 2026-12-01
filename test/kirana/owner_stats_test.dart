import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upi_split/kirana/owner/owner_stats.dart';

void main() {
  // A Tuesday afternoon; "today" runs from midnight.
  final now = DateTime(2026, 12, 1, 15, 30);
  DateTime ago(int days, {int hour = 10}) =>
      DateTime(now.year, now.month, now.day - days, hour);

  UsageRow seen(String uid, int daysAgo, {String v = '1.2.0+4'}) =>
      UsageRow(uid: uid, lastSeen: ago(daysAgo), version: v, os: 'android');

  final shops = [
    ShopDoc(id: 'a', name: 'Lakshmi Traders', createdAt: ago(40)),
    ShopDoc(id: 'b', name: 'Sai Stores', createdAt: ago(2)),
    ShopDoc(id: 'c', name: 'New Corner', createdAt: ago(0, hour: 9)),
    ShopDoc(
      id: 'gone',
      name: 'Old Bazaar',
      createdAt: ago(200),
      deletionRequestedAt: ago(26),
    ),
  ];
  const userShops = {
    'a1': 'a',
    'a2': 'a',
    'a3': 'a',
    'a4': 'a',
    'b1': 'b',
    'c1': 'c',
    'g1': 'gone',
  };
  final usage = [
    seen('a1', 0),
    seen('a2', 6),
    seen('a3', 7, v: '1.1.0+3'),
    seen('b1', 29, v: '1.1.0+3'),
    seen('g1', 30),
  ];

  OwnerStats stats() =>
      ownerStats(shops: shops, userShops: userShops, usage: usage, now: now);

  group('people', () {
    test('everyone with a shop is counted, reporting or not', () {
      expect(stats().users, 7);
      expect(stats().reporting, 5);
      expect(stats().notReporting, 2);
    });

    test('active windows count calendar days, today included', () {
      expect(stats().activeToday, 1);
      // Six days ago is inside the week; seven days ago is not.
      expect(stats().active7, 2);
      expect(stats().active30, 4);
    });

    test('late last night is yesterday, not today', () {
      final s = ownerStats(
        shops: shops,
        userShops: userShops,
        usage: [UsageRow(uid: 'a1', lastSeen: DateTime(2026, 11, 30, 23, 59))],
        now: DateTime(2026, 12, 1, 0, 5),
      );
      expect(s.activeToday, 0);
      expect(s.active7, 1);
    });

    test('a usage time in the future is not counted as active', () {
      final s = ownerStats(
        shops: shops,
        userShops: userShops,
        usage: [UsageRow(uid: 'a1', lastSeen: ago(-2))],
        now: now,
      );
      expect(s.active30, 0);
    });

    test('an account that has never reported is in no window', () {
      final s = ownerStats(
        shops: shops,
        userShops: userShops,
        usage: const [UsageRow(uid: 'a1')],
        now: now,
      );
      expect(s.reporting, 1);
      expect(s.active30, 0);
    });
  });

  group('shops', () {
    test('a shop waiting to be erased is not counted as a shop', () {
      expect(stats().shops, 3);
      expect(stats().toErase, 1);
    });

    test('new and used shops', () {
      expect(stats().newShops7, 2);
      expect(stats().newShops30, 2);
      expect(stats().activeShops7, 1);
    });

    test('new shops by day covers 14 days, oldest first', () {
      final days = stats().newShopsByDay;
      expect(days, hasLength(14));
      expect(days.first.day, DateTime(2026, 11, 18));
      expect(days.last.day, DateTime(2026, 12, 1));
      expect(days.last.count, 1);
      expect(days[11].count, 1);
      expect(days.fold<int>(0, (total, d) => total + d.count), 2);
    });

    test('shop sizes', () {
      final sizes = {for (final s in stats().shopSizes) s.label: s.count};
      expect(sizes, {'1 person': 2, '4 or more': 1});
      expect(shopSize(0), 'no accounts');
      expect(shopSize(3), '2 to 3 people');
    });
  });

  group('erase queue', () {
    test('the deadline is 30 days after the request', () {
      final shop = shops.last;
      expect(shop.eraseBy, ago(26).add(const Duration(days: 30)));
      expect(shop.daysLeft(now), 4);
      expect(shops.first.daysLeft(now), isNull);
    });

    test('due soon and overdue', () {
      expect(stats().eraseDueSoon, 1);
      expect(stats().eraseOverdue, 0);
      final late = ownerStats(
        shops: [ShopDoc(id: 'x', deletionRequestedAt: ago(33))],
        userShops: const {},
        usage: const [],
        now: now,
      );
      expect(late.eraseOverdue, 1);
      expect(late.eraseDueSoon, 1);
      final fresh = ownerStats(
        shops: [ShopDoc(id: 'x', deletionRequestedAt: ago(1))],
        userShops: const {},
        usage: const [],
        now: now,
      );
      expect(fresh.eraseDueSoon, 0);
    });

    test('labels', () {
      expect(erasureLabel(4), 'erase within 4 days');
      expect(erasureLabel(1), 'erase within 1 day');
      expect(erasureLabel(0), 'erase today');
      expect(erasureLabel(-1), '1 day overdue');
      expect(erasureLabel(-3), '3 days overdue');
    });

    test('the erase command names the shop and the project', () {
      expect(
        eraseCommand('abc123'),
        'firebase firestore:delete "businesses/abc123" --recursive '
        '--project kirana-mitra-chandra',
      );
    });
  });

  group('splits', () {
    test('largest first, ties by name, blanks grouped', () {
      final result = shares(['b', 'a', 'b', '', ' ', 'a', 'c']);
      expect(
        [for (final s in result) '${s.label}:${s.count}'],
        ['a:2', 'b:2', 'unknown:2', 'c:1'],
      );
    });

    test('versions come from what accounts report', () {
      final versions = {for (final s in stats().versions) s.label: s.count};
      expect(versions, {'1.2.0+4': 3, '1.1.0+3': 2});
    });
  });

  group('shop rows', () {
    final rows = shopRows(shops: shops, userShops: userShops, usage: usage);

    test('most recently opened first, never-opened last and newest first', () {
      expect([for (final r in rows) r.shop.id], ['a', 'b', 'gone', 'c']);
    });

    test('a shop takes the latest use and the versions of its people', () {
      final a = rows.first;
      expect(a.users, 4);
      expect(a.lastSeen, ago(0));
      expect(a.versions, ['1.2.0+4', '1.1.0+3']);
      expect(rows.last.lastSeen, isNull);
      expect(rows.last.versions, isEmpty);
    });
  });

  group('reading documents', () {
    test('timestamps and missing fields', () {
      final t = Timestamp.fromDate(DateTime(2026, 11, 30, 8));
      final u = UsageRow.fromMap('u', {'lastSeen': t, 'v': '1.2.0+4'});
      expect(u.lastSeen, DateTime(2026, 11, 30, 8));
      expect(u.os, '');
      final s = ShopDoc.fromMap('s', {'name': 'Shop', 'createdAt': t});
      expect(s.toErase, isFalse);
      expect(s.createdAt, DateTime(2026, 11, 30, 8));
    });

    test('a wrong type is treated as missing, not a crash', () {
      final u = UsageRow.fromMap('u', {'lastSeen': 'yesterday', 'v': 7});
      expect(u.lastSeen, isNull);
      expect(u.version, '');
    });
  });

  test('seen ago', () {
    expect(seenAgo(null, now), 'not yet');
    expect(seenAgo(ago(0), now), 'today');
    expect(seenAgo(ago(1), now), 'yesterday');
    expect(seenAgo(ago(12), now), '12 days ago');
  });

  test('days between ignores the time of day and daylight saving', () {
    expect(daysBetween(DateTime(2026, 3, 1, 23), DateTime(2026, 3, 2, 1)), 1);
    expect(daysBetween(DateTime(2026, 12, 1), DateTime(2026, 11, 28)), -3);
  });
}
