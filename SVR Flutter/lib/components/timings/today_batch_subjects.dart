import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../theme/theme.dart';
import '../../ui/features/timings/view_models/today_batch_subjects_view_model.dart';
import '../../ui/ui.dart';

class TodayBatchSubjects extends ConsumerStatefulWidget {
  final String? studentId;
  const TodayBatchSubjects({super.key, this.studentId});

  @override
  ConsumerState<TodayBatchSubjects> createState() => _TodayBatchSubjectsState();
}

class _TodayBatchSubjectsState extends ConsumerState<TodayBatchSubjects> {
  late final TodayBatchSubjectsViewModel _vm = TodayBatchSubjectsViewModel();

  @override
  void initState() {
    super.initState();
    _vm.start(widget.studentId);
  }

  @override
  void didUpdateWidget(covariant TodayBatchSubjects oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.studentId != widget.studentId) {
      _vm.start(widget.studentId);
    }
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);

    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        if (!_vm.hasError && _vm.plans.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              if (_vm.hasError)
                AppText(
                  'Could not refresh today’s subjects.',
                  variant: TextVariant.small,
                  color: isDark ? Palette.amber[300] : Palette.amber[700],
                ),
              for (final p in _vm.plans)
                AppCard(
                  padding: const EdgeInsets.all(Spacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      AppText(p.batchName, variant: TextVariant.label, color: c.foreground),
                      if (p.isHoliday)
                        AppText('Holiday: ${p.holidayReason ?? 'No class'}', variant: TextVariant.small, color: Palette.rose[600])
                      else ...[
                        if (p.morningActive)
                          AppText(
                            'Morning · ${p.morningStartTime ?? ''}–${p.morningEndTime ?? ''}: ${p.morningSubject ?? 'Subject not set'}${p.morningNotes == null || p.morningNotes!.isEmpty ? '' : ' · ${p.morningNotes}'}',
                            variant: TextVariant.small,
                          ),
                        if (p.eveningActive)
                          AppText(
                            'Evening · ${p.eveningStartTime ?? ''}–${p.eveningEndTime ?? ''}: ${p.eveningSubject ?? 'Subject not set'}${p.eveningNotes == null || p.eveningNotes!.isEmpty ? '' : ' · ${p.eveningNotes}'}',
                            variant: TextVariant.small,
                          ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
