import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:kirana_core/kirana_core.dart';

import '../notice.dart';
import '../util/labels.dart';
import '../widgets/common.dart';

/// Writes `config/notice`, the banner every signed-in Shop user sees until
/// they dismiss it. The rules accept the write from an admin only.
class OwnerNoticeTab extends StatefulWidget {
  const OwnerNoticeTab({super.key});

  @override
  State<OwnerNoticeTab> createState() => _OwnerNoticeTabState();
}

class _OwnerNoticeTabState extends State<OwnerNoticeTab>
    with AutomaticKeepAliveClientMixin {
  final _form = GlobalKey<FormState>();
  final _en = TextEditingController();
  final _te = TextEditingController();
  final _link = TextEditingController();
  late final SessionController _session;
  late final Stream<DocumentSnapshot<Json>> _published;
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _session = context.session;
    _published = _session.db.doc('config/notice').snapshots();
  }

  @override
  void dispose() {
    _en.dispose();
    _te.dispose();
    _link.dispose();
    super.dispose();
  }

  DocumentReference<Json> get _doc => _session.db.doc('config/notice');

  Future<void> _write(Json data, String done) async {
    setState(() => _busy = true);
    try {
      await _doc.set({
        ...data,
        'at': FieldValue.serverTimestamp(),
        'by': _session.user!.uid,
      });
      if (mounted) showMessage(context, done);
    } catch (e) {
      debugPrint('Notice write failed: $e');
      if (mounted) showMessage(context, 'Could not save the notice.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publish() async {
    if (!_form.currentState!.validate()) return;
    final ok = await confirm(
      context,
      title: 'Publish this notice?',
      body:
          'Everyone signed in to Shop sees it as a banner the next time the '
          'app is online, until they dismiss it. It replaces the notice '
          'published now, if any.',
      action: 'Publish',
    );
    if (!ok || !mounted) return;
    await _write({
      // A new id each time, so people who dismissed the last one see this.
      'id': DateTime.now().millisecondsSinceEpoch.toRadixString(36),
      'active': true,
      'en': _en.text.trim(),
      'te': _te.text.trim(),
      'link': _link.text.trim(),
    }, 'Published.');
  }

  Future<void> _takeDown(Notice current) => _write({
    'id': current.id,
    'active': false,
    'en': current.en,
    'te': current.te,
    'link': current.link,
  }, 'Taken down.');

  void _edit(Notice current) => setState(() {
    _en.text = current.en;
    _te.text = current.te;
    _link.text = current.link;
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    const gap = SizedBox(height: 12);
    return Form(
      key: _form,
      child: ListView(
        key: const Key('owner_notice'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          const SectionTitle('Published now'),
          StreamBuilder<DocumentSnapshot<Json>>(
            stream: _published,
            builder: (context, snapshot) {
              final data = snapshot.data?.data();
              final current = data == null ? null : Notice.fromMap(data);
              if (snapshot.hasError) {
                return const Text('Could not read the notice.');
              }
              if (current == null || current.en.isEmpty) {
                return const Text('No notice has been published.');
              }
              final at = data?['at'];
              return _NoticeCard(
                notice: current,
                when: at is Timestamp ? at.toDate() : null,
                actions: [
                  TextButton(
                    key: const Key('notice_edit'),
                    onPressed: _busy ? null : () => _edit(current),
                    child: const Text('Edit a copy'),
                  ),
                  if (current.active)
                    TextButton(
                      key: const Key('notice_take_down'),
                      onPressed: _busy ? null : () => _takeDown(current),
                      child: const Text('Take down'),
                    ),
                ],
              );
            },
          ),
          const SectionTitle('New notice'),
          TextFormField(
            key: const Key('notice_en'),
            controller: _en,
            maxLines: 3,
            minLines: 2,
            maxLength: Notice.maxLength,
            decoration: const InputDecoration(labelText: 'English'),
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Write the notice' : null,
            onChanged: (_) => setState(() {}),
          ),
          gap,
          TextFormField(
            key: const Key('notice_te'),
            controller: _te,
            maxLines: 3,
            minLines: 2,
            maxLength: Notice.maxLength,
            decoration: const InputDecoration(
              labelText: 'Telugu (optional)',
              helperText: 'Left empty, Telugu readers see the English.',
            ),
            onChanged: (_) => setState(() {}),
          ),
          gap,
          TextFormField(
            key: const Key('notice_link'),
            controller: _link,
            keyboardType: TextInputType.url,
            maxLength: Notice.maxLinkLength,
            decoration: const InputDecoration(
              labelText: 'Link behind "Open" (optional)',
              hintText: 'https://',
            ),
            validator: (v) =>
                v == null || v.trim().isEmpty || parseNoticeLink(v) != null
                ? null
                : 'Use a full https:// link',
            onChanged: (_) => setState(() {}),
          ),
          if (_en.text.trim().isNotEmpty) ...[
            const SectionTitle('Preview'),
            _NoticeCard(
              notice: Notice(
                id: 'preview',
                active: true,
                en: _en.text,
                te: _te.text,
                link: _link.text,
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('notice_publish'),
            icon: const Icon(Icons.campaign_outlined),
            label: const Text('Publish'),
            onPressed: _busy ? null : _publish,
          ),
          const SizedBox(height: 12),
          Text(
            'This is a banner inside Shop, not a push notification: it '
            'reaches people when they next open the app. Bill splitting has '
            'no account and never shows it.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// A notice in both languages, the way the banner words it.
class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.notice, this.when, this.actions = const []});

  final Notice notice;
  final DateTime? when;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uri = notice.uri;
    final telugu = notice.text('te');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (when != null || !notice.active)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Flag(
                      notice.active ? 'Showing' : 'Taken down',
                      color: notice.active
                          ? KiranaColors.received
                          : theme.colorScheme.outline,
                    ),
                    const SizedBox(width: 8),
                    if (when != null)
                      Flexible(
                        child: Text(
                          formatDateTime(when!, 'en'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            Text(notice.text('en'), style: theme.textTheme.bodyLarge),
            if (telugu != notice.text('en')) ...[
              const SizedBox(height: 6),
              Text(telugu, style: theme.textTheme.bodyLarge),
            ],
            if (uri != null) ...[
              const SizedBox(height: 6),
              Text(
                'Open → $uri',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
            if (actions.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(children: actions),
              )
            else
              const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }
}
