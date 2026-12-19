import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/device_profile.dart';
import '../../lib/file_validation.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'message_bubble.dart' show kChatAccent;
import 'voice_note_widgets.dart';

/// Quick Doubts horizontal strip (high-visibility & scrollable). Tapping a chip fills the composer.
class QuickDoubtsBar extends ConsumerWidget {
  final List<String> prompts;
  final ValueChanged<String> onPick;
  const QuickDoubtsBar({super.key, required this.prompts, required this.onPick});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.only(left: 12, top: 8, bottom: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xff0f172a) : const Color(0xfff8fafc),
        border: Border(top: BorderSide(color: c.cardBorder, width: 0.5)),
      ),
      child: Row(
        spacing: 8,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              const Icon(LucideIcons.sparkles, size: 12, color: kChatAccent),
              Text('Quick Doubts:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: c.foreground)),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
              padding: const EdgeInsets.only(right: 16),
              child: Row(
                spacing: 8,
                children: [
                  for (final p in prompts)
                    Tap(
                      onTap: () => onPick(p),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 34),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : const Color(0xffeef2ff),
                          border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : const Color(0xffc7d2fe)),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          p,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, height: 16 / 12, color: isDark ? const Color(0xffa5b4fc) : const Color(0xff4f46e5), leadingDistribution: TextLeadingDistribution.even),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sleek compact message composer: attach / multiline input / send. Only the send button listens to the
/// controller, so typing never rebuilds the composer row or the thread above it.
class ChatComposer extends ConsumerWidget {
  final TextEditingController controller;
  final String peerFirstName;
  final bool sending;
  final VoidCallback onSend;
  final VoidCallback onAttach;
  final ValueChanged<PickedFile>? onSendVoiceNote;
  /// false when the account is payment-locked or suspended: the field, attach and send are inert
  /// and the hint explains why (the send path is blocked server-side too).
  final bool enabled;
  final String? disabledHint;
  const ChatComposer({super.key, required this.controller, required this.peerFirstName, required this.sending, required this.onSend, required this.onAttach, this.onSendVoiceNote, this.enabled = true, this.disabledHint});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final roundBtnBg = isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!;
    final roundBtnBorder = isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!;
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    return Container(
      padding: EdgeInsets.only(left: 12, right: 12, top: 6, bottom: bottom > 0 ? bottom + 2 : 8),
      decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.cardBorder, width: 0.5))),
      child: Row(
        spacing: 8,
        children: [
          // Attachment button
          Tap(
            onTap: enabled ? onAttach : null,
            enabled: enabled,
            semanticsLabel: 'Attach photo or document',
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: roundBtnBg, border: Border.all(color: roundBtnBorder), shape: BoxShape.circle),
              child: Center(child: Icon(LucideIcons.paperclip, size: 18, color: c.foreground)),
            ),
          ),
          if (onSendVoiceNote != null)
            VoiceNoteRecorderButton(
              enabled: enabled && !sending,
              onRecorded: onSendVoiceNote!,
            ),
          // Text input container
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 40, maxHeight: 90),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(255, 255, 255, 0.05) : Palette.slate[50],
                border: Border.all(color: c.cardBorder),
                borderRadius: BorderRadius.circular(20),
              ),
              child: TextField(
                controller: controller,
                enabled: enabled,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                textCapitalization: TextCapitalization.sentences,
                textAlignVertical: TextAlignVertical.center,
                cursorColor: c.primary,
                style: TextStyle(fontSize: 13.5, color: c.foreground),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: enabled ? 'Message $peerFirstName...' : (disabledHint ?? 'Messaging is unavailable'),
                  hintStyle: TextStyle(fontSize: 13.5, color: c.mutedForeground),
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                ),
              ),
            ),
          ),
          // Send button
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final disabled = !enabled || value.text.trim().isEmpty || sending;
              return Tap(
                onTap: disabled ? null : onSend,
                enabled: !disabled,
                semanticsLabel: 'Send message',
                child: Opacity(
                  opacity: disabled ? 0.45 : 1,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: kChatAccent,
                      shape: BoxShape.circle,
                      boxShadow: shadows ? const [BoxShadow(color: Color(0x4d5B4DF0), blurRadius: 5)] : null,
                    ),
                    child: Center(
                      child: sending
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Palette.white))
                          : const Icon(LucideIcons.send, size: 16, color: Palette.white),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
