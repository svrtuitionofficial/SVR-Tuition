import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/submissions/corrected_file_picker.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../domain/models/portal_workflows_models.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/files.dart';
import '../../lib/monitoring.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/features/submissions/view_models/submission_correction_view_model.dart';
import '../../ui/ui.dart';
import 'homework_submissions_screen.dart' show normalizeScoreFormat;

class _SubmissionWithStudent {
  final TestSubmission sub;
  final Profile? student;
  const _SubmissionWithStudent(this.sub, this.student);
}

class _Data {
  final TestPaper? paper;
  final Batch? batch;
  final List<_SubmissionWithStudent> submissions;
  const _Data({required this.paper, this.batch, required this.submissions});

  Map<String, dynamic> toJson() => {
        'paper': paper?.toJson(),
        'batch': batch?.toJson(),
        'submissions': [
          for (final s in submissions) {'sub': s.sub.toJson(), 'student': s.student?.toJson()},
        ],
      };

  factory _Data.fromJson(Map<String, dynamic> j) => _Data(
        paper: j['paper'] == null ? null : TestPaper.fromJson(Map<String, dynamic>.from(j['paper'] as Map)),
        batch: j['batch'] == null ? null : Batch.fromJson(Map<String, dynamic>.from(j['batch'] as Map)),
        submissions: [
          for (final s in (j['submissions'] as List? ?? const []))
            _SubmissionWithStudent(
              TestSubmission.fromJson(Map<String, dynamic>.from((s as Map)['sub'] as Map)),
              s['student'] == null ? null : Profile.fromJson(Map<String, dynamic>.from(s['student'] as Map)),
            ),
        ],
      );
}

