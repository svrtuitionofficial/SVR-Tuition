import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestException;

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/ai_doubts.dart';
import '../../lib/doubt_prefill.dart';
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

const slaHours = 24;
double hoursSince(String? iso) => (DateTime.now().millisecondsSinceEpoch - (DateTime.tryParse(iso ?? '')?.millisecondsSinceEpoch ?? 0)) / 3600000;

({String label, BadgeTone tone}) doubtStatus(Doubt d) {
  if (d.status == DoubtStatus.resolved) return (label: 'Resolved', tone: BadgeTone.success);
  if (d.firstResponseAt != null) return (label: 'Answered', tone: BadgeTone.info);
  return hoursSince(d.createdAt) > slaHours ? (label: 'Waiting ${hoursSince(d.createdAt).floor()}h', tone: BadgeTone.destructive) : (label: 'Awaiting reply', tone: BadgeTone.warning);
}

// ---------------------------------------------------------------- numbers (count-only) and rows (paged)

/// Header numbers for the whole queue RLS lets the viewer see, not just the rows loaded so far.
typedef DoubtStats = ({int open, int breached, int resolved, double? avgHours});

Map<String, dynamic> _statsToJson(DoubtStats s) => {'open': s.open, 'breached': s.breached, 'resolved': s.resolved, 'avgHours': s.avgHours};

DoubtStats _statsFromJson(Object? json) {
  final j = asMap(json)!;
  return (open: asInt(j['open']) ?? 0, breached: asInt(j['breached']) ?? 0, resolved: asInt(j['resolved']) ?? 0, avgHours: asDouble(j['avgHours']));
}

/// Mean hours from asking to the first staff reply (`created_at`, `first_response_at`); null with no replies.
double? avgReplyHours(Iterable<Map<String, dynamic>> rows) {
  var sum = 0.0, n = 0;
  for (final r in rows) {
    final asked = DateTime.tryParse((r['created_at'] ?? '').toString());
    final replied = DateTime.tryParse((r['first_response_at'] ?? '').toString());
    if (asked == null || replied == null) continue;
    sum += replied.difference(asked).inMilliseconds / 3600000;
    n++;
  }
  return n == 0 ? null : sum / n;
}

// ponytail: "Avg reply" covers the newest 200 answered doubts (two timestamps each); page the read with range()
// if the average ever has to span the whole history.
const _avgReplyWindow = 200;

/// Counts travel as HEAD requests (no rows). Staff also get the SLA breaches and the reply-time sample; students
/// only see the two tab counts.
Future<DoubtStats> loadDoubtStats({required bool staff}) async {
  Future<int> count(String status) => supabase.from('doubts').count(CountOption.exact).eq('status', status);
  if (!staff) {
    final r = await Future.wait([count('open'), count('resolved')]);
    return (open: r[0], breached: 0, resolved: r[1], avgHours: null);
  }
  final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: slaHours)).toIso8601String();
  final r = await Future.wait<Object>([
    count('open'),
    count('resolved'),
    supabase.from('doubts').count(CountOption.exact).eq('status', 'open').isFilter('first_response_at', null).lt('created_at', cutoff),
    supabase.from('doubts').select('created_at, first_response_at').not('first_response_at', 'is', null).order('created_at', ascending: false).limit(_avgReplyWindow),
  ]);
  return (open: r[0] as int, breached: r[2] as int, resolved: r[1] as int, avgHours: avgReplyHours(r[3] as List<Map<String, dynamic>>));
}

/// What a list row prints: no attachment / resolver columns.
const _doubtCols = 'id, student_id, batch_id, subject, chapter, question, status, first_response_at, created_at';

