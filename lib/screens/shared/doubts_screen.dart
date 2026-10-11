import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/doubts/batch_faq.dart';
import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/images.dart';
import '../../lib/upload.dart';
import '../../models/models.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';

enum _Filter { open, resolved, all }

class _BatchLite {
  final String id, name, subject;
  const _BatchLite(this.id, this.name, this.subject);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject};
  factory _BatchLite.fromJson(Map<String, dynamic> j) => _BatchLite((j['id'] ?? '').toString(), (j['name'] ?? '').toString(), (j['subject'] ?? '').toString());
}

class _Data {
  final List<Doubt> doubts;
  final Map<String, String> names;
  final Map<String, String> batches;
  final List<_BatchLite> myBatches;
  const _Data({required this.doubts, required this.names, required this.batches, required this.myBatches});

  Map<String, dynamic> toJson() => {'doubts': doubts.map((d) => d.raw).toList(), 'names': names, 'batches': batches, 'myBatches': myBatches.map((b) => b.toJson()).toList()};
  factory _Data.fromJson(Object? json) {
    final j = asMap(json)!;
    return _Data(
      doubts: (asList(j['doubts']) ?? []).map((e) => Doubt.fromJson(asMap(e)!)).toList(),
      names: Map<String, String>.from(asMap(j['names']) ?? {}),
      batches: Map<String, String>.from(asMap(j['batches']) ?? {}),
      myBatches: (asList(j['myBatches']) ?? []).map((e) => _BatchLite.fromJson(asMap(e)!)).toList(),
    );
  }
}

const slaHours = 24;
double hoursSince(String? iso) => (DateTime.now().millisecondsSinceEpoch - (DateTime.tryParse(iso ?? '')?.millisecondsSinceEpoch ?? 0)) / 3600000;

({String label, BadgeTone tone}) doubtStatus(Doubt d) {
  if (d.status == DoubtStatus.resolved) return (label: 'Resolved', tone: BadgeTone.success);
  if (d.firstResponseAt != null) return (label: 'Answered', tone: BadgeTone.info);
  return hoursSince(d.createdAt) > slaHours ? (label: 'Waiting ${hoursSince(d.createdAt).floor()}h', tone: BadgeTone.destructive) : (label: 'Awaiting reply', tone: BadgeTone.warning);
}

/// One queue for every role: RLS decides the rows (student = own, tutor = their batches, admin = all).
class DoubtsScreen extends HookConsumerWidget {
  const DoubtsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final isStudent = profile.role == UserRole.student;
    final filter = useState(isStudent ? _Filter.all : _Filter.open);

    final state = useAsyncData<_Data>(
      () async {
        // The latest 200 of any status feed "All"/"Resolved" and the stats; the open queue is read on its own
        // (server-side status filter) so an old unanswered doubt never drops off the Open tab behind 200 resolved ones.
        final fetched = await Future.wait([
          supabase.from('doubts').select('*').order('created_at', ascending: false).limit(200),
          supabase.from('doubts').select('*').eq('status', 'open').order('created_at', ascending: false).limit(500),
        ]);
        final byId = <String, Map<String, dynamic>>{for (final list in fetched) for (final r in list) (r['id'] ?? '').toString(): r};
        final rows = byId.values.map(Doubt.fromJson).toList()..sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
        final studentIds = rows.map((d) => d.studentId).toSet().toList();
        var myBatches = <_BatchLite>[];
        if (isStudent) {
          final enr = await studentEnrollmentRows(uid);
          final ids = enr.map((e) => e['batch_id'] as String).toList();
          if (ids.isNotEmpty) {
            final b = await supabase.from('batches').select('id, name, subject').inFilter('id', ids);
            myBatches = b.map(_BatchLite.fromJson).toList();
          }
        }
        final batchIds = {...rows.map((d) => d.batchId), ...myBatches.map((b) => b.id)}.toList();
        final results = await Future.wait([
          !isStudent && studentIds.isNotEmpty ? supabase.from('profiles').select('id, full_name, email').inFilter('id', studentIds) : Future.value(<Map<String, dynamic>>[]),
          batchIds.isNotEmpty ? supabase.from('batches').select('id, name').inFilter('id', batchIds) : Future.value(<Map<String, dynamic>>[]),
        ]);
        return _Data(
          doubts: rows,
          names: {for (final p in results[0]) p['id'] as String: ((p['full_name'] as String?)?.isNotEmpty ?? false) ? p['full_name'] as String : (p['email'] ?? '').toString()},
          batches: {for (final b in results[1]) b['id'] as String: (b['name'] ?? '').toString()},
          myBatches: myBatches,
        );
      },
      cacheKey: 'doubts:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: _Data.fromJson,
    );
    final data = state.data;
    // Separate query so a missing doubt_faqs table (migration not applied) never breaks the queue.
    final faqState = useBatchFaqs(uid);

