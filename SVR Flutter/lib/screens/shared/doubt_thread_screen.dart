import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/ai_doubts.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/files.dart';
import '../../lib/upload.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'doubts_screen.dart' show doubtStatus;

class _Data {
  final Doubt doubt;
  final List<DoubtReply> replies;
  final Map<String, String> names;
  const _Data({required this.doubt, required this.replies, required this.names});

  _Data copyWith({Doubt? doubt, List<DoubtReply>? replies}) => _Data(doubt: doubt ?? this.doubt, replies: replies ?? this.replies, names: names);
  Map<String, dynamic> toJson() => {'doubt': doubt.raw, 'replies': replies.map((r) => r.raw).toList(), 'names': names};
  factory _Data.fromJson(Object? json) {
    final j = asMap(json)!;
    return _Data(
      doubt: Doubt.fromJson(asMap(j['doubt'])!),
      replies: (asList(j['replies']) ?? []).map((e) => DoubtReply.fromJson(asMap(e)!)).toList(),
      names: Map<String, String>.from(asMap(j['names']) ?? {}),
    );
  }
}

/// Sender names from the `student` / `sender` embeds. A profile RLS hides embeds as null: that sender falls
/// back to a role label, exactly like a lookup that returned no row.
Map<String, String> threadNames(Doubt doubt, Iterable<DoubtReply> replies) => {
      if (doubt.student?['full_name'] case final String n) doubt.studentId: n,
      for (final r in replies)
        if (r.sender?['full_name'] case final String n) r.senderId: n,
    };

// ponytail: every reply of one doubt in a single read. A thread is a handful of replies (the AI is capped at 3,
// resolving closes it); switch to keyset pages on `created_at` if threads ever run to hundreds.
Future<_Data> _loadThread(String id) async {
  try {
    // One round trip: the doubt and its replies in parallel, names embedded on both.
    final results = await Future.wait<Object>([
      supabase.from('doubts').select('*, student:profiles!student_id(full_name)').eq('id', id).single(),
      supabase.from('doubt_replies').select('*, sender:profiles!sender_id(full_name)').eq('doubt_id', id).order('created_at', ascending: true),
    ]);
    final doubt = Doubt.fromJson(results[0] as Map<String, dynamic>);
    final replies = (results[1] as List).map((e) => DoubtReply.fromJson(e as Map<String, dynamic>)).toList();
    return _Data(doubt: doubt, replies: replies, names: threadNames(doubt, replies));
  } on PostgrestException catch (e) {
    // PGRST116 = the doubt itself is gone / not visible: the plain read below would fail the same way.
    if (e.code == 'PGRST116') rethrow;
    // Embed refused (relationship not in the schema cache): the original read + name lookup.
  }
  final results = await Future.wait<Object>([
    supabase.from('doubts').select('*').eq('id', id).single(),
    supabase.from('doubt_replies').select('*').eq('doubt_id', id).order('created_at', ascending: true),
  ]);
  final doubt = Doubt.fromJson(results[0] as Map<String, dynamic>);
  final replies = (results[1] as List).map((e) => DoubtReply.fromJson(e as Map<String, dynamic>)).toList();
  // Students may not be allowed to read tutor profiles; unknown senders fall back to a role label.
  final profs = await supabase.from('profiles').select('id, full_name').inFilter('id', senderIdsToResolve(doubt.studentId, replies));
  return _Data(doubt: doubt, replies: replies, names: {for (final p in profs) p['id'] as String: (p['full_name'] as String?) ?? ''});
}

class DoubtThreadScreen extends HookConsumerWidget {
  final String id;
  const DoubtThreadScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final isStaff = profile.role == UserRole.tutor || profile.role == UserRole.admin;
    final updating = useState(false);

    final state = useAsyncData<_Data>(
      () => _loadThread(id),
      cacheKey: 'doubt:$id',
      keys: [id],
      encode: (d) => d.toJson(),
      decode: _Data.fromJson,
    );
    final data = state.data;
    final doubt = data?.doubt;

    // The AI answer landed (or failed): reload the thread the same way it first loaded. A listener, not a
    // watched value: the "thinking" state lives in the composer, so it never rebuilds the replies.
    final refetch = useRef(state.refetch);
    refetch.value = state.refetch;
    useEffect(() {
      var was = aiPendingDoubts.value.contains(id);
      void onChange() {
        final now = aiPendingDoubts.value.contains(id);
        if (was && !now) unawaited(refetch.value());
        was = now;
      }

      aiPendingDoubts.addListener(onChange);
      return () => aiPendingDoubts.removeListener(onChange);
    }, [id]);