/// One page, newest first, filtered by [status] on the server. Keyset on `created_at` (a doubt asked between two
/// loads cannot shift the next page). Names ride along as embeds, so a page is one round trip.
Future<List<Doubt>> fetchDoubtPage(PageRequest<Doubt> page, {String? status, required bool staff}) async {
  Future<List<Map<String, dynamic>>> rows(String cols) {
    var q = supabase.from('doubts').select(cols);
    if (status != null) q = q.eq('status', status);
    final after = page.after?.createdAt;
    // lte + the hook's idOf dedupe: doubts sharing the boundary timestamp are repeated, never skipped.
    if (after != null) q = q.lte('created_at', after);
    return q.order('created_at', ascending: false).limit(page.size);
  }

  try {
    return (await rows('$_doubtCols, batch:batches(name)${staff ? ', student:profiles!student_id(full_name, email)' : ''}')).map(Doubt.fromJson).toList();
  } on PostgrestException {
    // Embed refused (relationship not in the schema cache): plain rows + the two lookups, merged into the same shape.
  }
  final data = await rows(_doubtCols);
  final studentIds = {for (final r in data) r['student_id']}.whereType<String>().toList();
  final batchIds = {for (final r in data) r['batch_id']}.whereType<String>().toList();
  final none = Future.value(const <Map<String, dynamic>>[]);
  final found = await Future.wait([
    staff && studentIds.isNotEmpty ? supabase.from('profiles').select('id, full_name, email').inFilter('id', studentIds) : none,
    batchIds.isNotEmpty ? supabase.from('batches').select('id, name').inFilter('id', batchIds) : none,
  ]);
  final students = {for (final p in found[0]) p['id']: p}, batches = {for (final b in found[1]) b['id']: b};
  return [for (final r in data) Doubt.fromJson({...r, 'student': students[r['student_id']], 'batch': batches[r['batch_id']]})];
}

/// Asker's name for staff rows (full name, else email, else "Student").
String doubtStudentName(Doubt d) {
  final s = d.student;
  final name = (s?['full_name'] as String?)?.trim() ?? '';
  if (name.isNotEmpty) return name;
  final email = (s?['email'] as String?)?.trim() ?? '';
  return email.isNotEmpty ? email : 'Student';
}

Future<List<_BatchLite>> _ownBatches(String uid) async {
  final ids = (await studentEnrollmentRows(uid)).map((e) => e['batch_id'] as String).toList();
  if (ids.isEmpty) return const [];
  return (await supabase.from('batches').select('id, name, subject').inFilter('id', ids)).map(_BatchLite.fromJson).toList();
}

/// One queue for every role: RLS decides the rows (student = own, tutor = their batches, admin = all).
class DoubtsScreen extends HookConsumerWidget {
  /// Opens the Ask sheet prefilled. Null = read `?compose=1&…` from the route (see `lib/doubt_prefill.dart`).
  final DoubtPrefill? prefill;
  const DoubtsScreen({super.key, this.prefill});