    final doubts = data?.doubts ?? const <Doubt>[];
    final shown = useMemoized(() => doubts.where((d) => filter.value == _Filter.all || d.status.name == filter.value.name).toList(), [doubts, filter.value]);
    final rows = useWindowed(shown);
    final stats = useMemoized(() {
      final open = doubts.where((d) => d.status == DoubtStatus.open).toList();
      final responded = doubts.where((d) => d.firstResponseAt != null).toList();
      final avgHours = responded.isEmpty
          ? null
          : responded.fold<double>(0, (s, d) => s + ((DateTime.tryParse(d.firstResponseAt!)?.millisecondsSinceEpoch ?? 0) - (DateTime.tryParse(d.createdAt ?? '')?.millisecondsSinceEpoch ?? 0)) / 3600000) / responded.length;
      return (open: open.length, breached: open.where((d) => d.firstResponseAt == null && hoursSince(d.createdAt) > slaHours).length, resolved: doubts.length - open.length, avgHours: avgHours);
    }, [doubts]);

    void openAsk() {
      final first = data?.myBatches.firstOrNull;
      if (first == null) {
        toast.error('You are not enrolled in any batch yet');
        return;
      }
      showAppSheet<void>(
        context,
        title: 'Ask a Doubt',
        subtitle: 'Your tutor gets notified instantly',
        builder: (_) => _AskDoubtSheet(uid: uid, profile: profile, myBatches: data?.myBatches ?? const [], first: first, faqs: faqState.data ?? const [], onSent: state.refetch),
      );
    }

    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;
    Widget stat(String value, String label, {Color? color}) => Expanded(
          child: Column(children: [AppText(value, variant: TextVariant.heading, color: color), AppText(label, variant: TextVariant.small, tone: TextTone.muted)]),
        );