    String nameOf(String senderId) {
      if (senderId == uid) return 'You';
      final n = data?.names[senderId];
      if (n != null && n.isNotEmpty) return n;
      return senderId == doubt?.studentId ? 'Student' : 'Tutor';
    }

    void onReply(DoubtReply reply) {
      state.setData((prev) => prev == null
          ? prev
          : prev.copyWith(
              replies: [...prev.replies, reply],
              doubt: isStaff && prev.doubt.firstResponseAt == null ? Doubt.fromJson({...prev.doubt.raw, 'first_response_at': reply.createdAt}) : prev.doubt,
            ));
    }

    Future<void> setStatus(DoubtStatus status) async {
      if (doubt == null || updating.value) return;
      updating.value = true;
      final patch = status == DoubtStatus.resolved
          ? {'status': status.name, 'resolved_at': DateTime.now().toUtc().toIso8601String(), 'resolved_by': uid}
          : {'status': status.name, 'resolved_at': null, 'resolved_by': null};
      try {
        await supabase.from('doubts').update(patch).eq('id', doubt.id);
      } catch (e) {
        if (context.mounted) updating.value = false;
        toast.error(errorMessage(e));
        return;
      }
      if (!context.mounted) return;
      updating.value = false;
      state.setData((prev) => prev == null ? prev : prev.copyWith(doubt: Doubt.fromJson({...prev.doubt.raw, ...patch})));
      toast.success(status == DoubtStatus.resolved ? 'Marked resolved' : 'Doubt reopened');
    }

    Future<void> open(String url) async {
      try {
        await openFile(url);
      } catch (_) {
        toast.error('Could not open attachment');
      }
    }

    final appBar = stackAppBar(context, ref, 'Doubt');
    if (state.loading && data == null) return Scaffold(appBar: appBar, body: const AppScreen(child: LoadingState()));
    if (state.error != null && data == null) return Scaffold(appBar: appBar, body: AppScreen(child: ErrorState(error: state.error, onRetry: state.refetch)));
    if (doubt == null) return Scaffold(appBar: appBar, body: const SizedBox.shrink());
    final st = doubtStatus(doubt);
    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;
    final subjectLine = [doubt.subject, doubt.chapter].where((s) => s != null && s.isNotEmpty).join(' · ');

    return Scaffold(
      appBar: appBar,
      body: AppScreen(
        onRefresh: state.refresh,
        refreshing: state.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: Spacing.sm,
                    runSpacing: Spacing.xs,
                    children: [
                      AppBadge(label: st.label, tone: st.tone),
                      AppText(formatDateTime(doubt.createdAt), variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                  if (subjectLine.isNotEmpty) AppText(subjectLine, variant: TextVariant.small, color: accent, fontWeight: FontWeight.w700),
                  AppText(doubt.question, variant: TextVariant.subheading),
                  AppText('Asked by ${nameOf(doubt.studentId)}', variant: TextVariant.small, tone: TextTone.muted),
                  if (doubt.attachmentUrl != null) DoubtAttachmentButton(title: doubt.attachmentName ?? 'Open attachment', onPressed: () => open(doubt.attachmentUrl!)),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: doubt.status == DoubtStatus.open
                        ? AppButton(title: updating.value ? 'Saving…' : 'Mark as resolved', size: ButtonSize.sm, onPressed: () => setStatus(DoubtStatus.resolved), loading: updating.value, color: Palette.emerald[600], icon: const Icon(LucideIcons.circleCheck, size: 14, color: Palette.white))
                        : AppButton(title: 'Reopen', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => setStatus(DoubtStatus.open), loading: updating.value, icon: Icon(LucideIcons.rotateCcw, size: 14, color: c.foreground)),
                  ),
                ],
              ),
            ),
            if (data!.replies.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                child: AppText(isStaff ? 'No replies yet. Explain with text or attach a photo of the worked solution.' : 'Your tutor has been notified. Replies appear here.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
              )
            else
              for (final r in data.replies)
                if (isAiReply(r))
                  AiTutorReplyBubble(key: ValueKey(r.id), text: r.text ?? '', createdAt: r.createdAt)
                else
                  DoubtReplyBubble(key: ValueKey(r.id), reply: r, mine: r.senderId == uid, name: nameOf(r.senderId), onOpenAttachment: open),
            DoubtComposer(doubt: doubt, profile: profile, aiReplies: aiReplyCount(data.replies), onReply: onReply),
          ],
        ),
      ),
    );
  }
}

