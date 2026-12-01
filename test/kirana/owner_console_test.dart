import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:upi_split/kirana/owner/owner_console.dart';
import 'package:upi_split/kirana/screens/settings_screen.dart';
import 'package:upi_split/kirana/widgets/common.dart';

import 'support/harness.dart';

FirebaseAuth signedInAs({bool admin = false}) => MockFirebaseAuth(
  signedIn: true,
  mockUser: MockUser(
    uid: 'u1',
    email: 'ravi@example.com',
    customClaim: admin ? {'admin': true} : null,
  ),
);

Timestamp daysAgo(int days) =>
    Timestamp.fromDate(DateTime.now().subtract(Duration(days: days)));

/// Two more shops beside the harness's own, one of them waiting to be erased.
Future<void> seedOtherShops(FirebaseFirestore db) async {
  await db.doc('businesses/b2').set({
    'name': 'Sai Stores',
    'ownerUid': 'u3',
    'createdAt': daysAgo(2),
  });
  await db.doc('businesses/b3').set({
    'name': 'Old Bazaar',
    'ownerUid': 'gone',
    'createdAt': daysAgo(200),
    'deletionRequestedAt': daysAgo(26),
    'deletionRequestedBy': 'gone',
  });
  await db.doc('users/u2').set({'businessId': 'b1'});
  await db.doc('users/u3').set({'businessId': 'b2'});
  await db.doc('usage/u2').set({
    'lastSeen': daysAgo(10),
    'v': '1.1.0+3',
    'os': 'web',
    'lang': 'en',
  });
  await db.doc('usage/u3').set({
    'lastSeen': daysAgo(3),
    'v': '1.2.0+4',
    'os': 'android',
    'lang': 'te',
  });
  await db.doc('feedback/f1').set({
    'uid': 'u3',
    'at': daysAgo(1),
    'kind': 'problem',
    'text': 'Receipt share is slow',
    'lang': 'te',
    'v': '1.2.0+4',
    'os': 'android',
    'done': false,
  });
}

