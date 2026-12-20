import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/lib/device_profile.dart';
import 'package:svr_tuition/ui/skeleton.dart';

void main() {
  for (final level in PerfLevel.values) {
    testWidgets('attendance skeleton uses at most one ticker on $level', (tester) async {
      final budget = PerfBudget.forLevel(level, reduceMotion: false, refreshRate: 120);
      Widget screen(bool reduce) => ProviderScope(
        overrides: [perfProvider.overrideWithValue(budget)],
        child: MediaQuery(
          data: MediaQueryData(disableAnimations: reduce),
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(child: SkeletonAttendance()),
          ),
        ),
      );
      await tester.pumpWidget(screen(false));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(Skeleton), findsNWidgets(29));
      expect(tester.binding.transientCallbackCount, budget.decorativeMotion ? 1 : 0);
      await tester.pumpWidget(screen(true));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
      expect(tester.binding.transientCallbackCount, 0);
    });
  }
}
