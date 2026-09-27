import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Tiny module-level store for in-flight uploads so a single global banner can show
/// "Uploading homework.pdf… 65%" without every call site wiring progress props.
class UploadJob {
  final String id;
  final String name;
  int bytesSent;
  int totalBytes;
  final int startedAt;
  final void Function()? cancel;
  UploadJob({required this.id, required this.name, required this.bytesSent, required this.totalBytes, required this.startedAt, this.cancel});
}

final _jobs = <String, UploadJob>{};
final _changes = StreamController<List<UploadJob>>.broadcast();
var _counter = 0;

void _emit() => _changes.add(_jobs.values.toList());

String startUploadJob(String name, int totalBytes, [void Function()? cancel]) {
  final id = 'u${++_counter}';
  _jobs[id] = UploadJob(id: id, name: name, bytesSent: 0, totalBytes: totalBytes, startedAt: DateTime.now().millisecondsSinceEpoch, cancel: cancel);
  _emit();
  return id;
}

void updateUploadJob(String id, int bytesSent, int totalBytes) {
  final j = _jobs[id];
  if (j == null) return;
  // 64 KB chunks → ~320 emits for a 20 MB PDF; the banner only shows whole percent, so emit on those.
  final before = _pct(j);
  j.bytesSent = bytesSent;
  j.totalBytes = totalBytes != 0 ? totalBytes : j.totalBytes;
  if (_pct(j) != before) _emit();
}

int _pct(UploadJob j) => j.totalBytes <= 0 ? 0 : (j.bytesSent * 100 ~/ j.totalBytes).clamp(0, 100);

void finishUploadJob(String id) {
  if (_jobs.remove(id) != null) _emit();
}

/// Subscribe to job list changes; fires immediately with the current list.
StreamSubscription<List<UploadJob>> subscribeUploads(void Function(List<UploadJob> jobs) fn) {
  fn(_jobs.values.toList());
  return _changes.stream.listen(fn);
}

int uploadPercent(UploadJob j) {
  if (j.totalBytes == 0) return 0;
  return ((j.bytesSent / j.totalBytes) * 100).round().clamp(0, 100);
}

class UploadProgressNotifier extends Notifier<List<UploadJob>> {
  @override
  List<UploadJob> build() {
    final sub = _changes.stream.listen((l) => state = l);
    ref.onDispose(sub.cancel);
    return _jobs.values.toList();
  }
}

/// Current upload jobs (empty when idle). `ref.watch(uploadProgressProvider)` → `List<UploadJob>`.
final uploadProgressProvider = NotifierProvider<UploadProgressNotifier, List<UploadJob>>(UploadProgressNotifier.new);
