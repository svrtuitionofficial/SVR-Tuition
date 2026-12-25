import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/components/work_done/privacy_field_toggles.dart';
import 'package:svr_tuition/lib/work_done.dart';

void main() {
  for (final size in const [Size(320, 568), Size(360, 780), Size(800, 1280)]) {
    testWidgets('PrivacyFieldToggles renders without overflow at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: PrivacyFieldToggles(
                  privacy: const WorkDonePrivacyFlags(showToStudent: true),
                  preview: 'Science • 5:00 PM – 6:00 PM • Optics • p. 45-52',
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Show to Student & Parent'), findsOneWidget);
      expect(find.text('Subject'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