  static DoubtPrefill? _routePrefill(BuildContext context) {
    try {
      return DoubtPrefill.fromQuery(GoRouterState.of(context).uri.queryParameters);
    } on GoError {
      return null; // not under a GoRoute (tests, embedded)
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final isStudent = profile.role == UserRole.student;
    final filter = useState(isStudent ? _Filter.all : _Filter.open);
    final status = filter.value == _Filter.all ? null : filter.value.name;

    // Rows: one page per tab, filtered and ordered by the server, first page cached per tab.
    final paged = usePagedQuery<Doubt>(
      (page) => fetchDoubtPage(page, status: status, staff: !isStudent),
      cacheKey: 'doubts:$uid:${filter.value.name}',
      keys: [uid, filter.value],
      idOf: (d) => d.id,
      decodeItem: (j) => Doubt.fromJson(asMap(j)!),
      encodeItem: (d) => d.raw,
    );
    // Numbers: count-only requests, so the header is right however many rows are loaded.
    final stats = useAsyncData<DoubtStats>(
      () => loadDoubtStats(staff: !isStudent),
      cacheKey: 'doubt-stats:$uid',
      keys: [uid, isStudent],
      encode: _statsToJson,
      decode: _statsFromJson,
    );
    final mine = useAsyncData<List<_BatchLite>>(
      () => _ownBatches(uid),
      cacheKey: 'doubt-batches:$uid',
      keys: [uid],
      enabled: isStudent,
      encode: (v) => [for (final b in v) b.toJson()],
      decode: (j) => [for (final e in asList(j) ?? const []) _BatchLite.fromJson(asMap(e)!)],
    );
    final s = stats.data;

    Future<void> reload() async {
      await Future.wait([paged.refetch(), stats.refetch()]);
    }

    // Back from a thread (replied, resolved, reopened): rows and counts reload even inside the 30 s freshness window.
    final reloadRef = useRef(reload);
    reloadRef.value = reload;

    void openAsk([DoubtPrefill? fill]) {
      final batches = mine.data ?? const <_BatchLite>[];
      final first = batches.firstOrNull;
      if (first == null) {
        toast.error(mine.loading ? 'Loading your batches, try again in a moment' : 'You are not enrolled in any batch yet');
        return;
      }
      showAppSheet<void>(
        context,
        title: 'Ask a Doubt',
        subtitle: 'Your tutor gets notified instantly',
        builder: (_) => _AskDoubtSheet(uid: uid, profile: profile, myBatches: batches, first: first, onSent: reload, prefill: fill),
      );
    }

    // "Ask a doubt" from another screen: open the prefilled sheet once, as soon as the batches are known.
    final fill = useMemoized(() => isStudent ? (prefill ?? _routePrefill(context)) : null);
    final filled = useRef(false);
    useEffect(() {
      if (fill == null || filled.value || mine.data == null) return null;
      filled.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) openAsk(fill);
      });
      return null;
    }, [mine.data]);

    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;
    final items = paged.items;
    final prefix = context.rolePrefix;
    Widget body;
    if (paged.loading && items.isEmpty) {
      body = const SkeletonList(count: 4);
    } else if (paged.error != null && items.isEmpty) {
      body = ErrorState(error: paged.error, onRetry: paged.refetch);
    } else if (items.isEmpty) {
      body = EmptyState(
        title: filter.value == _Filter.open ? 'No open doubts' : 'Nothing here yet',
        description: isStudent ? 'Stuck on a problem? Tap Ask and attach a photo.' : 'Student doubts from your batches appear here.',
        icon: Icon(LucideIcons.messageCircleQuestionMark, size: 26, color: c.mutedForeground),
        action: isStudent ? openAsk : null,
        actionLabel: isStudent ? 'Ask your first doubt' : null,
      );
    } else {
      body = AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            for (final d in items) DoubtRow(key: ValueKey(d.id), doubt: d, showStudent: !isStudent, onTap: () => context.push('$prefix/doubts/${d.id}').then((_) => reloadRef.value())),
            PagedFooter(data: paged, auto: false),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Doubt Desk'),
      body: AppScreen(
        refreshing: paged.refreshing,
        onRefresh: () => Future.wait([paged.refresh(), stats.refresh(), if (isStudent) mine.refresh()]),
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
                      if (isStudent) AppButton(title: 'Ask', size: ButtonSize.sm, onPressed: () => openAsk(), color: accent, icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white)),
                    ],
                  ),
                  if (!isStudent && s != null) DoubtStatsRow(stats: s, accent: accent),
                ],
              ),
            ),
            Segmented<_Filter>(
              value: filter.value,
              onChanged: (v) => filter.value = v,
              options: [
                SegmentOption(value: _Filter.open, label: 'Open', count: s?.open ?? 0),
                SegmentOption(value: _Filter.resolved, label: 'Resolved', count: s?.resolved ?? 0),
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

/// Staff header: open / over-SLA / resolved / average first reply.
class DoubtStatsRow extends ConsumerWidget {
  final DoubtStats stats;
  final Color accent;
  const DoubtStatsRow({super.key, required this.stats, required this.accent});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = stats;
    Widget stat(String value, String label, {Color? color}) => Expanded(
          child: Column(
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: AppText(value, variant: TextVariant.heading, color: color, maxLines: 1)),
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
            ],
          ),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.sm,
      children: [
        stat('${s.open}', 'Open', color: accent),
        stat('${s.breached}', 'Over ${slaHours}h', color: s.breached > 0 ? Palette.rose[600] : c.foreground),
        stat('${s.resolved}', 'Resolved'),
        stat(s.avgHours == null ? '—' : '${s.avgHours! < 1 ? '<1' : s.avgHours!.round()}h', 'Avg reply'),
      ],
    );
  }
}