/// Outline button that opens a doubt / reply attachment. Long file names shrink to one line instead of overflowing.
class DoubtAttachmentButton extends ConsumerWidget {
  final String title;
  final VoidCallback onPressed;
  const DoubtAttachmentButton({super.key, required this.title, required this.onPressed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Align(
      alignment: Alignment.centerLeft,
      child: AppButton(title: title, size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onPressed, icon: Icon(LucideIcons.paperclip, size: 14, color: c.foreground)),
    );
  }
}

/// One human reply (student follow-up or staff answer).
class DoubtReplyBubble extends ConsumerWidget {
  final DoubtReply reply;
  final bool mine;
  final String name;
  final void Function(String url) onOpenAttachment;
  const DoubtReplyBubble({super.key, required this.reply, required this.mine, required this.name, required this.onOpenAttachment});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;
    final r = reply;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: 0.88,
        child: Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: mine ? (isDark ? const Color.fromRGBO(20, 184, 166, 0.2) : Palette.teal[50]) : c.card,
              border: Border.all(color: mine ? (isDark ? const Color.fromRGBO(20, 184, 166, 0.35) : Palette.teal[100]!) : c.cardBorder),
              borderRadius: BorderRadius.circular(Radii.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                AppText(name, variant: TextVariant.small, fontWeight: FontWeight.w700, color: mine ? accent : c.foreground),
                if (r.text != null && r.text!.isNotEmpty) AppText(r.text!),
                if (r.attachmentUrl != null) DoubtAttachmentButton(title: r.attachmentName ?? 'Attachment', onPressed: () => onOpenAttachment(r.attachmentUrl!)),
                AppText(formatDateTime(r.createdAt), variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Reply box + "Ask AI Tutor". Owns the draft, the picked file and the AI "thinking" state, so typing or an AI
/// call rebuilds this card only — never the replies above it.
class DoubtComposer extends HookConsumerWidget {
  final Doubt doubt;
  final Profile profile;
  final int aiReplies;
  final void Function(DoubtReply reply) onReply;
  const DoubtComposer({super.key, required this.doubt, required this.profile, required this.aiReplies, required this.onReply});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final isStaff = profile.role == UserRole.tutor || profile.role == UserRole.admin;
    final isStudent = profile.role == UserRole.student;
    final text = useTextEditingController();
    // Only "is there anything to send" matters to the buttons: one rebuild when the draft goes empty ↔ non-empty.
    final hasText = useListenableSelector(text, () => text.text.trim().isNotEmpty);
    final file = useState<PickedFile?>(null);
    final sending = useState(false);
    final aiPending = useListenableSelector(aiPendingDoubts, () => aiPendingDoubts.value.contains(doubt.id));
    final aiAvailable = useValueListenable(aiTutorAvailable);
    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;

    Future<bool> send() async {
      final body = text.text.trim();
      if (sending.value || (body.isEmpty && file.value == null)) return false;
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return false;
      }
      sending.value = true;
      try {
        final upload = file.value != null ? await uploadFile(file.value!, UploadEntityType.chatAttachment, subPath: 'doubts/${doubt.studentId}') : null;
        final row = await supabase.from('doubt_replies').insert({
          'doubt_id': doubt.id,
          'text': body.isEmpty ? null : body,
          'attachment_url': upload?.url,
          'attachment_name': upload?.fileName,
        }).select('*').single();
        onReply(DoubtReply.fromJson(row));
        if (isStaff) {
          api<dynamic>('/api/notifications/send', body: {
            'title': 'Your doubt got a reply',
            'message': body.isNotEmpty ? body.substring(0, body.length.clamp(0, 200)) : 'Your tutor sent an attachment',
            'recipients': 'student:${doubt.studentId}',
            'type': 'class',
            'relatedId': doubt.id,
            'link': '/student/doubts/${doubt.id}',
          }).catchError((_) => null);
        }
        if (context.mounted) {
          text.clear();
          file.value = null;
        }
        return true;
      } on UploadCancelledError {
        return false;
      } catch (e) {
        toast.error(errorMessage(e, 'Could not send reply'));
        return false;
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    /// Sends anything typed as the student's follow-up first, then asks the AI Tutor (the thread refetches when it answers).
    Future<void> askAi() async {
      if ((hasText || file.value != null) && !await send()) return;
      try {
        final reply = await askAiTutor(doubt.id);
        if (reply == null && !aiTutorAvailable.value) toast.error('AI Tutor is not available right now');
      } catch (e) {
        toast.error(errorMessage(e, 'The AI Tutor could not answer right now'));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (aiPending) const AiTutorThinking(),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              AppInput(placeholder: isStaff ? 'Write the explanation…' : 'Add a follow-up…', controller: text, multiline: true, minLines: 2, textCapitalization: TextCapitalization.sentences),
              if (file.value != null)
                Container(
                  padding: const EdgeInsets.all(Spacing.xs),
                  decoration: BoxDecoration(border: Border.all(color: c.inputBorder), borderRadius: BorderRadius.circular(Radii.md)),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(child: AppText(file.value!.name, variant: TextVariant.small, maxLines: 1)),
                      AppIconButton(label: 'Remove attachment', onPressed: () => file.value = null, icon: Icon(LucideIcons.x, size: 16, color: c.foreground)),
                    ],
                  ),
                ),
              // Wrap: "Attach" and "Sending…" do not share one line on a 320 dp phone at 1.6× text.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  AppButton(
                    title: 'Attach',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    disabled: sending.value,
                    onPressed: () async {
                      final f = await pickAttachment(context, allowDocuments: true, documentExtensions: const ['pdf']);
                      if (f != null) file.value = f;
                    },
                    icon: Icon(LucideIcons.paperclip, size: 14, color: c.foreground),
                  ),
                  AppButton(
                    title: sending.value ? 'Sending…' : 'Send',
                    size: ButtonSize.sm,
                    onPressed: send,
                    loading: sending.value,
                    disabled: sending.value || (!hasText && file.value == null),
                    color: accent,
                    icon: const Icon(LucideIcons.send, size: 14, color: Palette.white),
                  ),
                ],
              ),
              if (isStudent && aiAvailable && doubt.status == DoubtStatus.open)
                AppButton(
                  title: aiPending
                      ? 'AI Tutor is thinking…'
                      : aiReplies >= kMaxAiRepliesPerDoubt
                          ? 'AI follow-ups used ($kMaxAiRepliesPerDoubt/$kMaxAiRepliesPerDoubt)'
                          : aiReplies == 0
                              ? 'Ask AI Tutor'
                              : 'Ask AI a follow-up',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: askAi,
                  loading: aiPending,
                  disabled: sending.value || !canAskAi(isStudent: isStudent, status: doubt.status, aiReplies: aiReplies, pending: aiPending),
                  icon: Icon(LucideIcons.sparkles, size: 14, color: isDark ? Palette.violet[400] : Palette.violet[600]),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// An AI Tutor reply in the doubt thread: badge + disclaimer so nobody mistakes it for the tutor's answer.
class AiTutorReplyBubble extends ConsumerWidget {
  final String text;
  final String? createdAt;
  const AiTutorReplyBubble({super.key, required this.text, this.createdAt});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final violet = badgeColors(BadgeTone.violet, isDark).fg;
    return Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: 0.88,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: c.card,
              border: Border.all(color: isDark ? const Color.fromRGBO(139, 92, 246, 0.35) : Palette.violet[200]!),
              borderRadius: BorderRadius.circular(Radii.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                AppBadge(label: 'AI Tutor', tone: BadgeTone.violet, icon: Icon(LucideIcons.sparkles, size: 12, color: violet)),
                AppText(text),
                AppText(kAiDisclaimer, variant: TextVariant.small, tone: TextTone.muted),
                if (createdAt != null) AppText(formatDateTime(createdAt), variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle "thinking…" row while the AI Tutor's answer is in flight (the pulse is perf-gated inside [Pulse]).
class AiTutorThinking extends ConsumerWidget {
  const AiTutorThinking({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final violet = badgeColors(BadgeTone.violet, ref.watch(isDarkProvider)).fg;
    return Semantics(
      liveRegion: true,
      label: 'AI Tutor is thinking',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
        child: Row(
          spacing: Spacing.sm,
          children: [
            RepaintBoundary(child: Pulse(child: Icon(LucideIcons.sparkles, size: 16, color: violet))),
            const Flexible(child: AppText('AI Tutor is thinking…', variant: TextVariant.caption, tone: TextTone.muted)),
          ],
        ),
      ),
    );
  }
}