    Widget body;
    if (state.loading && data == null) {
      body = const SkeletonList(count: 4);
    } else if (state.error != null && data == null) {
      body = ErrorState(error: state.error, onRetry: state.refetch);
    } else if (shown.isEmpty) {
      body = EmptyState(
        title: filter.value == _Filter.open ? 'No open doubts' : 'Nothing here yet',
        description: isStudent ? 'Stuck on a problem? Tap Ask and attach a photo.' : 'Student doubts from your batches appear here.',
        icon: Icon(LucideIcons.messageCircleQuestionMark, size: 26, color: c.mutedForeground),
      );
    } else {
      body = AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            for (final d in rows.visible)
              () {
                final st = doubtStatus(d);
                final who = !isStudent ? ' · ${data?.names[d.studentId] ?? 'Student'}' : '';
                final batchName = data?.batches[d.batchId];
                final batch = batchName != null ? ' · $batchName' : '';
                return RepaintBoundary(
                  key: ValueKey(d.id),
                  child: Tap(
                  onTap: () => context.push('${context.rolePrefix}/doubts/${d.id}'),
                  child: Container(
                    padding: const EdgeInsets.all(Spacing.md),
                    decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.lg)),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  AppBadge(label: st.label, tone: st.tone),
                                  if (d.subject != null && d.subject!.isNotEmpty) AppText('${d.subject}${d.chapter != null && d.chapter!.isNotEmpty ? ' · ${d.chapter}' : ''}', variant: TextVariant.small, color: accent, fontWeight: FontWeight.w700, maxLines: 1),
                                ],
                              ),
                              AppText(d.question, variant: TextVariant.label, maxLines: 2),
                              Row(
                                spacing: 6,
                                children: [
                                  Icon(LucideIcons.clock, size: 12, color: c.mutedForeground),
                                  Expanded(child: AppText('${formatRelativeTime(d.createdAt ?? '')}$who$batch', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                      ],
                    ),
                  ),
                  ),
                );
              }(),
            ShowMore(remaining: rows.remaining, pageSize: rows.pageSize, onTap: rows.showMore),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Doubt Desk'),
      body: AppScreen(
        refreshing: state.refreshing,
        onRefresh: () => Future.wait([state.refresh(), faqState.refresh()]),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Container(
              padding: const EdgeInsets.all(Spacing.xl),
              decoration: BoxDecoration(
                color: isDark ? c.card : Palette.teal[50],
                border: Border.all(color: isDark ? c.cardBorder : Palette.teal[100]!),
                borderRadius: BorderRadius.circular(Radii.xxl),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const AppText('Doubt Desk', variant: TextVariant.title),
                            AppText(isStudent ? 'Ask a subject doubt with a photo of the problem. Your tutor replies here.' : 'Unanswered doubts older than ${slaHours}h are highlighted. Resolve to archive.', variant: TextVariant.caption, tone: TextTone.muted),
                          ],
                        ),
                      ),
                      if (isStudent) AppButton(title: 'Ask', size: ButtonSize.sm, onPressed: openAsk, color: accent, icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white)),
                    ],
                  ),
                  if (!isStudent && data != null)
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        stat('${stats.open}', 'Open', color: accent),
                        stat('${stats.breached}', 'Over ${slaHours}h', color: stats.breached > 0 ? Palette.rose[600] : c.foreground),
                        stat('${stats.resolved}', 'Resolved'),
                        stat(stats.avgHours == null ? '—' : '${stats.avgHours! < 1 ? '<1' : stats.avgHours!.round()}h', 'Avg reply'),
                      ],
                    ),
                ],
              ),
            ),
            // Only when FAQs exist: an empty section would still add a Column gap on the student/parent screen.
            if (faqState.data?.isNotEmpty ?? false) BatchFaqSection(state: faqState, canManage: profile.role == UserRole.tutor || profile.role == UserRole.admin, batchNames: data?.batches ?? const {}),
            Segmented<_Filter>(
              value: filter.value,
              onChanged: (v) => filter.value = v,
              options: [
                SegmentOption(value: _Filter.open, label: 'Open', count: stats.open),
                SegmentOption(value: _Filter.resolved, label: 'Resolved', count: stats.resolved),
                const SegmentOption(value: _Filter.all, label: 'All'),
              ],
            ),
            body,
          ],
        ),
      ),
    );
  }
}

/// "Ask a Doubt" sheet body (RN kept the form state on the screen; here it lives with the sheet so the
/// modal route rebuilds independently).
class _AskDoubtSheet extends HookConsumerWidget {
  final String uid;
  final Profile profile;
  final List<_BatchLite> myBatches;
  final _BatchLite first;
  final List<BatchFaq> faqs;
  final Future<void> Function() onSent;
  const _AskDoubtSheet({required this.uid, required this.profile, required this.myBatches, required this.first, required this.faqs, required this.onSent});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final batchId = useState(first.id);
    final subject = useState(first.subject);
    final chapter = useState('');
    final question = useState('');
    final file = useState<PickedFile?>(null);
    final saving = useState(false);
    final batchFaqs = useMemoized(() => faqs.where((f) => f.batchId == batchId.value).toList(), [faqs, batchId.value]);
    final faqMatches = useFaqMatches(question.value, batchFaqs);

