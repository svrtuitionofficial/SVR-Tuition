import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/error_reporter.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// "Report a problem": any user describes what went wrong; it lands in Admin › System Health with the screen,
/// app version and device attached (no personal data beyond the account id).
Future<void> showReportProblem(BuildContext context) => showAppSheet<void>(
      context,
      title: 'Report a problem',
      subtitle: 'Goes straight to the SVR Tuition admin',
      builder: (_) => const _ReportProblem(),
    );

const _topics = ['Something crashed', 'A button does nothing', 'Wrong data shown', 'Too slow', 'Other'];

class _ReportProblem extends HookConsumerWidget {
  const _ReportProblem();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final topic = useState(_topics.first);
    final text = useState('');
    final sending = useState(false);
    final valid = text.value.trim().length >= 8;

    Future<void> send() async {
      if (!valid || sending.value) return;
      sending.value = true;
      final ok = await reportProblem('[${topic.value}] ${text.value.trim()}', context: {'topic': topic.value});
      if (!context.mounted) return;
      sending.value = false;
      Navigator.of(context).pop();
      haptics.successPattern();
      if (ok) {
        toast.success('Thanks — report sent', 'The admin can see it now.');
      } else {
        toast.info('Saved — will send when online', 'Your report goes out automatically once you are connected.');
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [
          for (final t in _topics)
            AppChip(
              label: t,
              selected: topic.value == t,
              onTap: () {
                haptics.selection();
                topic.value = t;
              },
            ),
        ]),
        AppInput(
          label: 'What happened?',
          placeholder: 'e.g. On the Homework screen, tapping Submit does nothing after choosing a photo.',
          value: text.value,
          onChanged: (v) => text.value = v,
          multiline: true,
          minLines: 4,
          maxLines: 8,
          maxLength: 1500,
          textCapitalization: TextCapitalization.sentences,
          hint: 'Which screen, what you tapped, what you expected. The screen name and app version are attached automatically.',
        ),
        AppButton(
          title: 'Send report',
          icon: const Icon(LucideIcons.send, size: 18),
          fullWidth: true,
          loading: sending.value,
          disabled: !valid,
          onPressed: send,
        ),
      ],
    );
  }
}
