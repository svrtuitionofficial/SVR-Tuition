import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/chat/chat_message.dart' show isAudioAttachment;
import '../../components/chat/voice_note_widgets.dart';
import '../../components/doubts/batch_faq.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/files.dart';
import '../../lib/upload.dart';
import '../../models/models.dart' hide FileEntityType;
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
    final text = useState('');
    final file = useState<PickedFile?>(null);
    final sending = useState(false);
    final updating = useState(false);

    final state = useAsyncData<_Data>(
      () async {
        final results = await Future.wait([
          supabase.from('doubts').select('*').eq('id', id).single(),
          supabase.from('doubt_replies').select('*').eq('doubt_id', id).order('created_at', ascending: true),
        ]);
        final doubt = Doubt.fromJson(results[0] as Map<String, dynamic>);
        final replies = (results[1] as List).map((e) => DoubtReply.fromJson(e as Map<String, dynamic>)).toList();
        final ids = {doubt.studentId, ...replies.map((r) => r.senderId)}.toList();
        // Students may not be allowed to read tutor profiles; unknown senders fall back to a role label.
        final profs = await supabase.from('profiles').select('id, full_name').inFilter('id', ids);
        return _Data(doubt: doubt, replies: replies, names: {for (final p in profs) p['id'] as String: (p['full_name'] as String?) ?? ''});
      },
      cacheKey: 'doubt:$id',
      keys: [id],
      encode: (d) => d.toJson(),
      decode: _Data.fromJson,
    );
    final data = state.data;
    final doubt = data?.doubt;
    // Staff only; `available: false` (table not deployed) or a failed lookup hides every FAQ action.
    final faqState = useAsyncData(() => fetchDoubtFaq(id), keys: [id], enabled: isStaff);
    final pinned = faqState.data?.faq;
    final canPin = isStaff && (faqState.data?.available ?? false);

    String nameOf(String senderId) {
      if (senderId == uid) return 'You';
      final n = data?.names[senderId];
      if (n != null && n.isNotEmpty) return n;
      return senderId == doubt?.studentId ? 'Student' : 'Tutor';
    }

    Future<void> send() async {
      if (doubt == null || (text.value.trim().isEmpty && file.value == null)) return;
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      sending.value = true;
      try {
        final upload = file.value != null ? await uploadFile(file.value!, UploadEntityType.doubtAttachment, subPath: 'doubts/${doubt.studentId}') : null;
        final row = await supabase.from('doubt_replies').insert({
          'doubt_id': doubt.id,
          'sender_id': uid,
          'text': text.value.trim().isEmpty ? null : text.value.trim(),
          'attachment_url': upload?.url,
          'attachment_name': upload?.fileName,
        }).select('*').single();
        final reply = DoubtReply.fromJson(row);
        state.setData((prev) => prev == null
            ? prev
            : prev.copyWith(
                replies: [...prev.replies, reply],
                doubt: isStaff && prev.doubt.firstResponseAt == null ? Doubt.fromJson({...prev.doubt.raw, 'first_response_at': reply.createdAt}) : prev.doubt,
              ));
        if (isStaff) {
          api<dynamic>('/api/notifications/send', body: {
            'title': 'Your doubt got a reply',
            'message': text.value.trim().isNotEmpty ? text.value.trim().substring(0, text.value.trim().length.clamp(0, 200)) : 'Your tutor sent an attachment',
            'recipients': 'student:${doubt.studentId}',
            'type': 'class',
            'relatedId': doubt.id,
            'link': '/student/doubts/${doubt.id}',
          }).catchError((_) => null);
        }
        text.value = '';
        file.value = null;
      } on UploadCancelledError {
        // user cancelled
      } catch (e) {
        toast.error(errorMessage(e, 'Could not send reply'));
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    Future<void> setStatus(DoubtStatus status) async {
      if (doubt == null) return;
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

    Future<void> editFaq() async {
      if (doubt == null || data == null) return;
      // Prefill with the latest staff explanation so pinning is usually one tap.
      final latest = data.replies.where((r) => r.senderId != doubt.studentId && (r.text?.trim().isNotEmpty ?? false)).lastOrNull;
      final res = await showFaqEditor(
        context,
        batchId: doubt.batchId,
        doubtId: doubt.id,
        subject: doubt.subject,
        chapter: doubt.chapter,
        question: pinned?.question ?? doubt.question,
        answer: pinned?.answer ?? latest?.text?.trim() ?? '',
        existing: pinned,
        offerResolve: pinned == null && doubt.status == DoubtStatus.open,
      );
      if (res == null || !context.mounted) return;
      faqState.setData((_) => (available: true, faq: res.faq));
      if (res.resolve) await setStatus(DoubtStatus.resolved);
    }

    void unpin() {
      final f = pinned;
      if (f == null) return;
      unpinFaq(context, ref, f, onRemove: () => faqState.setData((_) => (available: true, faq: null)), onRestore: () => faqState.setData((_) => (available: true, faq: f)));
    }

    Future<void> open(String url) async {
      try {
        await openFile(url);
      } catch (_) {
        toast.error('Could not open attachment');
      }
    }

    final appBar = stackAppBar(context, ref, 'Doubt', actions: [
      if (canPin && doubt != null)
        PopupMenuButton<String>(
          tooltip: pinned == null ? 'Pin as batch FAQ' : 'Batch FAQ options',
          icon: Icon(pinned == null ? LucideIcons.ellipsisVertical : LucideIcons.pin, size: 20, color: pinned == null ? c.foreground : (isDark ? Palette.amber[400] : Palette.amber[600])),
          color: c.card,
          onSelected: (v) => v == 'unpin' ? unpin() : editFaq(),
          itemBuilder: (_) => [
            if (pinned == null)
              PopupMenuItem(value: 'pin', child: Row(spacing: Spacing.sm, children: [Icon(LucideIcons.pin, size: 16, color: c.foreground), const AppText('Pin as batch FAQ')]))
            else ...[
              PopupMenuItem(value: 'edit', child: Row(spacing: Spacing.sm, children: [Icon(LucideIcons.squarePen, size: 16, color: c.foreground), const AppText('Edit FAQ')])),
              PopupMenuItem(value: 'unpin', child: Row(spacing: Spacing.sm, children: [Icon(LucideIcons.pinOff, size: 16, color: c.destructive), AppText('Unpin', color: c.destructive)])),
            ],
          ],
        ),
    ]);
    if (state.loading && data == null) return Scaffold(appBar: appBar, body: const AppScreen(child: LoadingState()));
    if (state.error != null && data == null) return Scaffold(appBar: appBar, body: AppScreen(child: ErrorState(error: state.error, onRetry: state.refetch)));
    if (doubt == null) return Scaffold(appBar: appBar, body: const SizedBox.shrink());
    final st = doubtStatus(doubt);
    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;
    final subjectLine = [doubt.subject, doubt.chapter].where((s) => s != null && s.isNotEmpty).join(' · ');

    Widget attachmentButton(String url, String? name, String fallback) => isAudioAttachment(name, url)
        ? VoiceNotePlayer(url: url, name: name ?? fallback)
        : Align(
            alignment: Alignment.centerLeft,
            child: AppButton(title: name ?? fallback, size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => open(url), icon: Icon(LucideIcons.paperclip, size: 14, color: c.foreground)),
          );

    return Scaffold(
      appBar: appBar,
      body: AppScreen(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: Spacing.sm,
                    children: [
                      Flexible(
                        child: Wrap(spacing: 6, runSpacing: 6, children: [AppBadge(label: st.label, tone: st.tone), if (canPin && pinned != null) const AppBadge(label: 'In batch FAQ', tone: BadgeTone.info)]),
                      ),
                      AppText(formatDateTime(doubt.createdAt), variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                  if (subjectLine.isNotEmpty) AppText(subjectLine, variant: TextVariant.small, color: accent, fontWeight: FontWeight.w700),
                  AppText(doubt.question, variant: TextVariant.subheading),
                  AppText('Asked by ${nameOf(doubt.studentId)}', variant: TextVariant.small, tone: TextTone.muted),
                  if (doubt.attachmentUrl != null) attachmentButton(doubt.attachmentUrl!, doubt.attachmentName, 'Open attachment'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: doubt.status == DoubtStatus.open
                        ? AppButton(title: updating.value ? 'Saving…' : 'Mark as resolved', size: ButtonSize.sm, onPressed: () => setStatus(DoubtStatus.resolved), loading: updating.value, color: Palette.emerald[600], icon: const Icon(LucideIcons.circleCheck, size: 14, color: Palette.white))
                        : AppButton(title: 'Reopen', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => setStatus(DoubtStatus.open), loading: updating.value, icon: Icon(LucideIcons.rotateCcw, size: 14, color: c.foreground)),
                  ),
                ],
              ),
            ),
            if (data == null || data.replies.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                child: AppText(isStaff ? 'No replies yet. Explain with text or attach a photo of the worked solution.' : 'Your tutor has been notified. Replies appear here.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
              )
            else
              for (final r in data.replies)
                () {
                  final mine = r.senderId == uid;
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
                            border: Border.all(color: mine ? Palette.teal[100]! : c.cardBorder),
                            borderRadius: BorderRadius.circular(Radii.lg),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              AppText(nameOf(r.senderId), variant: TextVariant.small, fontWeight: FontWeight.w700, color: mine ? accent : c.foreground),
                              if (r.text != null && r.text!.isNotEmpty) AppText(r.text!),
                              if (r.attachmentUrl != null) attachmentButton(r.attachmentUrl!, r.attachmentName, 'Attachment'),
                              AppText(formatDateTime(r.createdAt), variant: TextVariant.small, tone: TextTone.muted),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }(),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  AppInput(placeholder: isStaff ? 'Write the explanation…' : 'Add a follow-up…', value: text.value, onChanged: (v) => text.value = v, multiline: true, minLines: 2),
                  if (file.value != null)
                    Container(
                      padding: const EdgeInsets.all(Spacing.xs),
                      decoration: BoxDecoration(border: Border.all(color: c.inputBorder), borderRadius: BorderRadius.circular(Radii.md)),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(child: AppText(file.value!.name, variant: TextVariant.small, maxLines: 1)),
                          AppIconButton(label: 'Remove attachment', onPressed: () => file.value = null, size: 32, icon: Icon(LucideIcons.x, size: 16, color: c.foreground)),
                        ],
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: Spacing.sm,
                    children: [
                      Wrap(
                        spacing: Spacing.sm,
                        runSpacing: Spacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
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
                          VoiceNoteRecorderButton(
                            compact: false,
                            enabled: !sending.value,
                            onRecorded: (recorded) {
                              final v = validateFile(recorded, FileEntityType.chatAttachment);
                              if (!v.valid) {
                                toast.error(v.error ?? 'Voice note could not be attached');
                                return;
                              }
                              file.value = recorded;
                            },
                          ),
                        ],
                      ),
                      AppButton(
                        title: sending.value ? 'Sending…' : 'Send',
                        size: ButtonSize.sm,
                        onPressed: send,
                        loading: sending.value,
                        disabled: sending.value || (text.value.trim().isEmpty && file.value == null),
                        color: accent,
                        icon: const Icon(LucideIcons.send, size: 14, color: Palette.white),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
