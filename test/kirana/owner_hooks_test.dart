import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:upi_split/kirana/app_version.dart';
import 'package:upi_split/kirana/notice.dart';
import 'package:upi_split/kirana/screens/settings_screen.dart';
import 'package:upi_split/kirana/usage.dart';

import 'support/harness.dart';

/// What Shop itself does for the owner console: report use, send feedback,
/// show the notice, and clean all of it up with the account.
void main() {
  setUpAll(setUpStrings);

  group('usage', () {
    Future<(FakeFirebaseFirestore, SharedPreferences)> fresh() async {
      SharedPreferences.setMockInitialValues({});
      return (FakeFirebaseFirestore(), await SharedPreferences.getInstance());
    }

    testWidgets(
      'opening Shop reports the day, version, platform and language',
      (t) async {
        final h = await pumpApp(t, language: 'te');
        final usage = (await h.db.doc('usage/u1').get()).data()!;
        expect(usage.keys.toSet(), {'lastSeen', 'v', 'os', 'lang'});
        expect(usage['lastSeen'], isA<Timestamp>());
        expect(usage['v'], testVersion);
        expect(usage['lang'], 'te');
        expect(['android', 'ios', 'web', 'other'], contains(usage['os']));
      },
    );

    testWidgets('nothing is reported before sign-in', (t) async {
      final h = await pumpApp(t, signedIn: false);
      expect((await h.db.collection('usage').get()).docs, isEmpty);
    });

    test('it is written once a day', () async {
      final (db, prefs) = await fresh();
      Future<void> open(DateTime now) => reportUsage(
        db: db,
        prefs: prefs,
        uid: 'u1',
        version: '1.2.0+4',
        language: 'en',
        now: now,
      );
      await open(DateTime(2026, 12, 1, 9));
      await db.doc('usage/u1').delete();
      await open(DateTime(2026, 12, 1, 21));
      expect((await db.doc('usage/u1').get()).exists, isFalse);
      await open(DateTime(2026, 12, 2, 7));
      expect((await db.doc('usage/u1').get()).exists, isTrue);
    });

    test('an update or a language change is reported the same day', () async {
      final (db, prefs) = await fresh();
      final now = DateTime(2026, 12, 1, 9);
      Future<Object?> open(String version, String language) async {
        await reportUsage(
          db: db,
          prefs: prefs,
          uid: 'u1',
          version: version,
          language: language,
          now: now,
        );
        final data = (await db.doc('usage/u1').get()).data()!;
        return '${data['v']} ${data['lang']}';
      }

      expect(await open('1.2.0+4', 'en'), '1.2.0+4 en');
      expect(await open('1.2.1+5', 'en'), '1.2.1+5 en');
      expect(await open('1.2.1+5', 'te'), '1.2.1+5 te');
    });

    test('a second account on the same phone reports too', () async {
      final (db, prefs) = await fresh();
      for (final uid in ['u1', 'u2']) {
        await reportUsage(
          db: db,
          prefs: prefs,
          uid: uid,
          version: '1.2.0+4',
          language: 'en',
        );
      }
      expect((await db.collection('usage').get()).docs, hasLength(2));
    });

    test('the version label reads the way Play shows it', () {
      expect(const AppVersion('1.2.0+4').label, '1.2.0 (4)');
      expect(const AppVersion('').label, '');
      expect(const AppVersion('1.2.0').label, '1.2.0');
    });
  });

  group('feedback', () {
    Future<void> openFeedback(WidgetTester t, Harness h) async {
      await h.open(const SettingsScreen());
      await t.ensureVisible(find.byKey(const Key('send_feedback')));
      await t.tap(find.byKey(const Key('send_feedback')));
      await settle(t);
    }

    testWidgets('a shopkeeper sends a problem report', (t) async {
      final h = await pumpApp(t);
      await openFeedback(t, h);
      await t.tap(find.text('Problem'));
      await t.enterText(
        find.byKey(const Key('feedback_text')),
        '  The receipt cuts off the last line  ',
      );
      await t.tap(find.byKey(const Key('feedback_send')));
      await settle(t);

      final sent = (await h.db.collection('feedback').get()).docs.single.data();
      // Exactly the fields the security rules allow.
      expect(sent.keys.toSet(), {
        'uid',
        'at',
        'kind',
        'text',
        'lang',
        'v',
        'os',
        'done',
      });
      expect(sent['uid'], 'u1');
      expect(sent['kind'], 'problem');
      expect(sent['text'], 'The receipt cuts off the last line');
      expect(sent['lang'], 'en');
      expect(sent['v'], testVersion);
      expect(sent['done'], isFalse);
      expect(find.text('Thank you. Your feedback has been sent.'), findsOne);
    });

    testWidgets('an empty message is not sent', (t) async {
      final h = await pumpApp(t);
      await openFeedback(t, h);
      await t.tap(find.byKey(const Key('feedback_send')));
      await settle(t);
      expect(find.text('Required'), findsOneWidget);
      expect((await h.db.collection('feedback').get()).docs, isEmpty);
    });

    testWidgets('the form is in Telugu for a Telugu shop', (t) async {
      final h = await pumpApp(t, language: 'te');
      await openFeedback(t, h);
      expect(find.text('సమస్య'), findsOneWidget);
      expect(find.text('పంపండి'), findsOneWidget);
    });
  });

  group('notice', () {
    Future<void> publish(
      FirebaseFirestore db, {
      String id = 'n1',
      bool active = true,
      String te = '',
      String link = '',
    }) => db.doc('config/notice').set({
      'id': id,
      'active': active,
      'en': 'Update Shop for faster billing',
      'te': te,
      'link': link,
      'at': Timestamp.now(),
      'by': 'boss',
    });

    final banner = find.byKey(const Key('shop_notice'));

    testWidgets('a published notice shows above the tabs', (t) async {
      await pumpApp(t, beforeStart: publish);
      expect(banner, findsOneWidget);
      expect(find.text('Update Shop for faster billing'), findsOneWidget);
    });

    testWidgets('no notice, no banner', (t) async {
      await pumpApp(t);
      expect(banner, findsNothing);
    });

    testWidgets('a notice taken down is not shown', (t) async {
      await pumpApp(t, beforeStart: (db) => publish(db, active: false));
      expect(banner, findsNothing);
    });

    testWidgets('Telugu shops read the Telugu text when there is one', (
      t,
    ) async {
      await pumpApp(
        t,
        language: 'te',
        beforeStart: (db) => publish(db, te: 'Shop అప్‌డేట్ చేయండి'),
      );
      expect(find.text('Shop అప్‌డేట్ చేయండి'), findsOneWidget);
    });

    testWidgets('Telugu shops read the English text when there is none', (
      t,
    ) async {
      await pumpApp(t, language: 'te', beforeStart: publish);
      expect(find.text('Update Shop for faster billing'), findsOneWidget);
    });

    testWidgets('dismissed, it stays away until a new one is published', (
      t,
    ) async {
      final h = await pumpApp(t, beforeStart: publish);
      await t.tap(find.byKey(const Key('notice_close')));
      await settle(t);
      expect(banner, findsNothing);

      // The same notice saved again, as when it is edited in the console.
      await publish(h.db);
      await settle(t);
      expect(banner, findsNothing);

      await publish(h.db, id: 'n2');
      await settle(t);
      expect(banner, findsOneWidget);
    });

    testWidgets('a notice that arrives mid-sale keeps the typed amount', (
      t,
    ) async {
      final h = await pumpApp(t);
      await t.tap(find.text('7'));
      await t.tap(find.text('5'));
      await settle(t);
      final typed = find.text('₹75');
      final before = typed.evaluate().length;
      expect(before, greaterThan(0));

      await publish(h.db);
      await settle(t);
      expect(banner, findsOneWidget);
      expect(typed.evaluate().length, before);

      await t.tap(find.byKey(const Key('notice_close')));
      await settle(t);
      expect(typed.evaluate().length, before);
    });

    testWidgets(
      'the banner fits a small phone, with the whole text a tap away',
      (t) async {
        final long = List.filled(14, 'Please update Shop today.').join(' ');
        await pumpApp(
          t,
          size: const Size(360, 640),
          beforeStart: (db) => db.doc('config/notice').set({
            'id': 'n1',
            'active': true,
            'en': long.substring(0, Notice.maxLength),
            'te': '',
            'link': 'https://example.com/update',
            'at': Timestamp.now(),
            'by': 'boss',
          }),
        );
        expect(t.getSize(banner).height, lessThan(80));
        await t.tap(banner);
        await settle(t);
        expect(find.byKey(const Key('notice_dialog')), findsOneWidget);
        expect(find.byKey(const Key('notice_open')), findsOneWidget);
        await t.tap(find.byKey(const Key('notice_dismiss')));
        await settle(t);
        expect(banner, findsNothing);
      },
    );

    testWidgets('signing out takes the banner away', (t) async {
      final h = await pumpApp(t, beforeStart: publish);
      await h.session.signOut();
      await settle(t);
      expect(banner, findsNothing);
    });

    test('only https links open', () {
      expect(parseNoticeLink('https://example.com/a')?.host, 'example.com');
      expect(parseNoticeLink(' https://example.com '), isNotNull);
      expect(parseNoticeLink(''), isNull);
      expect(parseNoticeLink('http://example.com'), isNull);
      expect(parseNoticeLink('upi://pay?pa=someone@bank'), isNull);
      expect(parseNoticeLink('javascript:alert(1)'), isNull);
      expect(parseNoticeLink('https://'), isNull);
    });

    test('a notice with a broken shape is not shown', () {
      expect(
        Notice.fromMap(const {'active': true, 'en': 'Hi'}).visible,
        isFalse,
      );
      expect(
        Notice.fromMap(const {'id': 7, 'active': 'yes', 'en': 3}).visible,
        isFalse,
      );
      expect(
        Notice.fromMap(const {'id': 'a', 'active': true, 'en': 'Hi'}).visible,
        isTrue,
      );
    });
  });
}
