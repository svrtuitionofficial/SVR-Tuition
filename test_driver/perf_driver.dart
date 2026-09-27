import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

/// `flutter drive --profile --driver=test_driver/perf_driver.dart --target=integration_test/notifications_scroll_perf_test.dart`
/// writes build/notifications_scroll.timeline_summary.json (frame build/raster times, missed frames).
Future<void> main() => integrationDriver(
      responseDataCallback: (data) async {
        final timeline = data?['notifications_scroll'];
        if (timeline is! Map<String, dynamic>) return;
        final summary = driver.TimelineSummary.summarize(driver.Timeline.fromJson(timeline));
        await summary.writeTimelineToFile('notifications_scroll', pretty: true, includeSummary: true);
      },
    );
