import 'package:flutter/foundation.dart';

import '../../../../data/repositories/portal_workflows_repository.dart';
import '../../../../lib/date_utils.dart';

/// ViewModel for marking attendance across multiple selected dates or a date range.
class MultiDayAttendanceViewModel extends ChangeNotifier {
  final PortalWorkflowsRepository _repository;

  MultiDayAttendanceViewModel({PortalWorkflowsRepository? repository})
      : _repository = repository ?? const PortalWorkflowsRepository();

  final Set<String> _dates = <String>{};
  List<String> get selectedDates => _dates.toList()..sort();

  bool _skipSundays = true;
  bool get skipSundays => _skipSundays;

  bool _saving = false;
  bool get saving => _saving;

  String _progress = '';
  String get progress => _progress;

  void setSkipSundays(bool value) {
    _skipSundays = value;
    notifyListeners();
  }

  void addSingleDate(DateTime d) {
    final iso = _isoDate(d);
    if (iso.compareTo(getTodayIST()) > 0) {
      _progress = 'Future dates are not allowed.';
      notifyListeners();
      return;
    }
    if (_dates.length >= 31 && !_dates.contains(iso)) {
      _progress = 'Select at most 31 days per save.';
      notifyListeners();
      return;
    }
    _dates.add(iso);
    _progress = '';
    notifyListeners();
  }

  void addRange(DateTime start, DateTime end) {
    final today = getTodayIST();
    final added = <String>[];
    for (var d = DateTime(start.year, start.month, start.day);
        !d.isAfter(DateTime(end.year, end.month, end.day));
        d = DateTime(d.year, d.month, d.day + 1)) {
      if (_skipSundays && d.weekday == DateTime.sunday) continue;
      final iso = _isoDate(d);
      if (iso.compareTo(today) > 0) {
        _progress = 'Future dates are not allowed.';
        notifyListeners();
        return;
      }
      added.add(iso);
      if (added.length > 31) {
        _progress = 'Select at most 31 days per save.';
        notifyListeners();
        return;
      }
    }
    if (added.isEmpty) {
      _progress = 'All dates in that range were Sundays.';
      notifyListeners();
      return;
    }
    if ({..._dates, ...added}.length > 31) {
      _progress = 'Select at most 31 days per save.';
      notifyListeners();
      return;
    }
    _dates.addAll(added);
    _progress = '';
    notifyListeners();
  }

  void removeDate(String iso) {
    _dates.remove(iso);
    notifyListeners();
  }

  void clearDates() {
    _dates.clear();
    _progress = '';
    notifyListeners();
  }

  Future<bool> save({
    required String batchId,
    required List<Map<String, Object?>> entries,
  }) async {
    final selected = selectedDates;
    if (selected.isEmpty || entries.isEmpty) return false;
    if (selected.any((d) => d.compareTo(getTodayIST()) > 0)) {
      _progress = 'Future dates are not allowed.';
      notifyListeners();
      return false;
    }
    _saving = true;
    _progress = 'Saving 1/${selected.length}: ${selected.first}…';
    notifyListeners();

    final res = await _repository.saveAttendanceForDates(
      batchId: batchId,
      dates: selected,
      entries: entries,
      onProgress: (date, i, total) {
        _progress = 'Saving ${i + 1}/$total: $date…';
        notifyListeners();
      },
    );

    _saving = false;
    _dates
      ..clear()
      ..addAll(res.failed);
    _progress = res.failed.isEmpty
        ? 'All ${res.saved.length} selected day${res.saved.length == 1 ? '' : 's'} saved.'
        : '${res.saved.length} saved; ${res.failed.length} failed. Failed dates remain selected for retry.';
    notifyListeners();
    return res.saved.isNotEmpty;
  }

  static String _isoDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