class TutorTestPaperSubmissionsScreen extends HookConsumerWidget {
  final String id;
  const TutorTestPaperSubmissionsScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider);
    final testPaperId = id;
    final searchQuery = useState('');
    final grading = useState<String?>(null);
    // Typed text lives in refs: a keystroke must not rebuild every submission card.
    final gradeInput = useRef('');
    final feedbackInput = useRef('');
    final saving = useState(false);
    final correctionVm = useMemoized(() => SubmissionCorrectionViewModel(), const []);
    useEffect(() => correctionVm.dispose, [correctionVm]);

    final data = useAsyncData<_Data>(
      () async {
        final results = await Future.wait([
          // maybeSingle: a deleted paper shows "Test paper not found" instead of an error screen.
          supabase.from('test_papers').select('*').eq('id', testPaperId).maybeSingle(),
          supabase.from('test_submissions').select('*').eq('test_paper_id', testPaperId).order('submitted_at', ascending: false),
        ]);
        final paper = results[0] as Map<String, dynamic>?;
        if (paper == null) return const _Data(paper: null, submissions: []);
        final subs = (results[1] as List).cast<Map<String, dynamic>>();
        Batch? batch;
        final batchId = paper['batch_id'] as String?;
        if (batchId != null) {
          final b = await supabase.from('batches').select('*').eq('id', batchId).maybeSingle();
          if (b != null) batch = Batch.fromJson(b);
        }
        var submissions = <_SubmissionWithStudent>[];
        if (subs.isNotEmpty) {
          final profiles = await supabase.from('profiles').select('*').inFilter('id', subs.map((s) => s['student_id'] as String).toSet().toList());
          final map = {for (final p in profiles) p['id'] as String: Profile.fromJson(p)};
          submissions = [for (final s in subs) _SubmissionWithStudent(TestSubmission.fromJson(s), map[s['student_id'] as String])];
        }
        return _Data(paper: TestPaper.fromJson(paper), batch: batch, submissions: submissions);
      },
      cacheKey: 'tutor-test-submissions:$testPaperId',
      keys: [testPaperId],
      encode: (d) => d.toJson(),
      decode: (j) => _Data.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    useEffect(() {
      final d = data.data;
      if (d == null) return null;
      correctionVm.seedAttachments([
        for (final s in d.submissions) (id: s.sub.id, url: s.sub.correctedFileUrl, name: s.sub.correctedFileName),
      ]);
      return null;
    }, [data.data]);

    Future<void> handleGrade(String submissionId) async {
      saving.value = true;
      try {
        final res = await correctionVm.saveEvaluation(
          kind: SubmissionEvaluationKind.testPaper,
          submissionId: submissionId,
          grade: gradeInput.value,
          feedback: feedbackInput.value,
          gradedBy: profile?.id ?? '',
          normalizeGrade: normalizeScoreFormat,
        );
        if (res.error != null || res.payload == null) {
          toast.error(res.error ?? 'Invalid evaluation');
          return;
        }
        toast.success('Evaluation saved & sent to student!');
        grading.value = null;
        gradeInput.value = '';
        feedbackInput.value = '';
        data.refetch();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to save evaluation');
      } finally {
        saving.value = false;
      }
    }

    final filtered = useMemoized(() {
      final q = searchQuery.value.toLowerCase();
      return (data.data?.submissions ?? const <_SubmissionWithStudent>[])
          .where((s) => (s.student?.fullName?.toLowerCase().contains(q) ?? false) || (s.student?.email.toLowerCase().contains(q) ?? false))
          .toList();
    }, [data.data, searchQuery.value]);
    final stats = useMemoized(() {
      final subs = data.data?.submissions ?? const <_SubmissionWithStudent>[];
      final graded = subs.where((s) => s.sub.grade != null && s.sub.grade!.isNotEmpty).length;
      return (total: subs.length, graded: graded, pending: subs.length - graded);
    }, [data.data]);

    // Page the cards: a whole batch's submissions can pass 30 rows.
    final subRows = useWindowed(filtered, resetKeys: [searchQuery.value, data.data]);

    void view(String path) => openFile(path).catchError((e) => toast.error(errorMessage(e, 'Unable to open file')));

    Widget statCard(String value, String label, {Color? color}) => Expanded(
          child: AppCard(
            padding: const EdgeInsets.all(Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AppText(value, variant: TextVariant.title, color: color),
                AppText(label, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
              ],
            ),
          ),
        );

    Widget body;
    final d = data.data;
    if (data.loading && d == null) {
      body = const AppScreen(child: SkeletonList(count: 3));
    } else if (data.error != null && d == null) {
      body = AppScreen(child: ErrorState(error: data.error, onRetry: data.refetch));
    } else if (d?.paper == null) {
      body = AppScreen(child: EmptyState(title: 'Test paper not found', action: () => context.canPop() ? context.pop() : context.go('/tutor/test-papers'), actionLabel: 'Go Back'));
    } else {
      final paper = d!.paper!;
      body = AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(paper.title, variant: TextVariant.title),
                AppText([?d.batch?.name, formatDisplayDate(paper.testDate)].join(' • '), variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
            Row(
              spacing: Spacing.sm,
              children: [
                statCard('${stats.total}', 'Total Submissions'),
                statCard('${stats.graded}', 'Graded', color: Palette.green[600]),
                statCard('${stats.pending}', 'Pending Review', color: Palette.amber[500]),
              ],
            ),
            AppButton(
              title: 'View Paper',
              variant: ButtonVariant.outline,
              onPressed: () => view('/api/test-papers/${paper.id}/view'),
              icon: Icon(LucideIcons.fileText, size: 16, color: c.foreground),
            ),
            AppInput(
              placeholder: 'Search students...',
              value: searchQuery.value,
              onChanged: (v) => searchQuery.value = v,
              left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            ),
            if (filtered.isEmpty)
              EmptyState(title: d.submissions.isEmpty ? 'No submissions yet' : 'No matching submissions found')
            else
              for (final s in subRows.visible)
                Builder(
                  key: ValueKey(s.sub.id),
                  builder: (context) {
                    final sub = s.sub;
                    final isGrading = grading.value == sub.id;
                    final hasGrade = sub.grade != null && sub.grade!.isNotEmpty;
                    return RepaintBoundary(
                      child: AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            spacing: Spacing.sm,
                            children: [
                              Avatar(name: s.student?.fullName, email: s.student?.email, size: 40),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText(s.student?.fullName ?? 'Unknown Student', variant: TextVariant.subheading, maxLines: 1),
                                    AppText(s.student?.email ?? '', variant: TextVariant.small, tone: TextTone.muted),
                                  ],
                                ),
                              ),
                              if (hasGrade)
                                AppBadge(label: sub.grade!, tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheckBig, size: 12, color: Palette.emerald[600]))
                              else
                                AppBadge(label: 'Pending', tone: BadgeTone.warning, icon: Icon(LucideIcons.clock, size: 12, color: Palette.amber[600])),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: Spacing.sm),
                            child: Wrap(
                              spacing: Spacing.sm,
                              runSpacing: Spacing.sm,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.7),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.sm)),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 4,
                                      children: [
                                        Icon(LucideIcons.fileText, size: 12, color: c.mutedForeground),
                                        Flexible(child: AppText(sub.fileName ?? '', variant: TextVariant.small, maxLines: 1)),
                                      ],
                                    ),
                                  ),
                                ),
                                AppText(formatDisplayDateIST(sub.submittedAt, 'MMM d, hh:mm a'), variant: TextVariant.small, tone: TextTone.muted),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: Spacing.md),
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Expanded(
                                  child: AppButton(
                                    title: 'View',
                                    size: ButtonSize.sm,
                                    variant: ButtonVariant.outline,
                                    onPressed: () => view('/api/test-submissions/${sub.id}/view'),
                                    icon: Icon(LucideIcons.download, size: 14, color: c.foreground),
                                  ),
                                ),
                                if (!isGrading)
                                  Expanded(
                                    child: AppButton(
                                      title: hasGrade || (sub.feedback?.isNotEmpty ?? false) || (sub.correctedFileUrl?.isNotEmpty ?? false) ? 'Edit' : 'Grade / Correct',
                                      size: ButtonSize.sm,
                                      onPressed: () {
                                        grading.value = sub.id;
                                        gradeInput.value = sub.grade ?? '';
                                        feedbackInput.value = sub.feedback ?? '';
                                        correctionVm.setAttachment(
                                          sub.id,
                                          CorrectedAttachment(url: sub.correctedFileUrl, name: sub.correctedFileName),
                                        );
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (isGrading)
                            Container(
                              margin: const EdgeInsets.only(top: Spacing.md),
                              padding: const EdgeInsets.all(Spacing.md),
                              decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.lg)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                spacing: Spacing.md,
                                children: [
                                  AppInput(label: 'Grade (optional)', placeholder: '80 or 80/100', value: gradeInput.value, onChanged: (v) => gradeInput.value = v),
                                  AppInput(label: 'Correction Text / Remarks', placeholder: 'Write corrected notes or feedback...', value: feedbackInput.value, onChanged: (v) => feedbackInput.value = v, multiline: true),
                                  CorrectedFilePicker(
                                    viewModel: correctionVm,
                                    submissionId: sub.id,
                                    studentId: sub.studentId,
                                    savedUrl: sub.correctedFileUrl,
                                    onOpenSaved: () => view('/api/test-submissions/${sub.id}/view?kind=corrected'),
                                  ),
                                  Row(
                                    spacing: Spacing.sm,
                                    children: [
                                      Expanded(child: AppButton(title: 'Save', size: ButtonSize.sm, onPressed: () => handleGrade(sub.id), loading: saving.value)),
                                      Expanded(child: AppButton(title: 'Cancel', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => grading.value = null)),
                                    ],
                                  ),
                                ],
                              ),
                            )
                          else if ((sub.feedback != null && sub.feedback!.isNotEmpty) || (sub.correctedFileUrl != null && sub.correctedFileUrl!.isNotEmpty))
                            Padding(
                              padding: const EdgeInsets.only(top: Spacing.sm),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: Spacing.xs,
                                children: [
                                  if (sub.feedback != null && sub.feedback!.isNotEmpty)
                                    Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(text: 'Feedback:', style: textStyleFor(TextVariant.label, c)),
                                          TextSpan(text: ' ${sub.feedback}', style: textStyleFor(TextVariant.caption, c, TextTone.muted)),
                                        ],
                                      ),
                                    ),
                                  if (sub.correctedFileUrl != null && sub.correctedFileUrl!.isNotEmpty)
                                    AppButton(
                                      title: 'Corrected: ${sub.correctedFileName ?? 'View File'}',
                                      size: ButtonSize.sm,
                                      variant: ButtonVariant.outline,
                                      onPressed: () => view('/api/test-submissions/${sub.id}/view?kind=corrected'),
                                      icon: Icon(LucideIcons.fileCheck, size: 14, color: Palette.emerald[600]),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      ),
                    );
                  },
                ),
            ShowMore(remaining: subRows.remaining, pageSize: subRows.pageSize, onTap: subRows.showMore),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Submissions'),
      body: body,
    );
  }
}
