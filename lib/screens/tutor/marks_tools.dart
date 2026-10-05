import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/date_utils.dart';
import '../../models/models.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Pass mark used across marks entry (the cards colour < 40 % red).
const kPassPercent = 40;

/// Distribution buckets by percent of the total: <40, 40–59, 60–74, 75–89, 90+.
const kMarksBucketLabels = ['<40', '40–59', '60–74', '75–89', '90+'];

typedef MarksStats = ({int count, double avg, num highest, num lowest, int passPct, List<int> buckets});

/// Class analytics for one test from the entered scores (nulls = not entered). Null when nothing is entered.
MarksStats? marksStats(Iterable<num?> scores, int totalMarks) {
  final s = scores.whereType<num>().toList();
  if (s.isEmpty) return null;
  final total = totalMarks <= 0 ? 100 : totalMarks;
  final buckets = List<int>.filled(5, 0);
  var pass = 0;
  for (final v in s) {
    final pct = v / total * 100;
    if (pct >= kPassPercent) pass++;
    buckets[pct < 40 ? 0 : pct < 60 ? 1 : pct < 75 ? 2 : pct < 90 ? 3 : 4]++;
  }
  return (
    count: s.length,
    avg: s.fold<num>(0, (a, b) => a + b) / s.length,
    highest: s.reduce((a, b) => a > b ? a : b),
    lowest: s.reduce((a, b) => a < b ? a : b),
    passPct: (pass / s.length * 100).round(),
    buckets: buckets,
  );
}

String _n(num v) => v == v.truncate() ? v.toInt().toString() : v.toStringAsFixed(1);

final _bucketColors = [Palette.red[500]!, Palette.amber[500]!, Palette.blue[500]!, Palette.green[500]!, Palette.emerald[700]!];

/// Avg / highest / lowest / pass % + a distribution bar for the selected test. Updates as marks are committed.
class MarksStatsCard extends ConsumerWidget {
  final MarksStats stats;
  final int totalMarks;
  final int rosterSize;
  const MarksStatsCard({super.key, required this.stats, required this.totalMarks, required this.rosterSize});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = stats;
    final total = totalMarks <= 0 ? 100 : totalMarks;
    Widget tile(String value, String label) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm, horizontal: 4),
            decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.md)),
            child: Column(
              children: [
                FittedBox(fit: BoxFit.scaleDown, child: AppText(value, variant: TextVariant.subheading, maxLines: 1)),
                AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, textAlign: TextAlign.center),
              ],
            ),
          ),
        );
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          AppText('Class analytics · ${s.count}/$rosterSize entered', variant: TextVariant.label),
          Row(
            spacing: Spacing.xs,
            children: [
              tile(_n(s.avg), 'Average'),
              tile(_n(s.highest), 'Highest'),
              tile(_n(s.lowest), 'Lowest'),
              tile('${s.passPct}%', 'Pass ≥$kPassPercent%'),
            ],
          ),
          Semantics(
            label: 'Distribution: ${[for (var i = 0; i < 5; i++) '${kMarksBucketLabels[i]}%: ${s.buckets[i]}'].join(', ')}',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Radii.full),
              child: SizedBox(
                height: 10,
                child: Row(children: [for (var i = 0; i < 5; i++) if (s.buckets[i] > 0) Expanded(flex: s.buckets[i], child: ColoredBox(color: _bucketColors[i]))]),
              ),
            ),
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: 2,
            children: [
              for (var i = 0; i < 5; i++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: _bucketColors[i], shape: BoxShape.circle)),
                    AppText('${kMarksBucketLabels[i]}%: ${s.buckets[i]}', variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
            ],
          ),
          AppText('Average ${(s.avg / total * 100).round()}% of $total', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}

/// "New test" sheet: inserts an exam row (tutors' RLS allows their own batches) and pops with the created Exam.
/// The marks screen lists only tests dated today or earlier, so the date picker stops at today.
class NewTestSheet extends HookConsumerWidget {
  final List<Batch> batches;
  final String? initialBatch;
  final String userId;
  const NewTestSheet({super.key, required this.batches, required this.userId, this.initialBatch});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final name = useTextEditingController();
    final total = useTextEditingController(text: '100');
    final date = useState(getTodayIST());
    final batch = useState(initialBatch != null && batches.any((b) => b.id == initialBatch) ? initialBatch! : (batches.length == 1 ? batches.first.id : ''));
    final saving = useState(false);
    final nameError = useState<String?>(null);
    final totalError = useState<String?>(null);

    Future<void> create() async {
      final n = name.text.trim();
      final t = int.tryParse(total.text.trim());
      nameError.value = n.isEmpty ? 'Enter a test name' : null;
      totalError.value = t == null || t <= 0 || t > 1000 ? 'Enter total marks (1–1000)' : null;
      if (nameError.value != null || totalError.value != null) return;
      if (batch.value.isEmpty) {
        toast.error('Select a batch');
        return;
      }
      saving.value = true;
      try {
        final row = await supabase
            .from('exams')
            .insert({'name': n, 'batch_id': batch.value, 'exam_date': date.value, 'total_marks': t, 'category': 'tuition', 'created_by': userId})
            .select('*')
            .single();
        toast.success('Test created', 'Enter marks below.');
        if (context.mounted) Navigator.of(context).pop(Exam.fromJson(row));
      } catch (e) {
        toast.error(errorMessage(e, 'Could not create test'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppInput(label: 'Test name', placeholder: 'e.g. Unit Test 3 — Algebra', controller: name, error: nameError.value, textCapitalization: TextCapitalization.sentences, autofocus: true),
          AppSelect<String>(
            label: 'Batch',
            placeholder: 'Select batch',
            value: batch.value.isEmpty ? null : batch.value,
            options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} - ${b.subject}')],
            onChanged: (v) => batch.value = v,
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(child: DateField(label: 'Date', value: date.value, onChanged: (v) => date.value = v, maximumDate: DateTime.now())),
              Expanded(child: AppInput(label: 'Total marks', controller: total, keyboardType: TextInputType.number, error: totalError.value)),
            ],
          ),
          AppButton(
            title: saving.value ? 'Creating…' : 'Create test',
            onPressed: create,
            loading: saving.value,
            disabled: saving.value,
            icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
            fullWidth: true,
          ),
        ],
      ),
    );
  }
}
