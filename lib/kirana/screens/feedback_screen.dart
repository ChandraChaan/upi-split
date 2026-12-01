import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:kirana_core/kirana_core.dart';
import 'package:provider/provider.dart';

import '../app_version.dart';
import '../widgets/common.dart';

/// The kinds the security rules accept, in the order they are offered.
const feedbackKinds = ['idea', 'problem', 'praise'];
const feedbackMaxLength = 2000;

/// A message to the app's developer, read in the owner console.
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  final _form = GlobalKey<FormState>();
  final _text = TextEditingController();
  String _kind = feedbackKinds.first;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    if (!_form.currentState!.validate()) return;
    final tr = context.trNow;
    final session = context.session;
    final uid = session.user?.uid;
    if (uid == null) return;
    final data = {
      'uid': uid,
      'at': FieldValue.serverTimestamp(),
      'kind': _kind,
      'text': _text.text.trim(),
      'lang': session.language == 'te' ? 'te' : 'en',
      'v': context.read<AppVersion>().value,
      'os': platformName,
      'done': false,
    };
    // Queues offline like every other write; a rejection reaches the root.
    context.read<SyncMonitor>().track(
      'sendFeedback',
      () => session.db.collection('feedback').add(data),
    );
    showMessage(context, tr('feedback_sent'));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final theme = Theme.of(context);
    String label(String kind) => switch (kind) {
      'problem' => tr('feedback_kind_problem'),
      'praise' => tr('feedback_kind_praise'),
      _ => tr('feedback_kind_idea'),
    };
    return Scaffold(
      appBar: KiranaBar(title: tr('send_feedback')),
      body: Form(
        key: _form,
        child: ScrollColumn(
          padding: const EdgeInsets.all(16),
          children: [
            Text(tr('feedback_intro'), style: theme.textTheme.bodyLarge),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              key: const Key('feedback_kind'),
              showSelectedIcon: false,
              segments: [
                for (final kind in feedbackKinds)
                  ButtonSegment(value: kind, label: Text(label(kind))),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('feedback_text'),
              controller: _text,
              minLines: 4,
              maxLines: 10,
              maxLength: feedbackMaxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: tr('feedback_text'),
                alignLabelWithHint: true,
              ),
              validator: V.required(tr),
            ),
            const SizedBox(height: 8),
            Text(
              tr('feedback_privacy'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: BottomAction(
        child: FilledButton(
          key: const Key('feedback_send'),
          onPressed: _send,
          child: Text(tr('feedback_send')),
        ),
      ),
    );
  }
}
