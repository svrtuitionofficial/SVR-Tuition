import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../lib/confirm.dart';
import '../../../lib/haptics.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

class BatchLite {
  final String id;
  final String name;
  const BatchLite({required this.id, required this.name});
}

const _titleMax = 100;
const _bodyMax = 1000;

/// One tap fills title + body; the tutor edits before sending.
const _templates = <({String label, String title, String body})>[
  (label: 'Class cancelled today', title: 'Class cancelled today', body: "Today's class is cancelled. We will share the next class timing soon."),
  (label: 'Test tomorrow', title: 'Test tomorrow', body: "Reminder: there is a test in tomorrow's class. Please revise the recent chapters."),
  (label: 'Bring notebook', title: 'Bring your notebook', body: 'Please bring your notebook to the next class.'),
  (label: 'Fee reminder', title: 'Fee reminder', body: 'This is a gentle reminder to clear your pending tuition fee. Please ignore if already paid.'),
];

/// Ports DashboardBatchMessage (batch picker) and BatchMessageDialog (fixed batch).
/// [fixedBatch]: when set, the sheet is locked to this batch (BatchMessageDialog on /tutor/batches).
Future<void> showBatchMessageSheet(BuildContext context, {required List<BatchLite> batches, BatchLite? fixedBatch}) {
  return showAppSheet<void>(
    context,
    title: fixedBatch != null ? 'Message ${fixedBatch.name}' : 'Broadcast to Batch',
    subtitle: fixedBatch != null ? 'Broadcast a push notification to all students in this batch.' : 'Select a batch and send a push notification to all enrolled students.',
    scroll: false,
    builder: (_) => _BatchMessageBody(batches: batches, fixedBatch: fixedBatch),
  );
}

class _BatchMessageBody extends HookConsumerWidget {
  final List<BatchLite> batches;
  final BatchLite? fixedBatch;
  const _BatchMessageBody({required this.batches, required this.fixedBatch});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final initial = fixedBatch ?? batches.firstOrNull;
    final selectedBatchId = useState<String>(initial?.id ?? '');
    final title = useState(initial != null ? 'Announcement: ${initial.name}' : '');
    final body = useState('');
    final isSending = useState(false);
    // The route's status line once sent; the form gives way to the result.
    final sent = useState<String?>(null);

    void close() => Navigator.of(context).pop();

    String batchName(String id) => fixedBatch?.name ?? batches.where((b) => b.id == id).firstOrNull?.name ?? '';

    void handleBatchChange(String id) {
      selectedBatchId.value = id;
      if (title.value.isEmpty || title.value.startsWith('Announcement:')) title.value = 'Announcement: ${batchName(id)}';
    }

    void applyTemplate(({String label, String title, String body}) t) {
      haptics.selection();
      title.value = t.title;
      body.value = t.body;
    }

    void viewReceipts() {
      final router = GoRouter.of(context);
      // Opened from the Broadcasts screen itself: closing the sheet already shows the receipts.
      final alreadyThere = router.routerDelegate.currentConfiguration.uri.path == '/tutor/broadcasts';
      close();
      if (!alreadyThere) router.push('/tutor/broadcasts');
    }

