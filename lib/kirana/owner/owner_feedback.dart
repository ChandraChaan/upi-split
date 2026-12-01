import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kirana_core/kirana_core.dart';

import '../util/labels.dart';
import '../widgets/common.dart';

/// Feedback status: new (to read), replied (answered by mail or on Play),
/// fixed (in a release).
const feedbackStatuses = ['new', 'replied', 'fixed'];

String feedbackStatus(Map<String, dynamic> m) {
  final status = m['status'];
  if (status is String && feedbackStatuses.contains(status)) return status;
  return m['done'] == true ? 'fixed' : 'new';
}

/// What people wrote in Shop → More → Settings → Send feedback.
class OwnerFeedbackTab extends StatefulWidget {
  const OwnerFeedbackTab({super.key, this.shopNameOf});

  /// Looks up the sender's shop, once the console's numbers have loaded.
  final String Function(String uid)? shopNameOf;

  @override
  State<OwnerFeedbackTab> createState() => _OwnerFeedbackTabState();
}

class _OwnerFeedbackTabState extends State<OwnerFeedbackTab>
    with AutomaticKeepAliveClientMixin {
  late final Stream<QuerySnapshot<Json>> _stream;
  String _show = 'new';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _stream = context.session.db
        .collection('feedback')
        .orderBy('at', descending: true)
        .limit(200)
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return StreamBuilder<QuerySnapshot<Json>>(
      stream: _stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not read feedback.'));
        }
        final all = snapshot.data?.docs;
        if (all == null) return const LoadingState();
        int count(String s) =>
            all.where((d) => feedbackStatus(d.data()) == s).length;
        final docs = [
          for (final d in all)
            if (_show == 'all' || feedbackStatus(d.data()) == _show) d,
        ];
        return ListView(
          key: const Key('owner_feedback'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'new', label: Text('New ${count('new')}')),
                ButtonSegment(
                  value: 'replied',
                  label: Text('Replied ${count('replied')}'),
                ),
                ButtonSegment(
                  value: 'fixed',
                  label: Text('Fixed ${count('fixed')}'),
                ),
                ButtonSegment(value: 'all', label: Text('All ${all.length}')),
              ],
              selected: {_show},
              onSelectionChanged: (s) => setState(() => _show = s.first),
            ),
            const SizedBox(height: 8),
            if (docs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('Nothing here.')),
              ),
            for (final d in docs)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _FeedbackCard(
                  key: ValueKey('feedback_${d.id}'),
                  doc: d,
                  shopName: widget.shopNameOf?.call(_uid(d.data())) ?? '',
                ),
              ),
          ],
        );
      },
    );
  }
}

String _uid(Map<String, dynamic> m) =>
    m['uid'] is String ? m['uid'] as String : '';

class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard({super.key, required this.doc, required this.shopName});

  final QueryDocumentSnapshot<Json> doc;
  final String shopName;

  Future<void> _update(BuildContext context, Json change) async {
    try {
      await doc.reference.update(change);
    } catch (e) {
      debugPrint('Feedback update failed: $e');
      if (context.mounted) showMessage(context, 'Could not save.');
    }
  }

  Future<void> _note(BuildContext context, String current) async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _NoteDialog(note: current),
    );
    if (note != null && context.mounted) await _update(context, {'note': note});
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await confirm(
      context,
      title: 'Delete this feedback?',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    try {
      await doc.reference.delete();
    } catch (e) {
      debugPrint('Feedback delete failed: $e');
      if (context.mounted) showMessage(context, 'Could not delete.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = doc.data();
    final theme = Theme.of(context);
    final at = m['at'];
    final status = feedbackStatus(m);
    final note = m['note'] is String ? m['note'] as String : '';
    final uid = _uid(m);
    final (IconData icon, String kind) = switch (m['kind']) {
      'problem' => (Icons.build_outlined, 'Problem'),
      'praise' => (Icons.favorite_border, 'Thanks'),
      _ => (Icons.lightbulb_outline, 'Idea'),
    };
    final meta = [
      if (shopName.isNotEmpty) shopName,
      for (final key in const ['lang', 'v', 'os'])
        if (m[key] is String && (m[key] as String).isNotEmpty) m[key] as String,
      if (at is Timestamp) formatDateTime(at.toDate(), 'en'),
    ].join(' · ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text(kind, style: theme.textTheme.labelLarge),
                const Spacer(),
                IconButton(
                  tooltip: 'Copy account id',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.person_search_outlined, size: 20),
                  onPressed: () async {
                    // Looked up under Authentication in the Firebase console
                    // when a reply by email is needed.
                    await Clipboard.setData(ClipboardData(text: uid));
                    if (context.mounted) {
                      showMessage(context, 'Account id copied.');
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Delete',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline, size: 20),
                  onPressed: () => _delete(context),
                ),
              ],
            ),
            SelectableText(
              m['text'] is String ? m['text'] as String : '',
              style: theme.textTheme.bodyLarge,
            ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Note: $note', style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 6),
            Text(meta, style: theme.textTheme.bodySmall),
            Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final s in feedbackStatuses)
                  ChoiceChip(
                    label: Text(s),
                    selected: status == s,
                    onSelected: (_) =>
                        _update(context, {'status': s, 'done': s != 'new'}),
                  ),
                TextButton.icon(
                  onPressed: () => _note(context, note),
                  icon: const Icon(Icons.edit_note),
                  label: const Text('Note'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Owns its text controller, so it lives until the dialog has finished closing.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.note});

  final String note;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _controller = TextEditingController(text: widget.note);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Note'),
      content: TextField(
        key: const Key('feedback_note'),
        controller: _controller,
        autofocus: true,
        maxLines: 3,
        maxLength: 500,
        decoration: const InputDecoration(hintText: 'What was done'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
