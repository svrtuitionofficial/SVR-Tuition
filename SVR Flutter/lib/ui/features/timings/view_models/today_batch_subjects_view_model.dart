import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/supabase.dart';
import '../../../../data/repositories/portal_workflows_repository.dart';
import '../../../../domain/models/portal_workflows_models.dart';

/// ViewModel for today's batch-scoped subjects on Student & Parent portals.
class TodayBatchSubjectsViewModel extends ChangeNotifier {
  final PortalWorkflowsRepository _repository;

  TodayBatchSubjectsViewModel({PortalWorkflowsRepository? repository})
      : _repository = repository ?? const PortalWorkflowsRepository();

  List<DailyBatchPlan> _plans = const [];
  List<DailyBatchPlan> get plans => _plans;

  bool _hasError = false;
  bool get hasError => _hasError;

  String? _activeStudentId;
  RealtimeChannel? _channel;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  void start(String? studentId) {
    final target = studentId ?? supabase.auth.currentUser?.id;
    if (target == null || target.isEmpty) return;
    if (_activeStudentId == target && _channel != null) return;
    _activeStudentId = target;
    _cleanupListeners();
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(refresh());
      }
    });
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(refresh()));
    _channel = supabase
        .channel('today-batch-subjects:$target')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'tuition_timings',
          callback: (_) => unawaited(refresh()),
        )
        .subscribe();
  }

  Future<void> refresh() async {
    final target = _activeStudentId;
    if (target == null || target.isEmpty || _disposed) return;
    try {
      final rows = await _repository.getTodayBatchPlansForStudents([target]);
      if (_disposed || _activeStudentId != target) return;
      _plans = rows;
      _hasError = false;
    } catch (_) {
      if (_disposed) return;
      _hasError = true;
    }
    notifyListeners();
  }

  void _cleanupListeners() {
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    if (_channel != null) {
      unawaited(supabase.removeChannel(_channel!));
      _channel = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cleanupListeners();
    super.dispose();
  }
}
