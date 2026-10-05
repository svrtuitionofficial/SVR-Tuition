import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/device_profile.dart';
import '../../models/json_helpers.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chapter_picker.dart';
import 'learning_data.dart';
import 'learning_logic.dart';
import 'learning_widgets.dart';

enum _Kind { exams, quizzes }

class _Exam {
  final String id, name, date;
  final String? chapterId;
  const _Exam(this.id, this.name, this.date, this.chapterId);
}

class _Quiz {
  final String id, title, createdAt;
  final List<Map<String, dynamic>> questions;
  const _Quiz(this.id, this.title, this.createdAt, this.questions);
  int get tagged => questions.where((q) => learningUuid(q['chapter_id']) != null).length;
}

String? learningUuid(Object? v) => v is String && RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(v) ? v : null;

/// Tag a batch's exams (one chapter each) and quiz questions (per question) with syllabus chapters — the input for
/// Topic Mastery and practice quizzes.
class TagTestsScreen extends HookConsumerWidget {
  final BatchLite batch;
  const TagTestsScreen({super.key, required this.batch});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final kind = useState(_Kind.exams);
    final chapters = useBatchChapters(batch.id);
    final byId = useMemoized(() => {for (final ch in chapters.data ?? const <SyllabusChapter>[]) ch.id: ch}, [chapters.data]);

    final exams = useAsyncData<List<_Exam>>(
      () async {
        final rows = await supabase.from('exams').select('id, name, exam_date, chapter_id').eq('batch_id', batch.id).order('exam_date', ascending: false).limit(80);
        return [for (final r in rows) _Exam('${r['id']}', '${r['name'] ?? 'Exam'}', '${r['exam_date'] ?? ''}', r['chapter_id'] as String?)];
      },
      keys: [batch.id],
    );
    final quizzes = useAsyncData<List<_Quiz>>(
      () async {
        final rows = await supabase.from('quizzes').select('id, title, created_at, questions').eq('batch_id', batch.id).order('created_at', ascending: false).limit(30);
        return [
          for (final r in rows)
            _Quiz('${r['id']}', '${r['title'] ?? 'Quiz'}', '${r['created_at'] ?? ''}', [for (final q in asList(r['questions']) ?? const []) if (q is Map) Map<String, dynamic>.from(q)]),
        ];
      },
      keys: [batch.id],
      enabled: kind.value == _Kind.quizzes,
    );
    final examRows = useWindowed(exams.data ?? const <_Exam>[]);

    Future<void> tagExam(_Exam e) async {
      final pick = await showChapterPicker(context, batchId: batch.id, selectedId: e.chapterId, title: e.name);
      if (pick == null || pick.chapter?.id == e.chapterId) return;
      try {
        final row = await supabase.from('exams').update({'chapter_id': pick.chapter?.id}).eq('id', e.id).select('id').maybeSingle();
        if (!context.mounted) return;
        if (row == null) {
          toast.error('Could not tag', 'Only tutors of this batch can edit its exams.');
          return;
        }
        exams.setData((prev) => [for (final x in prev ?? const <_Exam>[]) x.id == e.id ? _Exam(x.id, x.name, x.date, pick.chapter?.id) : x]);
        toast.success(pick.chapter == null ? 'Tag removed' : 'Tagged "${pick.chapter!.title}"');
      } catch (err) {
        if (context.mounted) toast.error('Could not tag', errorMessage(err));
      }
    }

