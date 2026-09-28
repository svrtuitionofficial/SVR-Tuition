import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../auth/auth_provider.dart';
import '../../../core/storage.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../models/profile.dart';

String _selectionKey(String uid) => 'svr:parent:selected-student:$uid';

/// Web loadStudents(): parent_student → profiles (cache offline:parent-students:${uid}).
Future<List<Profile>> fetchLinkedStudents(String uid) async {
  // One round trip: the children's profiles embedded on the link rows (every parent screen waits on this).
  try {
    final rows = await supabase.from('parent_student').select('student:profiles!student_id(*)').eq('parent_id', uid);
    return [
      for (final r in rows)
        if (r['student'] is Map) Profile.fromJson(Map<String, dynamic>.from(r['student'] as Map)),
    ];
  } on PostgrestException {
    // Embed refused (relationship/RLS differences on an older schema): the original two-step read below.
  }
  final links = await supabase.from('parent_student').select('student_id').eq('parent_id', uid);
  final ids = links.map((l) => l['student_id'] as String).toList();
  if (ids.isEmpty) return [];
  final data = await supabase.from('profiles').select('*').inFilter('id', ids);
  return data.map(Profile.fromJson).toList();
}

class LinkedStudents {
  final String uid;
  final List<Profile> students;
  final Profile? selected;
  final String? selectedId;
  final void Function(String id) select;
  final bool loading;
  final bool refreshing;
  final Object? error;
  final Future<void> Function() refresh;
  final Future<void> Function() refetch;
  const LinkedStudents({
    required this.uid,
    required this.students,
    required this.selected,
    required this.selectedId,
    required this.select,
    required this.loading,
    required this.refreshing,
    required this.error,
    required this.refresh,
    required this.refetch,
  });
}

/// Linked children + the persisted "currently viewed child" shared by every parent screen.
LinkedStudents useLinkedStudents(WidgetRef ref) {
  final uid = ref.watch(profileProvider.select((p) => p!.id));
  final q = useAsyncData<List<Profile>>(
    () => fetchLinkedStudents(uid),
    cacheKey: 'parent-students:$uid',
    keys: [uid],
    encode: (v) => v.map((p) => p.toJson()).toList(),
    decode: (j) => (j as List).map((e) => Profile.fromJson((e as Map).cast<String, dynamic>())).toList(),
  );
  // Restored synchronously (Storage.init() is awaited before runApp): an async restore let `selectedId`
  // default to the first child for a frame, so every cold start fetched child A and then re-fetched child B.
  final picked = useState<String?>(Storage.getJSONSync<String?>(_selectionKey(uid), null));

  useEffect(() {
    picked.value = Storage.getJSONSync<String?>(_selectionKey(uid), null);
    return null;
  }, [uid]);

  final students = q.data ?? const <Profile>[];
  final selectedId = students.any((s) => s.id == picked.value) ? picked.value : (students.isNotEmpty ? students[0].id : null);
  Profile? selected;
  for (final s in students) {
    if (s.id == selectedId) selected = s;
  }
  final select = useCallback((String id) {
    picked.value = id;
    Storage.setJSON(_selectionKey(uid), id);
  }, [uid]);

  return LinkedStudents(
    uid: uid,
    students: students,
    selected: selected,
    selectedId: selectedId,
    select: select,
    loading: q.loading,
    refreshing: q.refreshing,
    error: q.error,
    refresh: q.refresh,
    refetch: q.refetch,
  );
}
