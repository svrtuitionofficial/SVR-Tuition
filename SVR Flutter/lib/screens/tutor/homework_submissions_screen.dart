import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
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
import '../../lib/haptics.dart';
import '../../lib/device_profile.dart';
import '../../lib/monitoring.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/features/submissions/view_models/submission_correction_view_model.dart';
import '../../ui/ui.dart';

final _scoreFormatRegex = RegExp(r'^\d{1,3}/\d{1,3}$');
final _simplePercentRegex = RegExp(r'^\d{1,3}$');

/// "80" -> "80/100", "45/50" validated, "" -> "", invalid -> null
String? normalizeScoreFormat(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (_scoreFormatRegex.hasMatch(trimmed)) {
    final parts = trimmed.split('/').map(int.tryParse).toList();
    final earned = parts[0];
    final total = parts[1];
    if (earned == null || total == null || total <= 0 || earned < 0 || earned > total) return null;
    return '$earned/$total';
  }
  if (_simplePercentRegex.hasMatch(trimmed)) {
    final score = int.parse(trimmed);
    return score < 0 || score > 100 ? null : '$score/100';
  }
  return null;
}

class _Submission {
  final HomeworkSubmission sub;
  final Profile? student;
  const _Submission(this.sub, this.student);
}

class _Data {
  final Homework? homework;
  final List<_Submission> submissions;
  const _Data({required this.homework, required this.submissions});

  Map<String, dynamic> toJson() => {
        'homework': homework?.toJson(),
        'submissions': [
          for (final s in submissions) {'sub': s.sub.toJson(), 'student': s.student?.toJson()},
        ],
      };

  factory _Data.fromJson(Map<String, dynamic> j) => _Data(
        homework: j['homework'] == null ? null : Homework.fromJson(Map<String, dynamic>.from(j['homework'] as Map)),
        submissions: [
          for (final s in (j['submissions'] as List? ?? const []))
            _Submission(
              HomeworkSubmission.fromJson(Map<String, dynamic>.from((s as Map)['sub'] as Map)),
              s['student'] == null ? null : Profile.fromJson(Map<String, dynamic>.from(s['student'] as Map)),
            ),
        ],
      );
}

class _Grade {
  final String grade;
  final String feedback;
  const _Grade(this.grade, this.feedback);
}