    Future<void> submit() async {
      if (batchId.value.isEmpty) {
        toast.error('Choose the batch this doubt is for');
        return;
      }
      if (question.value.trim().length < 5) {
        toast.error('Describe your doubt in a few words');
        return;
      }
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      saving.value = true;
      try {
        final upload = file.value != null ? await uploadFile(file.value!, UploadEntityType.doubtAttachment, subPath: 'doubts/$uid') : null;
        await supabase.from('doubts').insert({
          'student_id': uid,
          'batch_id': batchId.value,
          'subject': subject.value.trim().isEmpty ? null : subject.value.trim(),
          'chapter': chapter.value.trim().isEmpty ? null : chapter.value.trim(),
          'question': question.value.trim(),
          'attachment_url': upload?.url,
          'attachment_name': upload?.fileName,
        });
        toast.success('Doubt sent to your tutor');
        if (context.mounted) Navigator.of(context).pop();
        await onSent();
      } on UploadCancelledError {
        return;
      } catch (e) {
        toast.error(errorMessage(e, 'Could not send doubt'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    // RN `onClose={() => !saving && setAsking(false)}`: the sheet cannot be dismissed mid-upload.
    return PopScope(
      canPop: !saving.value,
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (myBatches.length > 1)
          AppSelect<String>(
            label: 'Batch',
            required: true,
            value: batchId.value,
            options: [for (final b in myBatches) SelectOption(value: b.id, label: '${b.name} - ${b.subject}')],
            onChanged: (v) {
              batchId.value = v;
              final s = myBatches.where((b) => b.id == v).firstOrNull?.subject;
              if (s != null && s.isNotEmpty) subject.value = s;
            },
          ),
        AppInput(label: 'Subject', value: subject.value, onChanged: (v) => subject.value = v, placeholder: 'e.g. Maths'),
        AppInput(label: 'Chapter / Topic', value: chapter.value, onChanged: (v) => chapter.value = v, placeholder: 'e.g. Quadratic Equations'),
        AppInput(label: 'Your doubt', required: true, value: question.value, onChanged: (v) => question.value = v, placeholder: 'What exactly is confusing? Mention the question number.', multiline: true),
        if (faqMatches.isNotEmpty) FaqSuggestions(matches: faqMatches),
        if (file.value != null)
          Container(
            padding: const EdgeInsets.all(Spacing.sm),
            decoration: BoxDecoration(border: Border.all(color: c.inputBorder), borderRadius: BorderRadius.circular(Radii.md)),
            child: Row(
              spacing: Spacing.sm,
              children: [
                if (file.value!.mimeType?.startsWith('image/') ?? false)
                  ClipRRect(borderRadius: BorderRadius.circular(Radii.sm), child: Image.file(File(file.value!.uri), width: 56, height: 56, fit: BoxFit.cover, cacheWidth: cacheWidthFor(context, 56))),
                Expanded(child: AppText(file.value!.name, variant: TextVariant.small, maxLines: 2)),
                AppIconButton(label: 'Remove attachment', onPressed: () => file.value = null, size: 36, icon: Icon(LucideIcons.x, size: 16, color: c.foreground)),
              ],
            ),
          )
        else
          AppButton(
            title: 'Attach photo of the problem',
            variant: ButtonVariant.outline,
            onPressed: () async {
              final f = await pickAttachment(context, allowDocuments: true, documentExtensions: const ['pdf']);
              if (f != null) file.value = f;
            },
            icon: Icon(LucideIcons.camera, size: 16, color: c.foreground),
          ),
        Row(
          spacing: Spacing.md,
          children: [
            Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value)),
            Expanded(child: AppButton(title: saving.value ? 'Sending…' : 'Send Doubt', onPressed: submit, loading: saving.value)),
          ],
        ),
      ],
      ),
    );
  }
}