void main() {
  setUpAll(setUpStrings);

  Future<void> openConsole(WidgetTester t, Harness h) async {
    await h.open(const SettingsScreen());
    final version = find.byKey(const Key('app_version'));
    await t.scrollUntilVisible(
      version,
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    for (var i = 0; i < 7; i++) {
      await t.tap(version);
    }
    await settle(t);
  }

  Future<Harness> pumpConsole(
    WidgetTester t, {
    bool admin = true,
    Future<void> Function(FirebaseFirestore db)? seedMore,
  }) async {
    final h = await pumpApp(
      t,
      auth: signedInAs(admin: admin),
      beforeStart: seedMore ?? seedOtherShops,
    );
    await openConsole(t, h);
    return h;
  }

  Future<void> openTab(WidgetTester t, String name) async {
    await t.tap(find.widgetWithText(Tab, name));
    await settle(t);
  }

  String stat(WidgetTester t, String label) =>
      t.widget<StatTile>(find.widgetWithText(StatTile, label)).value;

  group('getting in', () {
    testWidgets('settings shows the version', (t) async {
      final h = await pumpApp(t);
      await h.open(const SettingsScreen());
      expect(find.text('UPI Split 1.2.0 (4)'), findsOneWidget);
    });

    testWidgets('six taps on the version open nothing', (t) async {
      final h = await pumpApp(t, auth: signedInAs(admin: true));
      await h.open(const SettingsScreen());
      final version = find.byKey(const Key('app_version'));
      await t.ensureVisible(version);
      for (var i = 0; i < 6; i++) {
        await t.tap(version);
      }
      await settle(t);
      expect(find.byType(OwnerConsoleScreen), findsNothing);
    });

    testWidgets('an ordinary account is told it is not an admin', (t) async {
      await pumpConsole(t, admin: false);
      expect(find.text('ravi@example.com is not an admin.'), findsOneWidget);
      expect(find.text('Account id: u1'), findsOneWidget);
      expect(find.byKey(const Key('owner_overview')), findsNothing);
      expect(find.text('Sai Stores'), findsNothing);
    });

    testWidgets('the admin claim opens the console', (t) async {
      await pumpConsole(t);
      expect(find.byKey(const Key('owner_overview')), findsOneWidget);
    });

    testWidgets('an admins record opens the console without the claim', (
      t,
    ) async {
      await pumpConsole(
        t,
        admin: false,
        seedMore: (db) => db.doc('admins/u1').set({'since': 'test'}),
      );
      expect(find.byKey(const Key('owner_overview')), findsOneWidget);
    });

    testWidgets('check again lets in an account granted meanwhile', (t) async {
      final h = await pumpConsole(t, admin: false);
      expect(find.byKey(const Key('owner_no_access')), findsOneWidget);
      await h.db.doc('admins/u1').set({'since': 'test'});
      await t.tap(find.byKey(const Key('owner_check_again')));
      await settle(t);
      expect(find.byKey(const Key('owner_overview')), findsOneWidget);
    });
  });

  group('overview', () {
    testWidgets('counts people and shops', (t) async {
      await pumpConsole(t);
      expect(stat(t, 'In a shop'), '3');
      // u1 reported when the harness opened Shop; u3 three days ago.
      expect(stat(t, 'Opened today'), '1');
      expect(stat(t, 'Last 7 days'), '2');
      expect(stat(t, 'Last 30 days'), '3');
      // Old Bazaar is waiting to be erased, so it is not a shop any more.
      expect(stat(t, 'Shops'), '2');
      expect(stat(t, 'New in 7 days'), '1');
    });

    testWidgets('the erase queue is flagged and leads to the shop', (t) async {
      await pumpConsole(t);
      expect(find.text('1 shop to erase'), findsOneWidget);
      expect(find.text('1 due within 7 days'), findsOneWidget);
      await t.tap(find.byKey(const Key('owner_erase_card')));
      await settle(t);
      expect(find.text('Old Bazaar'), findsOneWidget);
      expect(find.text('erase within 4 days'), findsOneWidget);
      // The queue is the default filter while anything waits in it.
      expect(find.text('Sai Stores'), findsNothing);
    });

    testWidgets('splits show versions, platforms and languages', (t) async {
      await pumpConsole(t);
      final overview = find.byKey(const Key('owner_overview'));
      await t.dragUntilVisible(
        find.text('Language'),
        overview,
        const Offset(0, -300),
      );
      expect(find.text('1.2.0+4'), findsOneWidget);
      expect(find.text('1.1.0+3'), findsOneWidget);
      expect(find.text('android'), findsOneWidget);
      expect(find.text('web'), findsOneWidget);
    });

    testWidgets('refresh reads again', (t) async {
      final h = await pumpConsole(t);
      await h.db.doc('users/u4').set({'businessId': 'b2'});
      await t.tap(find.byKey(const Key('owner_refresh')));
      await settle(t);
      expect(stat(t, 'In a shop'), '4');
    });
  });

  group('shops', () {
    Future<void> showAll(WidgetTester t) async {
      await openTab(t, 'Shops');
      await t.tap(find.widgetWithText(ChoiceChip, 'All 3'));
      await settle(t);
    }

    testWidgets('lists every shop, most recently used first', (t) async {
      await pumpConsole(t);
      await showAll(t);
      final names = [
        for (final e in find.byType(ListTile).evaluate())
          ((e.widget as ListTile).title! as Text).data,
      ];
      expect(names, ['Lakshmi Traders', 'Sai Stores', 'Old Bazaar']);
      expect(find.textContaining('2 people · opened today'), findsOneWidget);
    });

    testWidgets('search narrows by name', (t) async {
      await pumpConsole(t);
      await showAll(t);
      await t.enterText(find.byType(TextField), 'sai');
      await settle(t);
      expect(find.text('Sai Stores'), findsOneWidget);
      expect(find.text('Lakshmi Traders'), findsNothing);
    });

    testWidgets('a flagged shop shows its deadline and the erase command', (
      t,
    ) async {
      await pumpConsole(t);
      await openTab(t, 'Shops');
      await t.tap(find.text('Old Bazaar'));
      await settle(t);
      expect(
        find.text(
          'firebase firestore:delete "businesses/b3" --recursive '
          '--project kirana-mitra-chandra',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the console never shows a store UPI ID or a customer', (
      t,
    ) async {
      await pumpConsole(t);
      await showAll(t);
      await t.tap(find.text('Lakshmi Traders'));
      await settle(t);
      // Both are in the harness's seed, inside the shop.
      expect(find.textContaining('lakshmi@upi'), findsNothing);
      expect(find.textContaining('Suresh'), findsNothing);
    });
  });

  group('notice', () {
    testWidgets('publishing writes the notice and shows it in Shop', (t) async {
      final h = await pumpConsole(t);
      await openTab(t, 'Notice');
      expect(find.text('No notice has been published.'), findsOneWidget);

      await t.enterText(find.byKey(const Key('notice_en')), 'Update Shop');
      await t.enterText(find.byKey(const Key('notice_te')), 'అప్‌డేట్ చేయండి');
      await t.enterText(
        find.byKey(const Key('notice_link')),
        'https://example.com/update',
      );
      await settle(t);
      final publish = find.byKey(const Key('notice_publish'));
      await t.dragUntilVisible(
        publish,
        find.byKey(const Key('owner_notice')),
        const Offset(0, -300),
      );
      await t.tap(publish);
      await settle(t);
      await t.tap(find.widgetWithText(FilledButton, 'Publish').last);
      await settle(t);

      final saved = (await h.db.doc('config/notice').get()).data()!;
      expect(saved['active'], isTrue);
      expect(saved['en'], 'Update Shop');
      expect(saved['te'], 'అప్‌డేట్ చేయండి');
      expect(saved['link'], 'https://example.com/update');
      expect(saved['by'], 'u1');
      expect(saved['at'], isA<Timestamp>());
      expect(saved['id'], isNotEmpty);
      expect(h.session.stage.name, 'ready');
    });

    testWidgets('a link that is not https is refused', (t) async {
      final h = await pumpConsole(t);
      await openTab(t, 'Notice');
      await t.enterText(find.byKey(const Key('notice_en')), 'Hello');
      await t.enterText(find.byKey(const Key('notice_link')), 'upi://pay');
      await settle(t);
      final publish = find.byKey(const Key('notice_publish'));
      await t.dragUntilVisible(
        publish,
        find.byKey(const Key('owner_notice')),
        const Offset(0, -300),
      );
      await t.tap(publish);
      await settle(t);
      expect(find.text('Use a full https:// link'), findsOneWidget);
      expect((await h.db.doc('config/notice').get()).exists, isFalse);
    });

    testWidgets('taking a notice down keeps its words', (t) async {
      final h = await pumpConsole(
        t,
        seedMore: (db) => db.doc('config/notice').set({
          'id': 'n1',
          'active': true,
          'en': 'Shop closes for an hour tonight',
          'te': '',
          'link': '',
          'at': daysAgo(0),
          'by': 'u1',
        }),
      );
      await openTab(t, 'Notice');
      expect(find.text('Showing'), findsOneWidget);
      await t.tap(find.byKey(const Key('notice_take_down')));
      await settle(t);
      final saved = (await h.db.doc('config/notice').get()).data()!;
      expect(saved['active'], isFalse);
      expect(saved['en'], 'Shop closes for an hour tonight');
      expect(find.text('Taken down'), findsOneWidget);
    });
  });

  group('feedback', () {
    testWidgets('shows what was written, and who by shop only', (t) async {
      await pumpConsole(t);
      await openTab(t, 'Feedback');
      expect(find.text('Receipt share is slow'), findsOneWidget);
      expect(find.textContaining('Sai Stores · te · 1.2.0+4'), findsOneWidget);
      expect(find.text('New 1'), findsOneWidget);
    });

    testWidgets('marking it replied moves it out of new', (t) async {
      final h = await pumpConsole(t);
      await openTab(t, 'Feedback');
      await t.tap(find.widgetWithText(ChoiceChip, 'replied'));
      await settle(t);
      final saved = (await h.db.doc('feedback/f1').get()).data()!;
      expect(saved['status'], 'replied');
      expect(saved['done'], isTrue);
      expect(saved['text'], 'Receipt share is slow');
      expect(find.text('Receipt share is slow'), findsNothing);
      expect(find.text('Replied 1'), findsOneWidget);
    });

    testWidgets('a note is saved with it', (t) async {
      final h = await pumpConsole(t);
      await openTab(t, 'Feedback');
      await t.tap(find.widgetWithText(TextButton, 'Note'));
      await settle(t);
      await t.enterText(find.byKey(const Key('feedback_note')), 'Mailed back');
      await t.tap(find.widgetWithText(FilledButton, 'Save'));
      await settle(t);
      expect(
        (await h.db.doc('feedback/f1').get()).data()!['note'],
        'Mailed back',
      );
      expect(find.text('Note: Mailed back'), findsOneWidget);
    });
  });
}