    Future<void> openQuiz(_Quiz q) async {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _QuizTagScreen(batch: batch, quiz: q)));
      if (saved == true && context.mounted) await quizzes.refetch();
    }

    Widget stateFor(AsyncData<Object?> d, Widget Function() ok) {
      if (d.error != null && d.data == null) {
        return isMissingSchema(d.error)
            ? SetupNeededState(migration: kLearningMigration, feature: 'Chapter tags', onRetry: d.refetch)
            : ErrorState(error: d.error, onRetry: d.refetch);
      }
      if (d.data == null) return const SkeletonList(count: 4);
      return ok();
    }

    String chapterLabel(String? id) => id == null ? 'Untagged' : (byId[id]?.label ?? 'Chapter');

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Tag tests · ${batch.name}'),
      body: AppScreen(
        onRefresh: () async {
          await chapters.refetch();
          await (kind.value == _Kind.exams ? exams.refetch() : quizzes.refetch());
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Segmented<_Kind>(
              value: kind.value,
              onChanged: (v) => kind.value = v,
              options: const [SegmentOption(value: _Kind.exams, label: 'Exams'), SegmentOption(value: _Kind.quizzes, label: 'Quiz questions')],
            ),
            if ((chapters.data ?? const []).isEmpty && chapters.data != null)
              const AppText('This batch has no chapters yet — add them in Syllabus Tracker first.', variant: TextVariant.small, tone: TextTone.warning),
            if (kind.value == _Kind.exams)
              stateFor(exams, () {
                final list = exams.data!;
                if (list.isEmpty) return EmptyState(title: 'No exams yet', icon: Icon(LucideIcons.fileText, size: 26, color: c.mutedForeground));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    const AppText('One chapter per exam. Quiz exams are scored per question — tag their questions instead.', variant: TextVariant.small, tone: TextTone.muted),
                    for (final e in examRows.visible)
                      ListRow(
                        key: ValueKey(e.id),
                        title: e.name,
                        subtitle: e.date.isEmpty ? null : shortDate(e.date),
                        onTap: () => tagExam(e),
                        right: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 140),
                          child: AppBadge(label: chapterLabel(e.chapterId), tone: e.chapterId == null ? BadgeTone.neutral : BadgeTone.primary),
                        ),
                      ),
                    ShowMore(remaining: examRows.remaining, pageSize: examRows.pageSize, onTap: examRows.showMore),
                  ],
                );
              })
            else
              stateFor(quizzes, () {
                final list = quizzes.data!;
                if (list.isEmpty) return EmptyState(title: 'No quizzes yet', icon: Icon(LucideIcons.listChecks, size: 26, color: c.mutedForeground));
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    for (final q in list)
                      ListRow(
                        key: ValueKey(q.id),
                        title: q.title,
                        subtitle: '${shortDate(q.createdAt)} · ${q.tagged}/${q.questions.length} questions tagged',
                        onTap: () => openQuiz(q),
                        chevron: true,
                      ),
                  ],
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _QuizTagScreen extends HookConsumerWidget {
  final BatchLite batch;
  final _Quiz quiz;
  const _QuizTagScreen({required this.batch, required this.quiz});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final chapters = useBatchChapters(batch.id);
    final byId = useMemoized(() => {for (final ch in chapters.data ?? const <SyllabusChapter>[]) ch.id: ch}, [chapters.data]);
    final tags = useState<List<String?>>([for (final q in quiz.questions) learningUuid(q['chapter_id'])]);
    final saving = useState(false);
    final dirty = useState(false);
    final cacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));

    Future<void> pickFor(int i) async {
      final pick = await showChapterPicker(context, batchId: batch.id, selectedId: tags.value[i], title: 'Question ${i + 1}');
      if (pick == null) return;
      tags.value = [for (var k = 0; k < tags.value.length; k++) k == i ? pick.chapter?.id : tags.value[k]];
      dirty.value = true;
    }

    Future<void> tagUntagged() async {
      final pick = await showChapterPicker(context, batchId: batch.id, title: 'Tag all untagged questions');
      if (pick?.chapter == null) return;
      tags.value = [for (final t in tags.value) t ?? pick!.chapter!.id];
      dirty.value = true;
    }

    Future<void> save() async {
      saving.value = true;
      try {
        await supabase.rpc('learning_tag_quiz', params: {'p_quiz_id': quiz.id, 'p_tags': tags.value});
        if (!context.mounted) return;
        toast.success('Tags saved', '${tags.value.where((t) => t != null).length}/${tags.value.length} questions tagged');
        Navigator.of(context).pop(true);
      } catch (e) {
        if (!context.mounted) return;
        toast.error('Could not save tags', isMissingSchema(e) ? 'Ask the admin to run $kLearningMigration.' : errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !dirty.value || saving.value,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        final leave = await showConfirmDialog(context, title: 'Discard tags?', message: 'Your chapter tags are not saved yet.', confirmLabel: 'Discard', destructive: true);
        if (leave) nav.pop(false);
      },
      child: Scaffold(
        backgroundColor: c.background,
        appBar: stackAppBar(context, ref, quiz.title),
        body: Column(
          children: [
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(Spacing.lg),
                scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
                itemCount: quiz.questions.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.md),
                      child: AppButton(
                        title: 'Tag all untagged…',
                        variant: ButtonVariant.outline,
                        onPressed: tagUntagged,
                        icon: Icon(LucideIcons.tags, size: 16, color: c.foreground),
                      ),
                    );
                  }
                  final k = i - 1;
                  final q = quiz.questions[k];
                  final tag = tags.value[k];
                  return Padding(
                    key: ValueKey(k),
                    padding: const EdgeInsets.only(bottom: Spacing.sm),
                    child: AppCard(
                      onTap: () => pickFor(k),
                      padding: const EdgeInsets.all(Spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Spacing.sm,
                        children: [
                          AppText('Q${k + 1}. ${q['prompt'] ?? ''}', variant: TextVariant.body, maxLines: 3, overflow: TextOverflow.ellipsis),
                          AppBadge(label: tag == null ? 'Untagged · tap to tag' : (byId[tag]?.label ?? 'Chapter'), tone: tag == null ? BadgeTone.neutral : BadgeTone.primary, icon: Icon(LucideIcons.bookMarked, size: 11, color: tag == null ? c.mutedForeground : c.primary)),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.md),
                child: AppButton(title: saving.value ? 'Saving…' : 'Save tags', onPressed: saving.value || !dirty.value ? null : save, loading: saving.value, fullWidth: true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