class TutorHomeworkSubmissionsScreen extends HookConsumerWidget {
  final String id;
  const TutorHomeworkSubmissionsScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider);
    final homeworkId = id;
    final saving = useState<String?>(null);
    final grades = useState<Map<String, _Grade>>(const {});
    final correctionVm = useMemoized(() => SubmissionCorrectionViewModel(), const []);
    useEffect(() => correctionVm.dispose, [correctionVm]);
    // Keystrokes land here without a rebuild; `grades` only resets when the data reloads.
    final drafts = useRef(<String, _Grade>{});
    _Grade gradeOf(String id) => drafts.value[id] ?? grades.value[id] ?? const _Grade('', '');

    final data = useAsyncData<_Data>(
      () async {
        final results = await Future.wait([
          // maybeSingle: a deleted / foreign homework id shows "Homework not found" instead of an error screen.
          supabase.from('homework').select('*').eq('id', homeworkId).maybeSingle(),
          supabase.from('homework_submissions').select('*').eq('homework_id', homeworkId).order('submitted_at', ascending: false),
        ]);
        final hw = results[0] as Map<String, dynamic>?;
        if (hw == null) return const _Data(homework: null, submissions: []);
        final subs = (results[1] as List).cast<Map<String, dynamic>>();
        var submissions = <_Submission>[];
        if (subs.isNotEmpty) {
          final profiles = await supabase.from('profiles').select('*').inFilter('id', subs.map((s) => s['student_id'] as String).toList());
          final map = {for (final p in profiles) p['id'] as String: Profile.fromJson(p)};
          submissions = [for (final s in subs) _Submission(HomeworkSubmission.fromJson(s), map[s['student_id'] as String])];
        }
        return _Data(homework: Homework.fromJson(hw), submissions: submissions);
      },
      cacheKey: 'tutor-homework-submissions:$homeworkId',
      keys: [homeworkId],
      encode: (d) => d.toJson(),
      decode: (j) => _Data.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    // A class can exceed 30 submissions; page the cards instead of mounting every one.
    // Reset on homework change only: each grade save refetches, and must not collapse "Show more".
    final subRows = useWindowed(data.data?.submissions ?? const <_Submission>[], resetKeys: [homeworkId]);

    // Which card's Save triggered the refetch that is about to land.
    final justSaved = useRef<String?>(null);

    useEffect(() {
      final d = data.data;
      if (d == null) return null;
      // Server values are only the baseline. Typed-but-unsaved text in `drafts` must survive a refetch
      // (saving one card, pull-to-refresh, focus revalidation); only the card just saved drops its draft.
      grades.value = {for (final s in d.submissions) s.sub.id: _Grade(s.sub.grade ?? '', s.sub.feedback ?? '')};
      correctionVm.seedAttachments([
        for (final s in d.submissions) (id: s.sub.id, url: s.sub.correctedFileUrl, name: s.sub.correctedFileName),
      ]);
      final saved = justSaved.value;
      if (saved != null) {
        justSaved.value = null;
        drafts.value.remove(saved);
      }
      return null;
    }, [data.data]);

    void patchSub(String id, HomeworkSubmission Function(HomeworkSubmission) f) => data.setData(
          (d) => d == null ? d : _Data(homework: d.homework, submissions: [for (final s in d.submissions) s.sub.id == id ? _Submission(f(s.sub), s.student) : s]),
        );

    // The one grade write path (card Save and Grade mode chips).
    Future<void> writeGrade(String submissionId, String normalized, String feedback) async {
      final att = correctionVm.attachmentFor(submissionId);
      final res = await correctionVm.saveEvaluation(
        kind: SubmissionEvaluationKind.homework,
        submissionId: submissionId,
        grade: normalized,
        feedback: feedback,
        gradedBy: profile?.id ?? '',
        normalizeGrade: normalizeScoreFormat,
      );
      if (res.error != null) throw ApiError(400, res.error!);
      patchSub(
        submissionId,
        (sub) => HomeworkSubmission.fromJson({
          ...sub.toJson(),
          'grade': normalized.isEmpty ? null : normalized,
          'feedback': feedback.trim().isEmpty ? null : feedback.trim(),
          'corrected_file_url': att.url,
          'corrected_file_name': att.name,
          'graded_by': profile?.id,
          'graded_at': DateTime.now().toUtc().toIso8601String(),
        }),
      );
    }

    // Grade mode save: optimistic patch of the cached list, rolled back (with a toast) if the write fails.
    Future<bool> quickGrade(_Submission s, String normalized, String feedback) async {
      final original = s.sub;
      patchSub(
        original.id,
        (sub) => HomeworkSubmission.fromJson({
          ...sub.toJson(),
          'grade': normalized,
          'feedback': feedback.isEmpty ? null : feedback,
          'graded_by': profile?.id,
          'graded_at': DateTime.now().toUtc().toIso8601String(),
        }),
      );
      drafts.value.remove(original.id);
      try {
        await writeGrade(original.id, normalized, feedback);
        return true;
      } catch (e, st) {
        captureException(e, stack: st);
        patchSub(original.id, (_) => original);
        haptics.errorPattern();
        toast.error('Failed to save grade', s.student?.fullName);
        return false;
      }
    }

    Future<void> saveGrade(String submissionId) async {
      saving.value = submissionId;
      try {
        final g = gradeOf(submissionId);
        final res = await correctionVm.saveEvaluation(
          kind: SubmissionEvaluationKind.homework,
          submissionId: submissionId,
          grade: g.grade,
          feedback: g.feedback,
          gradedBy: profile?.id ?? '',
          normalizeGrade: normalizeScoreFormat,
        );
        if (res.error != null || res.payload == null) {
          toast.error(res.error ?? 'Invalid evaluation');
          return;
        }
        toast.success('Evaluation & feedback saved');
        justSaved.value = submissionId;
        data.refetch();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to save evaluation');
      } finally {
        saving.value = null;
      }
    }

    void view(String path) => openFile(path).catchError((e) => toast.error(errorMessage(e, 'Unable to open file')));

    Widget body;
    final d = data.data;
    if (data.loading && d == null) {
      body = const AppScreen(child: SkeletonList(count: 3));
    } else if (data.error != null && d == null) {
      body = AppScreen(child: ErrorState(error: data.error, onRetry: data.refetch));
    } else if (d?.homework == null) {
      body = const AppScreen(child: EmptyState(title: 'Homework not found'));
    } else {
      final homework = d!.homework!;
      final ungraded = [for (final s in d.submissions) if ((s.sub.grade ?? '').isEmpty) s];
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
                AppText(homework.title, variant: TextVariant.title),
                AppText('${d.submissions.length} submissions received', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
            if (ungraded.isNotEmpty)
              AppButton(
                title: 'Grade mode · ${ungraded.length} pending',
                onPressed: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => _GradeModeScreen(items: ungraded, outOf: gradeOutOf(d.submissions.map((x) => x.sub.grade)), onGrade: quickGrade, onOpen: view),
                  ),
                ),
                icon: const Icon(LucideIcons.zap, size: 16, color: Palette.white),
              ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  if (homework.description != null && homework.description!.isNotEmpty) AppText(homework.description!, variant: TextVariant.caption),
                  if (homework.dueDate != null && homework.dueDate!.isNotEmpty)
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.clock, size: 14, color: c.mutedForeground),
                        AppText('Due: ${formatDisplayDate(homework.dueDate)}', variant: TextVariant.caption, tone: TextTone.muted),
                      ],
                    ),
                  if (homework.fileUrl != null && homework.fileUrl!.isNotEmpty)
                    AppButton(
                      title: 'View Assignment File',
                      variant: ButtonVariant.outline,
                      size: ButtonSize.sm,
                      onPressed: () => view('/api/tutor/homework/${homework.id}/material'),
                      icon: Icon(LucideIcons.fileText, size: 14, color: c.foreground),
                    ),
                ],
              ),
            ),
            if (d.submissions.isEmpty)
              EmptyState(title: 'No submissions yet', icon: Icon(LucideIcons.fileText, size: 26, color: c.mutedForeground))
            else
              for (final s in subRows.visible)
                RepaintBoundary(
                  key: ValueKey(s.sub.id),
                  child: AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Avatar(name: s.student?.fullName, email: s.student?.email, size: 40),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText(s.student?.fullName ?? 'Unknown', variant: TextVariant.subheading, maxLines: 1),
                                AppText(s.student?.email ?? '', variant: TextVariant.small, tone: TextTone.muted),
                                AppText('Submitted: ${formatDateTime(s.sub.submittedAt)}', variant: TextVariant.small, tone: TextTone.muted),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (s.sub.fileUrl != null && s.sub.fileUrl!.isNotEmpty)
                        AppButton(
                          title: 'Download Submission',
                          variant: ButtonVariant.outline,
                          size: ButtonSize.sm,
                          onPressed: () => view('/api/tutor/homework/submissions/${s.sub.id}/view'),
                          icon: Icon(LucideIcons.download, size: 14, color: c.foreground),
                        )
                      else
                        const AppText('No file submitted', variant: TextVariant.caption, tone: TextTone.muted),
                      AppInput(
                        label: 'Grade (optional)',
                        placeholder: '80 or 80/100',
                        value: gradeOf(s.sub.id).grade,
                        onChanged: (v) => drafts.value[s.sub.id] = _Grade(v, gradeOf(s.sub.id).feedback),
                      ),
                      AppInput(
                        label: 'Correction Text / Remarks',
                        placeholder: 'Write corrected notes, remarks, or answers...',
                        value: gradeOf(s.sub.id).feedback,
                        onChanged: (v) => drafts.value[s.sub.id] = _Grade(gradeOf(s.sub.id).grade, v),
                        multiline: true,
                      ),
                      CorrectedFilePicker(
                        viewModel: correctionVm,
                        submissionId: s.sub.id,
                        studentId: s.sub.studentId,
                        savedUrl: s.sub.correctedFileUrl,
                        onOpenSaved: () => view('/api/tutor/homework/submissions/${s.sub.id}/view?kind=corrected'),
                      ),
                      AppButton(
                        title: saving.value == s.sub.id ? 'Saving...' : 'Save',
                        size: ButtonSize.sm,
                        onPressed: () => saveGrade(s.sub.id),
                        loading: saving.value == s.sub.id,
                        icon: const Icon(LucideIcons.save, size: 14, color: Palette.white),
                      ),
                      if (s.sub.gradedAt != null) AppText('Evaluated on ${formatDisplayDate(s.sub.gradedAt)}', variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                  ),
                ),
            ShowMore(remaining: subRows.remaining, pageSize: subRows.pageSize, onTap: subRows.showMore),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Homework Submissions'),
      body: body,
    );
  }
}

