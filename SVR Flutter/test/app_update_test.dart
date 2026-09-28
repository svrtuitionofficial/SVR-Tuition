import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:svr_tuition/lib/app_update.dart';

AppUpdateInfo _info({
  UpdateAvailability availability = UpdateAvailability.updateAvailable,
  int priority = 0,
  int? staleDays,
  bool immediate = true,
  bool flexible = true,
}) =>
    AppUpdateInfo(
      updateAvailability: availability,
      immediateUpdateAllowed: immediate,
      immediateAllowedPreconditions: null,
      flexibleUpdateAllowed: flexible,
      flexibleAllowedPreconditions: null,
      availableVersionCode: 42,
      installStatus: InstallStatus.unknown,
      packageName: 'com.svr.tuition',
      clientVersionStalenessDays: staleDays,
      updatePriority: priority,
    );

void main() {
  const hour = 3600 * 1000;
  final now = DateTime(2026, 9, 28, 12).millisecondsSinceEpoch;

  test('update check runs at most once per 24 h', () {
    expect(updateCheckDue(null, now), isTrue);
    expect(updateCheckDue(now - 23 * hour, now), isFalse);
    expect(updateCheckDue(now - 24 * hour, now), isTrue);
    // Clock moved backwards (manual date change): do not stay silent for days.
    expect(updateCheckDue(now + hour, now), isTrue);
  });

  test('urgent releases go immediate, the rest flexible', () {
    expect(pickUpdateFlow(_info(availability: UpdateAvailability.updateNotAvailable, priority: 5)), UpdateFlow.none);
    expect(pickUpdateFlow(_info()), UpdateFlow.flexible);
    expect(pickUpdateFlow(_info(priority: 4)), UpdateFlow.immediate);
    expect(pickUpdateFlow(_info(staleDays: 14)), UpdateFlow.immediate);
    expect(pickUpdateFlow(_info(staleDays: 13, priority: 3)), UpdateFlow.flexible);
    // Play refuses immediate: fall back to a background download rather than nothing.
    expect(pickUpdateFlow(_info(priority: 5, immediate: false)), UpdateFlow.flexible);
    expect(pickUpdateFlow(_info(flexible: false)), UpdateFlow.none);
  });
}