    Future<void> handleSend() async {
      if (selectedBatchId.value.isEmpty) {
        toast.error('Please select a batch');
        return;
      }
      if (title.value.trim().isEmpty || body.value.trim().isEmpty) {
        toast.error('Please enter both title and message');
        return;
      }
      final name = batchName(selectedBatchId.value);
      final ok = await confirm(
        context,
        'Every active student in $name gets "${title.value.trim()}" as a chat message and a push notification.',
        title: 'Send to $name?',
        confirmLabel: 'Send',
      );
      if (!ok || !context.mounted) return;
      isSending.value = true;
      try {
        final data = await api<Map<String, dynamic>?>('/api/tutor/batches/${selectedBatchId.value}/message', method: 'POST', body: {'title': title.value, 'body': body.value});
        // The chat message is the delivery, push is a bonus. Older deployments answer 200 + `success:false` when
        // nobody has push enabled even though every message was saved, so only an `error` field means "not sent".
        final error = data?['error'];
        if (error is String && error.isNotEmpty) {
          haptics.errorPattern();
          toast.error((data?['message'] as String?) ?? error);
          return;
        }
        haptics.successPattern();
        final details = data?['details'] is Map ? data!['details'] as Map : const {};
        final messaged = (data?['messages'] as num?) ?? (details['active'] as num?);
        final pushed = (data?['pushed'] as num?) ?? (details['sent'] as num?);
        if (context.mounted) {
          sent.value = messaged != null
              ? 'Sent to ${messaged.toInt()} student${messaged == 1 ? '' : 's'}${pushed != null ? ' (push to ${pushed.toInt()})' : ''}.'
              : (data?['message'] as String?) ?? 'Message broadcasted successfully!';
        }
      } catch (e) {
        haptics.errorPattern();
        if (e is ApiError) {
          final b = e.body;
          toast.error((b is Map ? b['error'] as String? : null) ?? (e.message.isNotEmpty ? e.message : 'Failed to send message'));
        } else {
          toast.error('An unexpected error occurred');
        }
      } finally {
        if (context.mounted) isSending.value = false;
      }
    }

    if (sent.value != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Icon(LucideIcons.circleCheck, size: 40, color: Palette.emerald[600]),
          AppText('Sent to ${batchName(selectedBatchId.value)}', variant: TextVariant.heading, textAlign: TextAlign.center),
          AppText(sent.value!, tone: TextTone.muted, textAlign: TextAlign.center),
          Row(
            spacing: Spacing.md,
            children: [
              Expanded(child: AppButton(title: 'Done', variant: ButtonVariant.outline, onPressed: close)),
              Expanded(
                flex: 2,
                child: AppButton(title: 'View read receipts', icon: const Icon(LucideIcons.checkCheck, size: 16, color: Palette.white), onPressed: viewReceipts),
              ),
            ],
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                if (fixedBatch == null)
                  AppSelect<String>(
                    label: 'Target Batch',
                    value: selectedBatchId.value,
                    options: [for (final b in batches) SelectOption(value: b.id, label: b.name)],
                    onChanged: handleBatchChange,
                  ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      for (final t in _templates)
                        AppChip(label: t.label, selected: title.value == t.title && body.value == t.body, outline: true, icon: LucideIcons.sparkles, onTap: () => applyTemplate(t)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    AppInput(label: 'Subject / Title', placeholder: "e.g. Tomorrow's Class Update", value: title.value, onChanged: (v) => title.value = v, maxLength: _titleMax),
                    _Counter(title.value.length, _titleMax),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    AppInput(label: 'Message Body', placeholder: 'Type your announcement here...', value: body.value, onChanged: (v) => body.value = v, multiline: true, maxLength: _bodyMax),
                    _Counter(body.value.length, _bodyMax),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Row(
            spacing: Spacing.md,
            children: [
              Expanded(flex: 10, child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: close, disabled: isSending.value)),
              Expanded(
                flex: 14,
                child: AppButton(
                  title: isSending.value ? 'Broadcasting...' : fixedBatch != null ? 'Send Message' : 'Send Broadcast',
                  onPressed: handleSend,
                  loading: isSending.value,
                  color: Palette.pink[600],
                  icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// "42 / 100" under a field; amber in the last 10%.
class _Counter extends StatelessWidget {
  final int length;
  final int max;
  const _Counter(this.length, this.max);

  @override
  Widget build(BuildContext context) => AppText(
        '$length / $max',
        variant: TextVariant.small,
        tone: TextTone.muted,
        color: length >= max * 0.9 ? Palette.amber[600] : null,
        textAlign: TextAlign.right,
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      );
}
