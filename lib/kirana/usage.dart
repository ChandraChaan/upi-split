import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:kirana_core/kirana_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_version.dart';

const _reportedKey = 'usage_reported';

/// Records that this account opened Shop today, for the owner console's
/// active-user and version counts (docs/ADMIN.md).
///
/// This is everything Shop reports about use: the time, the app version, the
/// platform and the language, in `usage/{uid}`. It is written at most once a
/// day per account, and again only when the version or language changes. The
/// write is not tracked by SyncMonitor: it is not the shopkeeper's work, so a
/// failure (offline, or rules not deployed yet) stays silent.
Future<void> reportUsage({
  required FirebaseFirestore db,
  required SharedPreferences prefs,
  required String uid,
  required String version,
  required String language,
  DateTime? now,
}) async {
  final lang = language == 'te' ? 'te' : 'en';
  final mark = '$uid|${dayKey(now ?? DateTime.now())}|$version|$lang';
  if (prefs.getString(_reportedKey) == mark) return;
  await prefs.setString(_reportedKey, mark);
  try {
    await db.doc('usage/$uid').set({
      'lastSeen': FieldValue.serverTimestamp(),
      'v': version,
      'os': platformName,
      'lang': lang,
    });
  } catch (e) {
    debugPrint('Usage report failed: $e');
  }
}