/// One doubt in the queue. Its own widget (and layer): paging or a tab count update does not rebuild loaded rows.
class DoubtRow extends ConsumerWidget {
  final Doubt doubt;

  /// Staff see who asked; a student's queue is all their own.
  final bool showStudent;
  final VoidCallback onTap;
  const DoubtRow({super.key, required this.doubt, required this.showStudent, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final d = doubt;
    final st = doubtStatus(d);
    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;
    final who = showStudent ? ' · ${doubtStudentName(d)}' : '';
    final batchName = (d.batch?['name'] as String?) ?? '';
    final batch = batchName.isNotEmpty ? ' · $batchName' : '';
    return RepaintBoundary(
      child: Tap(
        onTap: onTap,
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
  }
}

// "Ask a Doubt" sheet body (RN kept the form state on the screen; here it lives with the sheet so the
/// modal route rebuilds independently).
class _AskDoubtSheet extends HookConsumerWidget {
  final String uid;
  final Profile profile;
  final List<_BatchLite> myBatches;
  final _BatchLite first;
  final Future<void> Function() onSent;
  final DoubtPrefill? prefill;
  const _AskDoubtSheet({required this.uid, required this.profile, required this.myBatches, required this.first, required this.onSent, this.prefill});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final fill = prefill;
    // A prefilled subject picks the batch that teaches it; the batch's own subject otherwise.
    final start = fill?.subject == null ? first : myBatches.where((b) => b.subject.toLowerCase() == fill!.subject!.toLowerCase()).firstOrNull ?? first;
    final batchId = useState(start.id);
    final subject = useState(fill?.subject ?? start.subject);
    final chapter = useState(fill?.chapter ?? '');
    final question = useState(fill?.questionText ?? '');
    final file = useState<PickedFile?>(null);
    final saving = useState(false);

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
        final upload = file.value != null ? await uploadFile(file.value!, UploadEntityType.chatAttachment, subPath: 'doubts/$uid') : null;
        final row = await supabase.from('doubts').insert({
          'batch_id': batchId.value,
          'subject': subject.value.trim().isEmpty ? null : subject.value.trim(),
          'chapter': chapter.value.trim().isEmpty ? null : chapter.value.trim(),
          'question': question.value.trim(),
          'attachment_url': upload?.url,
          'attachment_name': upload?.fileName,
        }).select('id').single();
        // AI Tutor first response runs in the background; the thread shows it (or nothing) when it lands.
        unawaited(askAiTutor(row['id'] as String).catchError((_) => null));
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

/// "Ask a doubt" link for student screens: opens the Doubt Desk compose sheet prefilled (see `doubtComposeUrl`).
class AskDoubtButton extends ConsumerWidget {
  final String? subject, chapter, question, reference;
  final String label;
  final ButtonVariant variant;
  const AskDoubtButton({super.key, this.subject, this.chapter, this.question, this.reference, this.label = 'Ask a doubt', this.variant = ButtonVariant.ghost});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppButton(
      title: label,
      size: ButtonSize.sm,
      variant: variant,
      icon: Icon(LucideIcons.messageCircleQuestionMark, size: 14, color: c.foreground),
      onPressed: () => context.push(doubtComposeUrl(subject: subject, chapter: chapter, question: question, ref: reference)),
    );
  }
}
