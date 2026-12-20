import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/supabase.dart';
import '../../../domain/models/portal_workflows_models.dart';
import '../../../lib/date_utils.dart';
import '../../../theme/theme.dart';
import '../../../ui/features/quiz_review/view_models/quiz_answer_review_view_model.dart';
import '../../../ui/ui.dart';

class QuizAnswerReview extends StatefulWidget {
  final String quizId;
  final String studentId;
  const QuizAnswerReview({super.key, required this.quizId, required this.studentId});

  @override
  State<QuizAnswerReview> createState() => _QuizAnswerReviewState();
}

class _QuizAnswerReviewState extends State<QuizAnswerReview> {
  late final QuizAnswerReviewViewModel _vm = QuizAnswerReviewViewModel()
    ..load(quizId: widget.quizId, studentId: widget.studentId);

  final _remark = TextEditingController();
  String? _saved;
  String _feedback = '';
  bool _saving = false;

  Map<String, Object?> get _params => {'p_quiz_id': widget.quizId, 'p_student_id': widget.studentId};

  @override
  void initState() {
    super.initState();
    _loadRemark();
  }

  Future<void> _loadRemark() async {
    try {
      final value = await supabase.rpc('staff_quiz_remark', params: _params) as String? ?? '';
      if (!mounted) return;
      _remark.text = value;
      setState(() => _saved = value);
    } catch (_) {
      if (mounted) setState(() => _feedback = 'Could not load the staff remark.');
    }
  }

  Future<void> _saveRemark() async {
    setState(() => _saving = true);
    try {
      final value = await supabase.rpc('staff_quiz_remark', params: {..._params, 'p_remark': _remark.text.trim()}) as String? ?? '';
      if (!mounted) return;
      _remark.text = value;
      setState(() {
        _saved = value;
        _feedback = 'Staff remark saved.';
      });
    } catch (_) {
      if (mounted) setState(() => _feedback = 'Could not save the remark. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _vm.dispose();
    _remark.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        if (_vm.isLoading) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: Spacing.xl),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (_vm.error != null) {
          return AppText('Could not load answers: ${_vm.error}', tone: TextTone.destructive);
        }
        final review = _vm.review;
        if (review == null || review.questions.isEmpty) {
          return const AppText('No submitted questions found.', tone: TextTone.muted);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_saved != null) ...[
              TextField(
                controller: _remark,
                enabled: !_saving,
                maxLength: 1000,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Staff remark'),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saving || _remark.text.trim() == _saved ? null : _saveRemark,
                  child: Text(_saving ? 'Saving…' : 'Save remark'),
                ),
              ),
            ],
            if (_feedback.isNotEmpty) AppText(_feedback),
            _ReviewBody(review: review),
          ],
        );
      },
    );
  }
}

class _ReviewBody extends ConsumerWidget {
  final QuizReview review;
  const _ReviewBody({required this.review});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final okColor = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final errColor = isDark ? Palette.rose[400]! : Palette.rose[600]!;
    final warnColor = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        if (review.score != null || review.submittedAt != null)
          Container(
            padding: const EdgeInsets.all(Spacing.sm),
            decoration: BoxDecoration(
              color: c.surface,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (review.score != null && review.maxScore != null)
                  AppText('Score: ${review.score}/${review.maxScore}', variant: TextVariant.label),
                if (review.submittedAt != null)
                  AppText(
                    'Submitted ${formatDisplayDateIST(review.submittedAt, 'd MMM, h:mm a')}',
                    variant: TextVariant.small,
                    tone: TextTone.muted,
                  ),
              ],
            ),
          ),
        for (var i = 0; i < review.questions.length; i++)
          Builder(
            builder: (_) {
              final q = review.questions[i];
              return AppCard(
                padding: const EdgeInsets.all(Spacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.sm,
                      children: [
                        Expanded(
                          child: AppText('${i + 1}. ${q.prompt}', variant: TextVariant.label),
                        ),
                        AppText(
                          '${q.earnedPoints}/${q.points} pts',
                          variant: TextVariant.small,
                          color: q.isCorrect ? okColor : errColor,
                        ),
                      ],
                    ),
                    AppText(
                      'Student answer: ${q.selectedLabel}',
                      variant: TextVariant.small,
                      color: q.isCorrect ? okColor : (q.isAnswered ? errColor : warnColor),
                    ),
                    if (q.correctLabel != null)
                      AppText('Correct answer: ${q.correctLabel}', variant: TextVariant.small),
                    if (q.explanation != null)
                      AppText(q.explanation!, variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}
