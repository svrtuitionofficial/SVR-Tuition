import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

class BatchLite {
  final String id;
  final String name;
  const BatchLite({required this.id, required this.name});
}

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

    void close() => Navigator.of(context).pop();

    void handleBatchChange(String id) {
      selectedBatchId.value = id;
      final batchName = batches.where((b) => b.id == id).firstOrNull?.name ?? '';
      if (title.value.isEmpty || title.value.startsWith('Announcement:')) title.value = 'Announcement: $batchName';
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
      isSending.value = true;
      try {
        final data = await api<Map<String, dynamic>?>('/api/tutor/batches/${selectedBatchId.value}/message', method: 'POST', body: {'title': title.value, 'body': body.value});
        // The route answers 200 with `success:false` ("No active students to message"): not a send.
        if (data?['success'] == false) {
          toast.error((data?['message'] as String?) ?? 'Message was not sent');
          return;
        }
        toast.success((data?['message'] as String?) ?? 'Message broadcasted successfully!');
        if (context.mounted) close();
      } catch (e) {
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
                AppInput(label: 'Subject / Title', placeholder: "e.g. Tomorrow's Class Update", value: title.value, onChanged: (v) => title.value = v),
                AppInput(label: 'Message Body', placeholder: 'Type your announcement here...', value: body.value, onChanged: (v) => body.value = v, multiline: true),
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
