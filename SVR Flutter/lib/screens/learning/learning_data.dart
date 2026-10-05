import '../../core/supabase.dart';
import '../../lib/my_batches.dart';
import '../../models/profile.dart' show UserRole;
import 'learning_logic.dart';

/// Migration every Learning screen needs (SetupNeededState).
const kLearningMigration = '20261006_learning.sql';

class BatchLite {
  final String id;
  final String name;
  final String subject;
  const BatchLite(this.id, this.name, this.subject);
  factory BatchLite.fromJson(Map<String, dynamic> j) => BatchLite('${j['id']}', '${j['name'] ?? 'Batch'}', '${j['subject'] ?? ''}');
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject};
  String get label => subject.isEmpty ? name : '$name · $subject';
}

List<BatchLite> decodeBatches(Object? j) => [for (final b in (j as List? ?? const [])) BatchLite.fromJson(Map<String, dynamic>.from(b as Map))];

/// Batches a tutor teaches (active), or every active batch for an admin.
Future<List<BatchLite>> fetchStaffBatches(String uid, UserRole? role) async {
  if (role == UserRole.admin) {
    final rows = await supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name').limit(300);
    return rows.map(BatchLite.fromJson).toList();
  }
  final links = await tutorBatchLinkRows(uid);
  final ids = [for (final l in links) '${l['batch_id']}'];
  if (ids.isEmpty) return const [];
  final rows = await supabase.from('batches').select('id, name, subject').inFilter('id', ids).eq('is_active', true).order('name');
  return rows.map(BatchLite.fromJson).toList();
}

const chapterColumns = 'id, batch_id, subject, chapter_no, title, planned_start, planned_end, covered_at, notes, sort';

Future<List<SyllabusChapter>> fetchChapters(String batchId) async {
  final rows = await supabase.from('syllabus_chapters').select(chapterColumns).eq('batch_id', batchId).order('sort').order('created_at').limit(400);
  return rows.map(SyllabusChapter.fromJson).toList();
}
