import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/retry.dart';
import '../../lib/announcements.dart';
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Compose-and-send sheet for a fixed audience ("Notify family", "Message batch"). Resolves true when sent.
///
/// [recipients]: each `all` | `role:<role>` | `batch:<id>` | `student:<id>` | `family:<studentId>`.
/// [audienceLabel] is what the sender reads ("Arun's family", "4 families", "Maths – Batch A").
Future<bool> showAnnounceSheet(
  BuildContext context, {
  required List<String> recipients,
  required String audienceLabel,
  String? title,
  String? message,
  String type = 'announcement',
  String priority = 'normal',
  String? link,
}) async {
  final sent = await showAppSheet<bool>(
    context,
    title: 'Send message',
    subtitle: 'To $audienceLabel',
    builder: (ctx) => AnnounceForm(
      recipients: recipients,
      audienceLabel: audienceLabel,
      initialTitle: title,
      initialMessage: message,
      type: type,
      initialPriority: priority,
      link: link,
      onSent: (_) => Navigator.of(ctx).pop(true),
    ),
  );
  return sent == true;
}

/// Title + message + delivery options + Send. The audience comes from the caller: fixed in
/// [showAnnounceSheet], chosen above the form on the Announcements screen.
class AnnounceForm extends HookConsumerWidget {
  final List<String> recipients;
  final String audienceLabel;
  final String? initialTitle;
  final String? initialMessage;
  final String type;
  final String initialPriority;
  final String? link;

  /// Owned by the caller when it fills the form itself (templates, "Send again").
  final TextEditingController? titleController;
  final TextEditingController? messageController;

  /// Overrides [type] (a template's own type).
  final ValueNotifier<String>? typeOverride;
  final void Function(AnnounceResult result) onSent;

  /// Replaces [sendAnnouncement] in tests.
  final Future<AnnounceResult> Function({
    required String title,
    required String message,
    required List<String> recipients,
    String? audienceLabel,
    String type,
    String priority,
    String? link,
    bool includeParents,
    bool email,
  })?
  send;

  const AnnounceForm({
    super.key,
    required this.recipients,
    required this.audienceLabel,
    this.initialTitle,
    this.initialMessage,
    this.type = 'announcement',
    this.initialPriority = 'normal',
    this.link,
    this.titleController,
    this.messageController,
    this.typeOverride,
    required this.onSent,
    this.send,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ownTitle = useTextEditingController(text: initialTitle ?? '');
    final ownMessage = useTextEditingController(text: initialMessage ?? '');
    final title = titleController ?? ownTitle;
    final message = messageController ?? ownMessage;
    final includeParents = useState(true);
    final email = useState(false);
    final important = useState(initialPriority == 'high');
    final sending = useState(false);
    final error = useState<String?>(null);
    // Only the counter follows the keystrokes.
    final typed = useListenableSelector(message, () => message.text.characters.length);
    final parentsApply = parentsOptionApplies(recipients);

    Future<void> submit() async {
      if (sending.value) return;
      final problem = validateAnnouncement(title: title.text, message: message.text, recipients: recipients);
      error.value = problem;
      if (problem != null) {
        haptics.errorPattern();
        return;
      }
      final withParents = parentsApply && includeParents.value;
      final reach = [if (withParents) 'parents included', if (email.value) 'also by email'];
      final ok = await confirm(
        context,
        'This sends an app notification${reach.isEmpty ? '' : ' (${reach.join(', ')})'} to $audienceLabel. It cannot be recalled.',
        title: 'Send to $audienceLabel?',
        confirmLabel: 'Send',
      );
      if (!ok || !context.mounted) return;
      sending.value = true;
      try {
        final result = await (send ?? sendAnnouncement)(
          title: title.text,
          message: message.text,
          recipients: recipients,
          audienceLabel: audienceLabel,
          type: typeOverride?.value ?? type,
          priority: important.value ? 'high' : 'normal',
          link: link,
          includeParents: withParents,
          email: email.value,
        );
        haptics.successPattern();
        final people = result.recipientCount == 1 ? '1 person' : '${result.recipientCount} people';
        ref.read(toastProvider).success('Sent to $people', result.emailQueued ? 'Emails are on their way.' : null);
        if (context.mounted) onSent(result);
      } catch (e) {
        haptics.errorPattern();
        final text = isNetworkError(e) ? 'You are offline. Connect to the internet and send again.' : errorMessage(e, 'Could not send. Please try again.');
        error.value = text;
        ref.read(toastProvider).error('Not sent', text);
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    Widget option({required IconData icon, required String label, required String hint, required ValueNotifier<bool> value}) => MergeSemantics(
      child: Row(
        spacing: Spacing.md,
        children: [
          Icon(icon, size: 18, color: c.mutedForeground),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(label, variant: TextVariant.label),
                AppText(hint, variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
          Switch.adaptive(value: value.value, onChanged: sending.value ? null : (v) => value.value = v, activeTrackColor: c.primary),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Spacing.md,
      children: [
        AppInput(
          label: 'Title',
          controller: title,
          required: true,
          placeholder: 'e.g. Holiday on Friday',
          maxLength: announceTitleMax,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.next,
          enabled: !sending.value,
        ),
        AppInput(
          label: 'Message',
          controller: message,
          required: true,
          multiline: true,
          minLines: 4,
          maxLines: 8,
          placeholder: 'What should they know?',
          maxLength: announceMessageMax,
          textCapitalization: TextCapitalization.sentences,
          hint: '$typed / $announceMessageMax',
          enabled: !sending.value,
        ),
        if (parentsApply) option(icon: LucideIcons.users, label: 'Also notify parents', hint: 'Linked parents get the same notification.', value: includeParents),
        option(icon: LucideIcons.mail, label: 'Also email', hint: 'Sent from the centre Gmail to those with an email address.', value: email),
        option(icon: LucideIcons.bellRing, label: 'Mark as important', hint: 'Shown as high priority in the inbox.', value: important),
        if (error.value != null) AppText(error.value!, variant: TextVariant.caption, tone: TextTone.destructive),
        AppButton(
          title: 'Send',
          onPressed: recipients.isEmpty ? null : submit,
          loading: sending.value,
          fullWidth: true,
          icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
        ),
      ],
    );
  }
}
