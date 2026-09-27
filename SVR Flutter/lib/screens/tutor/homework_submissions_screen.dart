import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/files.dart';
import '../../lib/monitoring.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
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
    // Keystrokes land here without a rebuild; `grades` only resets when the data reloads.
    final drafts = useRef(<String, _Grade>{});
    _Grade gradeOf(String id) => drafts.value[id] ?? grades.value[id] ?? const _Grade('', '');

    final data = useAsyncData<_Data>(
      () async {
        final results = await Future.wait([
          supabase.from('homework').select('*').eq('id', homeworkId).single(),
          supabase.from('homework_submissions').select('*').eq('homework_id', homeworkId).order('submitted_at', ascending: false),
        ]);
        final hw = results[0] as Map<String, dynamic>;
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
    final subRows = useWindowed(data.data?.submissions ?? const <_Submission>[], resetKeys: [data.data]);

    // Which card's Save triggered the refetch that is about to land.
    final justSaved = useRef<String?>(null);

    useEffect(() {
      final d = data.data;
      if (d == null) return null;
      // Server values are only the baseline. Typed-but-unsaved text in `drafts` must survive a refetch
      // (saving one card, pull-to-refresh, focus revalidation); only the card just saved drops its draft.
      grades.value = {for (final s in d.submissions) s.sub.id: _Grade(s.sub.grade ?? '', s.sub.feedback ?? '')};
      final saved = justSaved.value;
      if (saved != null) {
        justSaved.value = null;
        drafts.value.remove(saved);
      }
      return null;
    }, [data.data]);

    Future<void> saveGrade(String submissionId) async {
      saving.value = submissionId;
      try {
        final g = gradeOf(submissionId);
        final normalized = normalizeScoreFormat(g.grade);
        if (normalized == null) {
          toast.error('Enter grade as 80 or 80/100');
          return;
        }
        await supabase.from('homework_submissions').update({
          'grade': normalized.isEmpty ? null : normalized,
          'feedback': g.feedback.isEmpty ? null : g.feedback,
          'graded_by': profile!.id,
          'graded_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', submissionId);
        toast.success('Grade saved');
        justSaved.value = submissionId;
        data.refetch();
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Failed to save grade');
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
                        label: 'Grade',
                        placeholder: '80 or 80/100',
                        value: gradeOf(s.sub.id).grade,
                        onChanged: (v) => drafts.value[s.sub.id] = _Grade(v, gradeOf(s.sub.id).feedback),
                      ),
                      AppInput(
                        label: 'Feedback',
                        placeholder: 'Optional feedback...',
                        value: gradeOf(s.sub.id).feedback,
                        onChanged: (v) => drafts.value[s.sub.id] = _Grade(gradeOf(s.sub.id).grade, v),
                        multiline: true,
                      ),
                      AppButton(
                        title: saving.value == s.sub.id ? 'Saving...' : 'Save',
                        size: ButtonSize.sm,
                        onPressed: () => saveGrade(s.sub.id),
                        loading: saving.value == s.sub.id,
                        icon: const Icon(LucideIcons.save, size: 14, color: Palette.white),
                      ),
                      if (s.sub.gradedAt != null) AppText('Graded on ${formatDisplayDate(s.sub.gradedAt)}', variant: TextVariant.small, tone: TextTone.muted),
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
