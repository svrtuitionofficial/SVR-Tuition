import 'package:intl/intl.dart';

import '../../../models/models.dart';

/// RN `Paper = TestPaper & { batch?: Batch; submission?: TestSubmission | null }`.
class Paper {
  final TestPaper paper;
  final Batch? batch;
  final TestSubmission? submission;
  const Paper({required this.paper, this.batch, this.submission});

  String get id => paper.id;
  String get title => paper.title;
  String? get description => paper.description;
  String? get batchId => paper.batchId;
  String get fileUrl => paper.fileUrl;
  String get testDate => paper.testDate;
  bool get isTuition => paper.testType == TestPaperType.tuition;
  bool get isPending => !isTuition && submission == null;

  Map<String, dynamic> toJson() => {'paper': paper.toJson(), 'batch': batch?.toJson(), 'submission': submission?.toJson()};
  factory Paper.fromJson(Map<String, dynamic> j) => Paper(
        paper: TestPaper.fromJson(Map<String, dynamic>.from(j['paper'] as Map)),
        batch: j['batch'] == null ? null : Batch.fromJson(Map<String, dynamic>.from(j['batch'] as Map)),
        submission: j['submission'] == null ? null : TestSubmission.fromJson(Map<String, dynamic>.from(j['submission'] as Map)),
      );
}

final _fmtDay = DateFormat('MMM d, y');
final _fmtWeekday = DateFormat('EEE');

/// Section header label for a `test_date` group key.
String dateHeader(String key) {
  if (key == 'unscheduled') return 'Unscheduled Tests';
  final d = DateTime.tryParse(key);
  if (d == null) return key;
  final now = DateTime.now();
  final y = now.subtract(const Duration(days: 1));
  bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  final f = _fmtDay.format(d);
  if (same(d, now)) return 'Today • $f';
  if (same(d, y)) return 'Yesterday • $f';
  return '${_fmtWeekday.format(d)} • $f';
}