/// Most common total ("x/T") among grades already given for this homework; 100 when none.
int gradeOutOf(Iterable<String?> grades) {
  final counts = <int, int>{};
  for (final g in grades) {
    final t = int.tryParse((g ?? '').split('/').elementAtOrNull(1)?.trim() ?? '');
    if (t != null && t > 0) counts[t] = (counts[t] ?? 0) + 1;
  }
  if (counts.isEmpty) return 100;
  return counts.entries.reduce((a, b) => b.value > a.value || (b.value == a.value && b.key == 100) ? b : a).key;
}

/// Quick-score chips for a total: 100%..40% in 10% steps, rounded, distinct.
List<int> quickScores(int outOf) => {for (final p in const [10, 9, 8, 7, 6, 5, 4]) (outOf * p / 10).round()}.toList();
const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// Full-screen swipe-through of ungraded submissions: tap a score chip to save (optimistic) and advance.
class _GradeModeScreen extends HookConsumerWidget {
  /// Snapshot of ungraded submissions when Grade mode opened.
  final List<_Submission> items;
  /// Total the chips score against (matches grades already given for this homework).
  final int outOf;
  final Future<bool> Function(_Submission s, String normalized, String feedback) onGrade;
  final void Function(String path) onOpen;
  const _GradeModeScreen({required this.items, required this.outOf, required this.onGrade, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final motion = ref.watch(perfProvider.select((p) => p.motionScale));
    final controller = usePageController();
    final index = useState(0);
    // submission id -> grade saved (or in flight) during this session.
    final graded = useState<Map<String, String>>(const {});
    final total = items.length;
    final done = index.value >= total;

    void goTo(int page) {
      if (!controller.hasClients) return;
      if (motion == 0) {
        controller.jumpToPage(page);
      } else {
        controller.animateToPage(page, duration: Duration(milliseconds: (260 * motion).round()), curve: Curves.easeOutCubic);
      }
    }

    Future<void> grade(int i, String normalized, String feedback) async {
      final id = items[i].sub.id;
      final prev = graded.value[id];
      FocusScope.of(context).unfocus();
      haptics.selection();
      graded.value = {...graded.value, id: normalized};
      goTo(i + 1);
      if (await onGrade(items[i], normalized, feedback)) return;
      if (!context.mounted) return;
      final m = {...graded.value};
      if (prev == null) {
        m.remove(id);
      } else {
        m[id] = prev;
      }
      graded.value = m;
    }

    final firstUngraded = items.indexWhere((s) => !graded.value.containsKey(s.sub.id));

    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.xs, Spacing.xs, Spacing.sm, 0),
              child: Row(
                spacing: Spacing.xs,
                children: [
                  AppIconButton(
                    label: 'Close grade mode',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(LucideIcons.x, size: 22, color: c.foreground),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppText('Grade mode', variant: TextVariant.subheading, maxLines: 1),
                        AppText(
                          done ? '${graded.value.length} of $total graded' : '${index.value + 1} of $total',
                          variant: TextVariant.small,
                          tone: TextTone.muted,
                          style: _tabular,
                        ),
                      ],
                    ),
                  ),
                  if (!done)
                    AppButton(
                      title: 'Skip',
                      variant: ButtonVariant.ghost,
                      size: ButtonSize.sm,
                      onPressed: () => goTo(index.value + 1),
                      rightIcon: Icon(LucideIcons.chevronRight, size: 16, color: c.foreground),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.full),
                child: LinearProgressIndicator(
                  value: total == 0 ? 1 : graded.value.length / total,
                  minHeight: 4,
                  backgroundColor: c.muted,
                  color: Palette.emerald[600],
                ),
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: controller,
                itemCount: total + 1,
                onPageChanged: (i) => index.value = i,
                itemBuilder: (context, i) => i < total
                    ? _GradePage(
                        key: ValueKey(items[i].sub.id),
                        item: items[i],
                        savedGrade: graded.value[items[i].sub.id],
                        outOf: outOf,
                        onGrade: (g, f) => grade(i, g, f),
                        onOpen: onOpen,
                      )
                    : _GradeDone(
                        graded: graded.value.length,
                        total: total,
                        onReview: firstUngraded < 0 ? null : () => goTo(firstUngraded),
                        onClose: () => Navigator.of(context).pop(),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One submission in Grade mode; owns its feedback / custom-score text so typing rebuilds only this page.
class _GradePage extends HookConsumerWidget {
  final _Submission item;
  final String? savedGrade;
  final int outOf;
  final void Function(String normalized, String feedback) onGrade;
  final void Function(String path) onOpen;
  const _GradePage({super.key, required this.item, required this.savedGrade, required this.outOf, required this.onGrade, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final feedback = useState(item.sub.feedback ?? '');
    final custom = useState('');
    final s = item;

    void saveCustom() {
      final normalized = normalizeScoreFormat(custom.value);
      if (normalized == null || normalized.isEmpty) {
        toast.error('Enter grade as 80 or 80/100');
        return;
      }
      onGrade(normalized, feedback.value.trim());
    }

    final size = MediaQuery.sizeOf(context);
    // Tablet landscape: keep the page at a readable width instead of stretching chips edge to edge.
    final side = math.max(Spacing.md, (size.width - 760) / 2);
    final info = AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Avatar(name: s.student?.fullName, email: s.student?.email, size: 44),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(s.student?.fullName ?? 'Unknown', variant: TextVariant.heading, maxLines: 1),
                    AppText('Submitted: ${formatDateTime(s.sub.submittedAt)}', variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              ),
              if (savedGrade != null)
                AppBadge(
                  label: savedGrade!,
                  tone: BadgeTone.success,
                  icon: Icon(LucideIcons.check, size: 12, color: Palette.emerald[700]),
                ),
            ],
          ),
          if (s.sub.fileUrl != null && s.sub.fileUrl!.isNotEmpty)
            AppButton(
              title: 'Open Submission',
              variant: ButtonVariant.outline,
              onPressed: () => onOpen('/api/tutor/homework/submissions/${s.sub.id}/view'),
              icon: Icon(LucideIcons.fileText, size: 16, color: c.foreground),
            )
          else
            const AppText('No file submitted', variant: TextVariant.caption, tone: TextTone.muted),
        ],
      ),
    );
    final scoring = <Widget>[
      AppText('Score (out of $outOf)', variant: TextVariant.label),
      const SizedBox(height: Spacing.sm),
      Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          for (final v in quickScores(outOf))
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 56, minHeight: kTouchTarget),
              child: AppChip(
                label: '$v',
                outline: true,
                selected: savedGrade == '$v/$outOf',
                color: Palette.emerald[600],
                onTap: () => onGrade('$v/$outOf', feedback.value.trim()),
              ),
            ),
        ],
      ),
      const SizedBox(height: Spacing.md),
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: AppInput(
              label: 'Other score',
              placeholder: outOf == 100 ? '45/50' : '45/$outOf',
              value: custom.value,
              onChanged: (v) => custom.value = v,
              textInputAction: TextInputAction.done,
              onSubmitted: saveCustom,
            ),
          ),
          AppButton(title: 'Save', variant: ButtonVariant.outline, onPressed: saveCustom),
        ],
      ),
      const SizedBox(height: Spacing.md),
      AppInput(
        label: 'Feedback',
        placeholder: 'Optional short feedback...',
        value: feedback.value,
        onChanged: (v) => feedback.value = v,
        maxLength: 300,
        multiline: true,
      ),
    ];
    // Phone landscape (~280 dp tall): submission on the left, score chips on the right, so grading needs no scroll.
    if (size.height < 500 && size.width >= 600) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.xs, Spacing.xs, Spacing.xl), children: [info])),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Spacing.xs, Spacing.xs, Spacing.md, Spacing.xl),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: scoring,
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(side, Spacing.xs, side, Spacing.xl),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        info,
        const SizedBox(height: Spacing.md),
        ...scoring,
      ],
    );
  }
}

/// Last page of Grade mode.
class _GradeDone extends ConsumerWidget {
  final int graded;
  final int total;
  final VoidCallback? onReview;
  final VoidCallback onClose;
  const _GradeDone({required this.graded, required this.total, required this.onReview, required this.onClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final all = graded >= total;
    final tint = all ? Palette.emerald[600]! : c.primary;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: Spacing.md,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: tint.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(all ? LucideIcons.circleCheckBig : LucideIcons.listChecks, size: 36, color: tint),
            ),
            AppText(all ? 'All graded' : '$graded of $total graded', variant: TextVariant.title, textAlign: TextAlign.center, style: _tabular),
            AppText(
              all ? 'Every pending submission now has a grade.' : '${total - graded} skipped. Go back to grade them, or finish later from the list.',
              variant: TextVariant.caption,
              tone: TextTone.muted,
              textAlign: TextAlign.center,
            ),
            if (!all && onReview != null) AppButton(title: 'Review skipped', variant: ButtonVariant.outline, onPressed: onReview, fullWidth: true),
            AppButton(title: 'Done', onPressed: onClose, fullWidth: true),
          ],
        ),
      ),
    );
  }
}
