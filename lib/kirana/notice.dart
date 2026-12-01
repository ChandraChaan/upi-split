import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:kirana_core/kirana_core.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// The one message the owner console can show to everyone in Shop, kept in
/// `config/notice`. It stands in for push notifications, which would need
/// Cloud Functions and the notification permission (docs/ADMIN.md).
class Notice {
  const Notice({
    required this.id,
    required this.active,
    required this.en,
    this.te = '',
    this.link = '',
  });

  factory Notice.fromMap(Json m) => Notice(
    id: m['id'] is String ? m['id'] as String : '',
    active: m['active'] == true,
    en: m['en'] is String ? m['en'] as String : '',
    te: m['te'] is String ? m['te'] as String : '',
    link: m['link'] is String ? m['link'] as String : '',
  );

  static const maxLength = 280;
  static const maxLinkLength = 300;

  /// Changes on every publish, so a notice dismissed once can be sent again.
  final String id;
  final bool active;
  final String en;
  final String te;
  final String link;

  bool get visible => active && id.isNotEmpty && en.trim().isNotEmpty;

  /// Telugu readers get the English text when no Telugu was written.
  String text(String language) =>
      language == 'te' && te.trim().isNotEmpty ? te.trim() : en.trim();

  /// Only https links open, whatever the document says.
  Uri? get uri => parseNoticeLink(link);
}

Uri? parseNoticeLink(String link) {
  final text = link.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  return uri;
}

/// Follows `config/notice` while the session is ready, and holds the notice
/// to show: published, and not yet dismissed on this phone.
class NoticeWatcher extends ChangeNotifier {
  NoticeWatcher(this.session);

  static const _dismissedKey = 'notice_dismissed';

  final SessionController session;

  StreamSubscription<DocumentSnapshot<Json>>? _sub;
  Notice? _current;

  Notice? get current => _current;

  /// Call whenever the session changes.
  void sync() {
    if (session.stage != SessionStage.ready) {
      stop();
    } else {
      _sub ??= session.db
          .doc('config/notice')
          .snapshots()
          .listen(
            _onDoc,
            // Rules that predate the notice deny the read; Shop carries on.
            onError: (Object e) => debugPrint('Notice unavailable: $e'),
          );
    }
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _set(null);
  }

  void dismiss() {
    final notice = _current;
    if (notice == null) return;
    session.prefs.setString(_dismissedKey, notice.id).ignore();
    _set(null);
  }

  void _onDoc(DocumentSnapshot<Json> doc) {
    final data = doc.data();
    final notice = data == null ? null : Notice.fromMap(data);
    final show =
        notice != null &&
        notice.visible &&
        session.prefs.getString(_dismissedKey) != notice.id;
    _set(show ? notice : null);
  }

  void _set(Notice? next) {
    if (identical(next, _current) || (next == null && _current == null)) return;
    _current = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

/// A two-line strip above Shop's tabs. Short on purpose, so the sell keypad
/// keeps its room; a tap opens the whole notice.
class NoticeBanner extends StatelessWidget {
  const NoticeBanner({super.key, required this.notice});

  final Notice notice;

  Future<void> _read(BuildContext context) {
    final watcher = context.read<NoticeWatcher>();
    final language = context.read<SessionController>().language;
    final tr = Tr(language);
    final uri = notice.uri;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('notice_dialog'),
        icon: const Icon(Icons.campaign_outlined),
        content: SingleChildScrollView(child: Text(notice.text(language))),
        actions: [
          if (uri != null)
            TextButton(
              key: const Key('notice_open'),
              onPressed: () async {
                try {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                } catch (e) {
                  debugPrint('Notice link failed: $e');
                }
              },
              child: Text(tr('notice_open')),
            ),
          FilledButton(
            key: const Key('notice_dismiss'),
            onPressed: () {
              Navigator.pop(ctx);
              watcher.dismiss();
            },
            child: Text(tr('notice_dismiss')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final language = context.select<SessionController, String>(
      (s) => s.language,
    );
    return Material(
      key: const Key('shop_notice'),
      color: scheme.secondaryContainer,
      child: SafeArea(
        bottom: false,
        child: InkWell(
          onTap: () => _read(context),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
            child: Row(
              children: [
                Icon(
                  Icons.campaign_outlined,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    notice.text(language),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onSecondaryContainer),
                  ),
                ),
                IconButton(
                  key: const Key('notice_close'),
                  tooltip: Tr(language).call('notice_dismiss'),
                  icon: const Icon(Icons.close),
                  color: scheme.onSecondaryContainer,
                  onPressed: () => context.read<NoticeWatcher>().dismiss(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
