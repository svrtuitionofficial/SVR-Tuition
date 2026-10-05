import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_debounced.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/approvals.dart' show ApprovalType, approvalGate;
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart';
import '../../../lib/device_profile.dart' show perfProvider;
import '../../../lib/haptics.dart';
import '../../../lib/monitoring.dart';
import '../../../lib/pool.dart';
import '../../../lib/share.dart';
import '../../../lib/tuition_dues.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../people/person_profile_screen.dart';
import '../people/student_profile_screen.dart';
import '../search_screen.dart' show SearchKind, ilikeTerm, profileSearchOr;
import 'check_row.dart';
import 'paged_select.dart';

final _phoneRe = RegExp(r'^\+?[0-9]{10,15}$');
final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
final _dobRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

typedef _Form = Map<String, String>;
const _Form _empty = {'full_name': '', 'email': '', 'password': '', 'phone': '', 'father_name': '', 'father_phone': '', 'mother_name': '', 'mother_phone': '', 'address': '', 'date_of_birth': ''};

typedef _Copy = ({
  String title,
  String subtitle,
  String add,
  String loading,
  String all,
  String empty,
  String addTitle,
  String editTitle,
  String addDesc,
  String editDesc,
  String noun,
  String fetchFail,
});

const _copy = <UserRole, _Copy>{
  UserRole.student: (
    title: 'Students',
    subtitle: 'Manage student accounts and enrollments',
    add: 'Add Student',
    loading: 'Loading students...',
    all: 'All Students',
    empty: 'No students found',
    addTitle: 'Add New Student',
    editTitle: 'Edit Student',
    addDesc: 'Create a new student account',
    editDesc: 'Update student information',
    noun: 'Student',
    fetchFail: 'Failed to fetch students',
  ),
  UserRole.tutor: (
    title: 'Tutors',
    subtitle: 'Manage tutor accounts and assignments',
    add: 'Add Tutor',
    loading: 'Loading tutors...',
    all: 'All Tutors',
    empty: 'No tutors found',
    addTitle: 'Add New Tutor',
    editTitle: 'Edit Tutor',
    addDesc: 'Create a new tutor account',
    editDesc: 'Update tutor information',
    noun: 'Tutor',
    fetchFail: 'Failed to fetch tutors',
  ),
  UserRole.parent: (
    title: 'Parents',
    subtitle: 'Manage parent accounts and guardian links',
    add: 'Add Parent',
    loading: 'Loading parents...',
    all: 'All Parents',
    empty: 'No parents found',
    addTitle: 'Add New Parent',
    editTitle: 'Edit Parent',
    addDesc: 'Create a new parent account',
    editDesc: 'Update parent information',
    noun: 'Parent',
    fetchFail: 'Failed to fetch parents',
  ),
};

({Map<String, String> errors, List<String> summary}) _validate(_Form form, bool editing, UserRole role) {
  final errors = <String, String>{};
  final summary = <String>[];
  String f(String k) => form[k] ?? '';
  if (f('full_name').trim().isEmpty) {
    errors['full_name'] = 'Full name is required';
    summary.add('Full name is required');
  }
  if (!editing) {
    if (f('email').trim().isEmpty) {
      errors['email'] = 'Email is required';
      summary.add('Email is required');
    } else if (!_emailRe.hasMatch(f('email').trim())) {
      errors['email'] = 'Enter a valid email address (name@example.com)';
      summary.add('Email address is invalid');
    }
    if (f('password').isEmpty) {
      errors['password'] = 'Password is required';
      summary.add('Password is required');
    } else if (f('password').length < 6) {
      errors['password'] = 'Password must be at least 6 characters';
      summary.add('Password must be at least 6 characters');
    }
  }
  if (f('phone').trim().isNotEmpty && !_phoneRe.hasMatch(f('phone').trim())) {
    errors['phone'] = 'Enter a valid ${role.name} mobile number (10-15 digits)';
    summary.add('${_copy[role]!.noun} mobile number is invalid');
  }
  if (role == UserRole.student) {
    if (f('father_phone').trim().isNotEmpty && !_phoneRe.hasMatch(f('father_phone').trim())) {
      errors['father_phone'] = "Enter a valid father's mobile number (10-15 digits)";
      summary.add("Father's mobile number is invalid");
    }
    if (f('mother_phone').trim().isNotEmpty && !_phoneRe.hasMatch(f('mother_phone').trim())) {
      errors['mother_phone'] = "Enter a valid mother's mobile number (10-15 digits)";
      summary.add("Mother's mobile number is invalid");
    }
    final dob = f('date_of_birth').trim();
    if (dob.isNotEmpty) {
      if (!_dobRe.hasMatch(dob)) {
        errors['date_of_birth'] = 'Enter a valid date of birth';
        summary.add('Date of birth is invalid');
      } else if (dob.compareTo(getTodayIST()) > 0) {
        errors['date_of_birth'] = 'Date of birth cannot be in the future';
        summary.add('Date of birth is invalid');
      }
    }
    if (f('address').trim().isNotEmpty && f('address').trim().length < 10) {
      errors['address'] = 'Address must be at least 10 characters';
      summary.add('Address must be at least 10 characters');
    }
  }
  return (errors: errors, summary: summary);
}

// ---- Paging + selection math (pure; covered by test/admin_user_paging_test.dart) ----

/// Rows per server page (web `USERS_PAGE_SIZE`).
const kUsersPageSize = 25;

/// Distance (px) from the end of the list at which the next page is requested.
const _loadAhead = 600.0;

/// Most `family:` targets one /api/notifications/send call accepts (route MAX_TARGETS).
const _maxNotifyTargets = 500;

/// One response of GET /api/admin/users. [paged] is false when the server ignored `?page` (a deploy older
/// than server-side paging) and sent every user: the screen then filters on device and never pages.
class UsersPage {
  final List<Profile> rows;
  final int count;
  final bool paged;
  const UsersPage(this.rows, this.count, this.paged);

  factory UsersPage.fromResponse(Map<String, dynamic> res) {
    final rows = ((res['data'] as List?) ?? const []).map((e) => Profile.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    final count = res['count'];
    return count is num ? UsersPage(rows, count.toInt(), true) : UsersPage(rows, rows.length, false);
  }

  static UsersPage fromJson(Object? j) => UsersPage.fromResponse(Map<String, dynamic>.from(j as Map));
  Map<String, dynamic> toJson() => {'data': [for (final p in rows) p.toJson()], if (paged) 'count': count};
}

/// Pages after the first (the first page lives in the stale-while-revalidate cache).
class MorePages {
  final List<Profile> rows;
  /// Pages appended so far; the next request is page `pages + 1`.
  final int pages;
  /// Raw rows received (before de-duplication), for [hasMoreUsers].
  final int fetched;
  final int lastLength;
  const MorePages({this.rows = const [], this.pages = 0, this.fetched = 0, this.lastLength = 0});

  MorePages append(List<Profile> page) => MorePages(rows: [...rows, ...page], pages: pages + 1, fetched: fetched + page.length, lastLength: page.length);
}

/// First page + later pages, de-duplicated by id (first occurrence wins: a row that shifted down a page
/// because someone was added at the top is not shown twice).
List<Profile> mergeUserPages(List<Profile> first, List<Profile> more) {
  if (more.isEmpty) return first;
  final seen = <String>{};
  return [for (final p in [...first, ...more]) if (seen.add(p.id)) p];
}

/// Another page exists when the server pages, the last page came back full and fewer rows than [count] arrived.
bool hasMoreUsers({required bool paged, required int fetched, required int count, required int lastPageLength, int pageSize = kUsersPageSize}) =>
    paged && lastPageLength >= pageSize && fetched < count;

/// [hasMoreUsers] for the first page + [more].
bool hasMoreAfter(UsersPage first, MorePages more) =>
    hasMoreUsers(paged: first.paged, fetched: first.rows.length + more.fetched, count: first.count, lastPageLength: more.pages == 0 ? first.rows.length : more.lastLength);

/// Device-side search for the unpaged fallback: same columns as the server's `profileSearchOr`.
List<Profile> filterUsersLocal(List<Profile> users, String query, UserRole role) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return users;
  bool has(String? v) => v != null && v.toLowerCase().contains(q);
  return users.where((u) => has(u.fullName) || has(u.email) || has(u.phone) || (role == UserRole.student && (has(u.fatherName) || has(u.fatherPhone) || has(u.motherName) || has(u.motherPhone)))).toList();
}

Profile withActive(Profile u, bool active) => u.isActive == active ? u : Profile.fromJson({...u.raw, ...u.toJson(), 'is_active': active});

/// Edited rows (patched in place after a save, so an edit does not throw away the pages loaded so far) and
/// deleted ones dropped. Same list instance when nothing changes.
List<Profile> applyRowPatches(List<Profile> users, Map<String, Profile> patches, Set<String> removed) {
  if (patches.isEmpty && removed.isEmpty) return users;
  return [for (final u in users) if (!removed.contains(u.id)) patches[u.id] ?? u];
}

/// [u] with the fields an edit sent (the PATCH body minus `id`).
Profile patchedProfile(Profile u, Map<String, Object?> body) => Profile.fromJson({...u.raw, ...u.toJson(), ...body, 'id': u.id});

/// Students (of [students]) who owe tuition this year by the same rule as Payments / the student's own Fees tab
/// ([computeStudentDues] over their payment rows, newest first).
List<Profile> studentsWithDues(List<Profile> students, List<Map<String, dynamic>> payments, int year) {
  final byStudent = <String, List<Map<String, dynamic>>>{};
  for (final p in payments) {
    (byStudent[p['student_id'] as String? ?? ''] ??= []).add(p);
  }
  return [for (final s in students) if (computeStudentDues(s.createdAt, byStudent[s.id] ?? const [], year).totalDuePaise > 0) s];
}

/// Optimistic status writes laid over server rows (same list instance when nothing changes).
List<Profile> applyActiveOverrides(List<Profile> users, Map<String, bool> overrides) {
  if (overrides.isEmpty) return users;
  return [for (final u in users) withActive(u, overrides[u.id] ?? u.isActive)];
}

Map<String, Profile> toggleSelected(Map<String, Profile> selected, Profile u) => selected.containsKey(u.id) ? ({...selected}..remove(u.id)) : {...selected, u.id: u};
Map<String, Profile> selectAllLoaded(Map<String, Profile> selected, List<Profile> loaded) => {...selected, for (final u in loaded) u.id: u};
bool allLoadedSelected(Map<String, Profile> selected, List<Profile> loaded) => loaded.isNotEmpty && loaded.every((u) => selected.containsKey(u.id));

List<Profile> needsActiveChange(Iterable<Profile> users, bool active) => users.where((u) => u.isActive != active).toList();
String bulkSummary(int ok, int failed) => failed == 0 ? 'Updated $ok' : 'Updated $ok, failed $failed';
List<List<T>> chunked<T>(List<T> items, int size) => [for (var i = 0; i < items.length; i += size) items.sublist(i, min(i + size, items.length))];

/// Target-batch enrollments to reactivate (row ids) and students needing a new row, from the target's
/// existing enrollments of [studentIds] (same split as batch_enrollments_screen's bulk move).
({List<String> reactivate, List<String> insert, int alreadyActive}) planBatchMove(List<String> studentIds, List<Map<String, dynamic>> existingInTarget) {
  final byStudent = {for (final r in existingInTarget) r['student_id'] as String: r};
  final reactivate = <String>[], insert = <String>[];
  var alreadyActive = 0;
  for (final id in studentIds.toSet()) {
    final ex = byStudent[id];
    if (ex == null) {
      insert.add(id);
    } else if (ex['is_active'] == true) {
      alreadyActive++;
    } else {
      reactivate.add(ex['id'] as String);
    }
  }
  return (reactivate: reactivate, insert: insert, alreadyActive: alreadyActive);
}

/// `new Date(v).toLocaleDateString('en-IN')`, as in the full CSV export.
String _joined(String? v) {
  final d = v == null || v.isEmpty ? null : DateTime.tryParse(v)?.toLocal();
  return d == null ? '' : DateFormat('d/M/y').format(d);
}

/// CSV of a selection: the columns of the full students/tutors export minus the batch join.
String selectionCsv(List<Profile> users) => toCsv(
      ['Name', 'Email', 'Phone', 'Active', 'Joined Date'],
      [for (final u in users) [u.fullName ?? '', u.email, u.phone ?? '', u.isActive ? 'Yes' : 'No', _joined(u.createdAt)]],
    );

// ---- I/O ----

Future<UsersPage> _fetchUsersPage(UserRole role, String query, int page, String fail) async {
  final qs = Uri(queryParameters: {'role': role.name, 'q': query, 'page': '$page', 'pageSize': '$kUsersPageSize'}).query;
  final res = await api<Map<String, dynamic>>('/api/admin/users?$qs');
  if (res['error'] != null) throw Exception(res['error'].toString().isNotEmpty ? res['error'].toString() : fail);
  return UsersPage.fromResponse(res);
}

Future<void> patchUserActive(String id, bool active) => api<Object?>('/api/admin/users', method: 'PATCH', body: {'id': id, 'is_active': active});

/// Columns [studentsWithDues] reads.
const _duesColumns = 'student_id, amount, status, description, notes, month, year, waived_by, waived_at, proof_url, transaction_id, created_at';

/// Payment rows of [ids], newest first, 200 ids per request.
Future<List<Map<String, dynamic>>> _paymentsOf(List<String> ids) async {
  final rows = <Map<String, dynamic>>[];
  for (final part in chunked(ids, 200)) {
    rows.addAll(await selectAll((f, t) => supabase.from('payments').select(_duesColumns).inFilter('student_id', part).order('created_at', ascending: false).order('id').range(f, t)));
  }
  return rows;
}

/// Every [role] profile matching [query] with the server list's own filter (`profileSearchOr`), for
/// "Select all matching". Only the columns the bulk actions read.
Future<List<Profile>> _allMatching(UserRole role, String query) {
  final term = ilikeTerm(query);
  final kind = switch (role) {
    UserRole.student => SearchKind.students,
    UserRole.tutor => SearchKind.tutors,
    _ => SearchKind.parents,
  };
  return selectAll((f, t) {
    var q = supabase.from('profiles').select('id, email, full_name, role, is_active, phone, father_name, father_phone, mother_name, mother_phone, created_at').eq('role', role.name);
    if (term.isNotEmpty) q = q.or(profileSearchOr(kind, term));
    return q.order('created_at', ascending: false).order('id').range(f, t);
  }).then((rows) => rows.map(Profile.fromJson).toList());
}

/// Opens the add / edit sheet. [onSaved] gets the updated row after an edit, null after a create.
Future<void> showUserForm(BuildContext context, {required UserRole role, Profile? editing, required Future<void> Function(Profile? updated) onSaved}) {
  final copy = _copy[role]!;
  return showAppSheet<void>(
    context,
    title: editing != null ? copy.editTitle : copy.addTitle,
    subtitle: editing != null ? copy.editDesc : copy.addDesc,
    scroll: false,
    builder: (_) => _UserFormSheet(role: role, editing: editing, onSaved: onSaved),
  );
}

Future<void> showResetPassword(BuildContext context, Profile u) => showAppSheet<void>(
      context,
      title: 'Reset Password',
      subtitle: 'Set a new password for ${u.displayName}',
      scroll: false,
      builder: (_) => _ResetPasswordSheet(user: u),
    );

class _BatchFull implements Exception {
  const _BatchFull();
}

/// Moves [studentIds] into [targetId]: reactivate/insert the target enrollment first, then end every other
/// active enrollment of those students. Any failure undoes what was written, so nobody ends up in no batch
/// or in two. Same table writes and columns as batch_enrollments_screen.dart.
Future<({int moved, int alreadyActive})> _moveStudentsToBatch(List<String> studentIds, String targetId) async {
  final existing = <Map<String, dynamic>>[];
  final sources = <String>[];
  for (final part in chunked(studentIds, 200)) {
    final res = await Future.wait<List<Map<String, dynamic>>>([
      supabase.from('enrollments').select('id, student_id, is_active').eq('batch_id', targetId).inFilter('student_id', part),
      supabase.from('enrollments').select('id').inFilter('student_id', part).eq('is_active', true).neq('batch_id', targetId),
    ]);
    existing.addAll(res[0]);
    sources.addAll(res[1].map((r) => r['id'] as String));
  }
  final plan = planBatchMove(studentIds, existing);
  final cap = await Future.wait<Object?>([
    supabase.from('enrollments').count().eq('batch_id', targetId).eq('is_active', true),
    supabase.from('batches').select('capacity').eq('id', targetId).maybeSingle(),
  ]);
  final capacity = ((cap[1] as Map?)?['capacity'] as num?)?.toInt();
  if (capacity != null && (cap[0] as int) + plan.reactivate.length + plan.insert.length > capacity) throw const _BatchFull();

  final now = DateTime.now().toUtc().toIso8601String();
  final reactivated = <String>[], inserted = <String>[], ended = <String>[];
  try {
    for (final part in chunked(plan.reactivate, 200)) {
      await supabase.from('enrollments').update({'is_active': true, 'enrolled_at': now}).inFilter('id', part);
      reactivated.addAll(part);
    }
    for (final part in chunked(plan.insert, 200)) {
      final rows = await supabase.from('enrollments').insert([for (final s in part) {'student_id': s, 'batch_id': targetId, 'is_active': true}]).select('id');
      inserted.addAll(rows.map((r) => r['id'] as String));
    }
    for (final part in chunked(sources, 200)) {
      await supabase.from('enrollments').update({'is_active': false}).inFilter('id', part);
      ended.addAll(part);
    }
  } catch (_) {
    try {
      for (final part in chunked(ended, 200)) {
        await supabase.from('enrollments').update({'is_active': true}).inFilter('id', part);
      }
      for (final part in chunked([...reactivated, ...inserted], 200)) {
        await supabase.from('enrollments').update({'is_active': false}).inFilter('id', part);
      }
    } catch (e2, st2) {
      captureException(e2, stack: st2);
    }
    rethrow;
  }
  return (moved: plan.reactivate.length + plan.insert.length, alreadyActive: plan.alreadyActive);
}

String? _routeQuery(BuildContext context) {
  try {
    return GoRouterState.of(context).uri.queryParameters['q'];
  } catch (_) {
    return null; // not under a GoRouter (tests / previews)
  }
}

/// Shared implementation of /admin/students, /admin/tutors and /admin/parents: server-side search + paging
/// (25 a page, next page as the list nears its end) with long-press bulk selection.
class UserManager extends HookConsumerWidget {
  final UserRole role;
  const UserManager({super.key, required this.role});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final perf = ref.watch(perfProvider);
    final toast = ref.read(toastProvider);
    final layout = useLayout();
    final copy = _copy[role]!;
    final noun = role.name;

    // ?q= (global search "See all") seeds the box; a later navigation with another q replaces it.
    final routeQ = _routeQuery(context);
    final searchCtl = useTextEditingController(text: routeQ ?? '');
    useEffect(() {
      if (routeQ != null && routeQ != searchCtl.text) searchCtl.text = routeQ;
      return null;
    }, [routeQ]);
    // The field owns keystrokes; the server is asked only after the 300 ms typing pause.
    final query = useDebouncedText(searchCtl).trim();

    final first = useAsyncData<UsersPage>(
      () => _fetchUsersPage(role, query, 0, copy.fetchFail),
      cacheKey: 'admin-${noun}s:$query',
      keys: [query],
      decode: UsersPage.fromJson,
      encode: (p) => p.toJson(),
    );

    final more = useState(const MorePages());
    final loadingMore = useState(false);
    final moreError = useState(false);
    // Bumped on every reset: a page that lands after a new search or a pull-to-refresh is dropped.
    final gen = useRef(0);
    final overrides = useState<Map<String, bool>>(const {});
    final patches = useState<Map<String, Profile>>(const {});
    final removed = useState<Set<String>>(const {});
    final selectingAll = useState(false);
    final selecting = useState(false);
    final selected = useState<Map<String, Profile>>(const {});
    final togglingId = useState<String?>(null);
    final busy = useState<String?>(null);
    final scroll = useScrollController();

    void resetPages() {
      gen.value++;
      more.value = const MorePages();
      loadingMore.value = false;
      moreError.value = false;
    }

    // New search: back to page one.
    useEffect(() {
      resetPages();
      return null;
    }, [query]);

    final page0 = first.data;
    final paged = page0?.paged ?? true;
    final loaded = useMemoized(() {
      if (page0 == null) return const <Profile>[];
      final rows = page0.paged ? mergeUserPages(page0.rows, more.value.rows) : filterUsersLocal(page0.rows, query, role);
      return applyActiveOverrides(applyRowPatches(rows, patches.value, removed.value), overrides.value);
    }, [page0, more.value, overrides.value, patches.value, removed.value, query]);
    final total = page0 == null ? 0 : paged ? max(0, page0.count - removed.value.length) : loaded.length;
    final hasMore = page0 != null && hasMoreAfter(page0, more.value);

    /// Next page. After a failure only an explicit [retry] (the button) asks again: the scroll listener fires on
    /// every frame, and offline that was a request per frame.
    Future<void> loadMore({bool retry = false}) async {
      if (!hasMore || loadingMore.value || (moreError.value && !retry)) return;
      final g = gen.value;
      loadingMore.value = true;
      moreError.value = false;
      try {
        final p = await _fetchUsersPage(role, query, more.value.pages + 1, copy.fetchFail);
        if (!context.mounted || g != gen.value) return;
        more.value = more.value.append(p.rows);
      } catch (_) {
        if (context.mounted && g == gen.value) moreError.value = true;
      } finally {
        if (context.mounted && g == gen.value) loadingMore.value = false;
      }
    }

    final loadMoreRef = useRef(loadMore);
    loadMoreRef.value = loadMore;

    // A short first page (tablet, landscape) never scrolls, so also check after each layout.
    useEffect(() {
      if (!hasMore || loadingMore.value || moreError.value) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && scroll.hasClients && scroll.position.extentAfter < _loadAhead) loadMoreRef.value();
      });
      return null;
    }, [loaded.length, hasMore, loadingMore.value, moreError.value]);

    Future<void> reload() async {
      resetPages();
      await first.refresh();
      if (context.mounted) {
        overrides.value = const {};
        patches.value = const {};
        removed.value = const {};
      }
    }

    /// An edit lands on its row in place; a create needs the server's order, so it reloads.
    Future<void> onSaved(Profile? updated) async {
      if (updated == null) return reload();
      if (!context.mounted) return;
      patches.value = {...patches.value, updated.id: updated};
      overrides.value = {...overrides.value}..remove(updated.id);
      if (selected.value.containsKey(updated.id)) selected.value = {...selected.value, updated.id: updated};
    }

    void exitSelection() {
      if (!context.mounted) return;
      selecting.value = false;
      selected.value = const {};
    }

    Future<void> openForm(Profile? editing) => showUserForm(context, role: role, editing: editing, onSaved: onSaved);

    void openProfile(Profile u) {
      haptics.lightClick();
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => role == UserRole.student
              ? StudentProfileScreen(user: u, onChanged: (p) => onSaved(p))
              : PersonProfileScreen(user: u, onChanged: (p) => onSaved(p)),
        ),
      );
    }

    Future<void> toggleActive(Profile u) async {
      // Deactivating force-signs the user out on their next foreground; not a toggle to hit by accident next to Edit.
      if (u.isActive &&
          !(await confirm(
            context,
            'Deactivate ${u.displayName}? They will be signed out and cannot log in until reactivated.',
            title: 'Deactivate account',
            confirmLabel: 'Deactivate',
            destructive: true,
          ))) {
        return;
      }
      if (!context.mounted) return;
      final next = !u.isActive;
      togglingId.value = u.id;
      overrides.value = {...overrides.value, u.id: next};
      try {
        await patchUserActive(u.id, next);
        haptics.lightClick();
        toast.success('${copy.noun} ${next ? 'activated' : 'deactivated'}', next ? '${u.displayName} can sign in again' : '${u.displayName} is signed out and cannot log in');
      } catch (e) {
        if (context.mounted) overrides.value = {...overrides.value, u.id: u.isActive};
        toast.error(errorMessage(e, 'Failed to update status'));
      } finally {
        if (context.mounted) togglingId.value = null;
      }
    }

    Future<void> openReset(Profile u) => showResetPassword(context, u);

    Future<void> openDelete(Profile u) => showDialog<void>(
      context: context,
      barrierColor: c.overlay,
      builder: (_) => _DeleteDialog(
        user: u,
        onDeleted: () async {
          if (!context.mounted) return;
          selected.value = {...selected.value}..remove(u.id);
          removed.value = {...removed.value, u.id};
        },
      ),
    );

    // ---- Bulk actions ----

    Future<void> bulkSetActive(bool active) async {
      final targets = needsActiveChange(applyActiveOverrides(selected.value.values.toList(), overrides.value), active);
      if (targets.isEmpty) {
        toast.info('Nothing to update', 'Every selected $noun is already ${active ? 'active' : 'inactive'}');
        return;
      }
      if (!active &&
          !(await confirm(
            context,
            'Deactivate ${targets.length} $noun account(s)? They will be signed out and cannot log in until reactivated.',
            title: 'Deactivate accounts',
            confirmLabel: 'Deactivate',
            destructive: true,
          ))) {
        return;
      }
      if (!context.mounted) return;
      busy.value = active ? 'activate' : 'deactivate';
      overrides.value = {...overrides.value, for (final u in targets) u.id: active};
      final results = await runPool(targets, 4, (u, _) => patchUserActive(u.id, active));
      if (!context.mounted) return;
      final failed = [for (var i = 0; i < targets.length; i++) if (results[i] is Rejected) targets[i]];
      busy.value = null;
      if (failed.isEmpty) {
        haptics.successPattern();
        toast.success(bulkSummary(targets.length, 0));
        exitSelection();
      } else {
        // Roll back only the rows that failed and keep them selected for a retry.
        overrides.value = {...overrides.value, for (final u in failed) u.id: u.isActive};
        selected.value = {for (final u in failed) u.id: u};
        haptics.errorPattern();
        toast.error(bulkSummary(targets.length - failed.length, failed.length));
      }
    }

    Future<void> exportSelection() async {
      final users = applyActiveOverrides(selected.value.values.toList(), overrides.value);
      busy.value = 'export';
      try {
        if (await shareTextFile(selectionCsv(users), '${noun}s_selection_${getTodayIST()}.csv', 'text/csv')) {
          toast.success('Exported ${users.length} $noun(s)');
        }
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to export'));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> sendFeeReminder() async {
      final picked = selected.value.values.toList();
      busy.value = 'remind';
      // Only students who actually owe: a reminder to a family that has paid is the fastest way to lose trust.
      List<Profile> owing;
      try {
        owing = studentsWithDues(picked, await _paymentsOf([for (final s in picked) s.id]), DateTime.now().year);
      } catch (e) {
        if (context.mounted) busy.value = null;
        toast.error('Could not check fee dues', errorMessage(e, 'Try again in a moment.'));
        return;
      }
      if (!context.mounted) return;
      busy.value = null;
      final skipped = picked.length - owing.length;
      if (owing.isEmpty) {
        toast.info('No reminder needed', 'None of the ${picked.length} selected student(s) has fee dues this year.');
        return;
      }
      if (!await confirm(
        context,
        'Send a fee reminder to ${owing.length} student(s) with dues?${skipped > 0 ? ' $skipped selected student(s) have no dues and will be skipped.' : ''} Linked parents who accept notifications get it too.',
        title: 'Send fee reminder',
        confirmLabel: 'Send to ${owing.length}',
      )) {
        return;
      }
      if (!context.mounted) return;
      final ids = [for (final s in owing) s.id];
      busy.value = 'remind';
      var reached = 0;
      try {
        for (final part in chunked(ids, _maxNotifyTargets)) {
          final res = await api<Map<String, dynamic>?>('/api/notifications/send', method: 'POST', body: {
            'title': 'Fee reminder',
            'message': 'This is a gentle reminder to clear your pending tuition fee. Please ignore if already paid.',
            'recipients': [for (final id in part) 'family:$id'],
            'type': 'payment',
            'link': '/student/payments',
          });
          reached += (res?['recipientCount'] as num?)?.toInt() ?? 0;
        }
        haptics.successPattern();
        toast.success('Fee reminder sent to ${ids.length} student(s)', '$reached recipient(s) notified${skipped > 0 ? ' · $skipped without dues skipped' : ''}');
        exitSelection();
      } catch (e) {
        haptics.errorPattern();
        toast.error(errorMessage(e, 'Failed to send fee reminder'), reached > 0 ? '$reached recipient(s) were notified before the failure' : null);
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> moveToBatch() async {
      final ids = selected.value.keys.toList();
      final target = await showAppSheet<({String id, String name})>(context, title: 'Move to batch', subtitle: 'Pick the batch for ${ids.length} student(s)', builder: (_) => const _BatchPickerSheet());
      if (target == null || !context.mounted) return;
      if (!await confirm(context, 'Move ${ids.length} student(s) to ${target.name}? Their other active batch enrollments will end.', title: 'Move to batch', confirmLabel: 'Move')) return;
      if (!context.mounted) return;
      busy.value = 'move';
      try {
        final r = await _moveStudentsToBatch(ids, target.id);
        haptics.successPattern();
        toast.success('Moved ${r.moved} student(s) to ${target.name}', r.alreadyActive > 0 ? '${r.alreadyActive} already active in ${target.name}' : null);
        exitSelection();
        // Batch membership is not on these rows; nothing to patch.
      } on _BatchFull {
        haptics.errorPattern();
        toast.error('Target batch does not have enough capacity for this move');
      } catch (e, st) {
        captureException(e, stack: st);
        haptics.errorPattern();
        toast.error(errorMessage(e, 'Failed to move selected students'));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    /// Every row matching the current search, not just the pages loaded so far.
    Future<void> selectAllMatching() async {
      selectingAll.value = true;
      try {
        final all = paged ? await _allMatching(role, query) : loaded;
        if (!context.mounted) return;
        selected.value = {for (final u in applyActiveOverrides(applyRowPatches(all, patches.value, removed.value), overrides.value)) u.id: u};
        haptics.selection();
        toast.info('Selected all ${selected.value.length} ${noun}s', query.isEmpty ? null : 'Matching "$query"');
      } catch (e) {
        toast.error('Could not select all', errorMessage(e, 'Try again in a moment.'));
      } finally {
        if (context.mounted) selectingAll.value = false;
      }
    }

    void onSelect(Profile u) {
      haptics.selection();
      selected.value = toggleSelected(selected.value, u);
    }

    void onLongPress(Profile u) {
      if (selecting.value) {
        onSelect(u);
        return;
      }
      haptics.mediumClick();
      selecting.value = true;
      selected.value = {u.id: u};
    }

    final actions = <SelectionAction>[
      (id: 'activate', label: 'Activate', icon: LucideIcons.userCheck, destructive: false, onPressed: () => bulkSetActive(true)),
      (id: 'deactivate', label: 'Deactivate', icon: LucideIcons.userX, destructive: true, onPressed: () => bulkSetActive(false)),
      (id: 'export', label: 'Export CSV', icon: LucideIcons.download, destructive: false, onPressed: exportSelection),
      if (role == UserRole.student) ...[
        (id: 'remind', label: 'Send fee reminder', icon: LucideIcons.bellRing, destructive: false, onPressed: sendFeeReminder),
        (id: 'move', label: 'Move to batch', icon: LucideIcons.arrowRightLeft, destructive: false, onPressed: moveToBatch),
      ],
    ];

    final cols = layout.isWide ? 2 : 1;
    Widget rowAt(int i) {
      final u = loaded[i];
      return UserRow(
        key: ValueKey(u.id),
        user: u,
        role: role,
        isLast: false,
        toggling: togglingId.value == u.id,
        selecting: selecting.value,
        selected: selected.value.containsKey(u.id),
        onSelect: () => onSelect(u),
        onOpen: () => openProfile(u),
        onLongPress: () => onLongPress(u),
        onEdit: () => openForm(u),
        onReset: () => openReset(u),
        onToggle: () => toggleActive(u),
        onDelete: role == UserRole.student ? () => openDelete(u) : null,
      );
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(copy.title, variant: TextVariant.title, maxLines: 1),
                  AppText(copy.subtitle, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                ],
              ),
            ),
            AppIconButton(
              label: selecting.value ? 'Exit selection' : 'Select ${noun}s',
              size: 44,
              onPressed: () {
                haptics.selection();
                if (selecting.value) {
                  exitSelection();
                } else {
                  selecting.value = true;
                }
              },
              icon: Icon(selecting.value ? LucideIcons.x : LucideIcons.listChecks, size: 18, color: c.foreground),
            ),
            AppButton(
              title: copy.add,
              size: ButtonSize.sm,
              onPressed: () => openForm(null),
              icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
            ),
          ],
        ),
        AppInput(
          placeholder: 'Search by name or email...',
          controller: searchCtl,
          left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
        ),
        if (page0 != null)
          AppText('${copy.all} ($total)', variant: TextVariant.heading, maxLines: 1, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
      ],
    );

    final List<Widget> body;
    if (page0 == null && first.error == null) {
      body = const [SliverToBoxAdapter(child: SkeletonList(count: 6))];
    } else if (page0 == null) {
      body = [SliverToBoxAdapter(child: ErrorState(error: first.error, onRetry: first.refetch))];
    } else if (loaded.isEmpty) {
      body = [
        SliverToBoxAdapter(
          child: query.isNotEmpty
              ? EmptyState(title: copy.empty, description: 'Nothing matches "$query"', action: searchCtl.clear, actionLabel: 'Clear search')
              : EmptyState(title: copy.empty, action: () => openForm(null), actionLabel: copy.add),
        ),
      ];
    } else {
      body = [
        SliverList.builder(
          addAutomaticKeepAlives: false,
          itemCount: (loaded.length + cols - 1) ~/ cols,
          itemBuilder: (_, r) => cols == 1
              ? rowAt(r)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.sm,
                  children: [Expanded(child: rowAt(r * 2)), Expanded(child: r * 2 + 1 < loaded.length ? rowAt(r * 2 + 1) : const SizedBox.shrink())],
                ),
        ),
        if (loadingMore.value)
          const SliverToBoxAdapter(child: SkeletonList(count: 2))
        else if (moreError.value)
          SliverToBoxAdapter(
            child: Center(child: AppButton(title: 'Retry loading more', variant: ButtonVariant.outline, onPressed: () => loadMore(retry: true))),
          ),
      ];
    }

    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final maxWidth = layout.isWide ? 1200.0 : layout.contentMaxWidth ?? double.infinity;
    final list = LayoutBuilder(
      builder: (context, box) {
        final side = max(layout.gutter, (box.maxWidth - maxWidth) / 2);
        return RefreshIndicator(
          onRefresh: reload,
          color: c.primary,
          backgroundColor: c.card,
          child: NotificationListener<ScrollUpdateNotification>(
            onNotification: (n) {
              if (n.metrics.extentAfter < _loadAhead) loadMore();
              return false;
            },
            child: CustomScrollView(
              controller: scroll,
              scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, Spacing.lg, side, Spacing.md),
                  sliver: SliverToBoxAdapter(child: header),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, 0, side, Spacing.xxl + (selecting.value ? 0 : safeBottom)),
                  sliver: SliverMainAxisGroup(slivers: body),
                ),
              ],
            ),
          ),
        );
      },
    );

    return PopScope(
      canPop: !selecting.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) exitSelection();
      },
      child: ColoredBox(
        color: c.background,
        child: Column(
          children: [
            Expanded(child: list),
            if (selecting.value)
              UserSelectionBar(
                count: selected.value.length,
                allSelected: allLoadedSelected(selected.value, loaded),
                onToggleAll: () {
                  haptics.selection();
                  selected.value = allLoadedSelected(selected.value, loaded) ? const {} : selectAllLoaded(selected.value, loaded);
                },
                onClose: exitSelection,
                actions: actions,
                busy: busy.value,
                total: total,
                selectingAll: selectingAll.value,
                onSelectAllMatching: selected.value.length < total ? selectAllMatching : null,
              ),
          ],
        ),
      ),
    );
  }
}

/// A bulk action in [UserSelectionBar].
typedef SelectionAction = ({String id, String label, IconData icon, bool destructive, VoidCallback onPressed});

/// Sticky bar under a people list in selection mode: count, select-all-loaded and the bulk actions
/// (one horizontally scrolling line, so it fits a 320 dp phone at 1.6x text and a 280 dp-tall landscape body).
class UserSelectionBar extends ConsumerWidget {
  final int count;
  final bool allSelected;
  final VoidCallback onToggleAll;
  final VoidCallback onClose;
  final List<SelectionAction> actions;
  /// Id of the action in flight; every action is disabled meanwhile.
  final String? busy;
  /// Rows matching the search on the server (all pages); with [onSelectAllMatching] offers "Select all N".
  final int? total;
  final VoidCallback? onSelectAllMatching;
  final bool selectingAll;
  const UserSelectionBar({
    super.key,
    required this.count,
    required this.allSelected,
    required this.onToggleAll,
    required this.onClose,
    required this.actions,
    this.busy,
    this.total,
    this.onSelectAllMatching,
    this.selectingAll = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return DecoratedBox(
      decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: Spacing.xs),
          child: Row(
            spacing: Spacing.xs,
            children: [
              AppIconButton(label: 'Exit selection', size: 44, onPressed: onClose, icon: Icon(LucideIcons.x, size: 20, color: c.foreground)),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 110),
                child: Semantics(
                  liveRegion: true,
                  child: AppText('$count selected', variant: TextVariant.label, maxLines: 1, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: Spacing.xs,
                    children: [
                      AppButton(title: allSelected ? 'Clear' : 'Select all loaded', variant: ButtonVariant.ghost, disabled: busy != null || selectingAll, onPressed: onToggleAll),
                      if (onSelectAllMatching != null && total != null)
                        AppButton(
                          title: 'Select all $total',
                          variant: ButtonVariant.secondary,
                          icon: Icon(LucideIcons.listChecks, size: 16, color: c.secondaryForeground),
                          loading: selectingAll,
                          disabled: busy != null,
                          onPressed: onSelectAllMatching,
                        ),
                      for (final a in actions)
                        AppButton(
                          title: a.label,
                          variant: a.destructive ? ButtonVariant.destructive : ButtonVariant.outline,
                          icon: Icon(a.icon, size: 16, color: a.destructive ? Palette.white : c.foreground),
                          loading: busy == a.id,
                          disabled: busy != null || count == 0 || selectingAll,
                          onPressed: a.onPressed,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Active batches to move a selection into.
class _BatchPickerSheet extends HookConsumerWidget {
  const _BatchPickerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = useAsyncData<List<Map<String, dynamic>>>(() => supabase.from('batches').select('id, name').eq('is_active', true).order('name', ascending: true));
    final batches = data.data;
    if (batches == null) {
      return data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList(count: 3, lines: 1);
    }
    if (batches.isEmpty) return const EmptyState(title: 'No active batches');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final b in batches)
          ListRow(
            title: (b['name'] as String?) ?? 'Batch',
            onTap: () => Navigator.of(context).pop((id: b['id'] as String, name: (b['name'] as String?) ?? 'Batch')),
          ),
      ],
    );
  }
}

/// One student / tutor / parent in the list. Its own widget (and repaint layer) so a toggle on one row does
/// not re-lay out every other row. In selection mode a tap toggles it and the action buttons step aside.
class UserRow extends ConsumerWidget {
  final Profile user;
  final UserRole role;
  /// Last row of its column: no bottom gap.
  final bool isLast;
  final bool toggling;
  final VoidCallback onEdit;
  final VoidCallback onReset;
  final VoidCallback onToggle;
  final VoidCallback? onDelete;
  final bool selecting;
  final bool selected;
  final VoidCallback? onSelect;
  /// Tap outside selection mode: open the person's profile.
  final VoidCallback? onOpen;
  final VoidCallback? onLongPress;
  const UserRow({
    super.key,
    required this.user,
    required this.role,
    required this.isLast,
    required this.toggling,
    required this.onEdit,
    required this.onReset,
    required this.onToggle,
    this.onDelete,
    this.selecting = false,
    this.selected = false,
    this.onSelect,
    this.onOpen,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final u = user;
    final on = selecting && selected;
    final phone = (u.phone?.isNotEmpty ?? false) ? u.phone! : null;
    final guardian = role == UserRole.student ? [u.fatherPhone, u.motherPhone].where((p) => p?.isNotEmpty ?? false).firstOrNull : null;
    return RepaintBoundary(
      child: Semantics(
        checked: selecting ? selected : null,
        button: !selecting && onOpen != null,
        hint: !selecting && onOpen != null ? 'Opens profile' : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: selecting ? onSelect : onOpen,
          onLongPress: onLongPress,
          child: Container(
            margin: EdgeInsets.only(bottom: isLast ? 0 : Spacing.sm),
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: on ? c.secondary : c.card,
              borderRadius: BorderRadius.circular(Radii.lg),
              border: Border.all(color: on ? c.primary : c.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.md,
                  children: [
                    if (selecting) Padding(padding: const EdgeInsets.only(top: 2), child: CheckMark(checked: selected)),
                    Avatar(name: u.fullName, email: u.email, url: u.avatarUrl, size: 44),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          AppText((u.fullName?.isNotEmpty ?? false) ? u.fullName! : '-', variant: TextVariant.subheading, maxLines: 1),
                          AppText(u.email, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                          Row(
                            spacing: 4,
                            children: [
                              Icon(LucideIcons.phone, size: 12, color: c.mutedForeground),
                              Flexible(child: AppText(phone ?? (guardian != null ? 'Parent $guardian' : 'No phone'), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    AppBadge(label: u.isActive ? 'Active' : 'Inactive', tone: u.isActive ? BadgeTone.success : BadgeTone.destructive),
                  ],
                ),
                if (!selecting)
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: Spacing.xs,
                    runSpacing: Spacing.xs,
                    children: [
                      if (onOpen != null)
                        AppIconButton(
                          label: 'Open ${role.name} profile',
                          size: 44,
                          onPressed: onOpen,
                          icon: Icon(LucideIcons.idCard, size: 18, color: c.primary),
                        ),
                      AppIconButton(
                        label: 'Edit ${role.name}',
                        size: 44,
                        onPressed: onEdit,
                        icon: Icon(LucideIcons.pencil, size: 18, color: c.foreground),
                      ),
                      AppIconButton(
                        label: 'Reset password',
                        size: 44,
                        onPressed: onReset,
                        icon: Icon(LucideIcons.key, size: 18, color: Palette.amber[500]),
                      ),
                      AppIconButton(
                        label: u.isActive ? 'Deactivate ${role.name}' : 'Activate ${role.name}',
                        size: 44,
                        onPressed: toggling ? null : onToggle,
                        icon: u.isActive ? Icon(LucideIcons.userX, size: 18, color: Palette.red[500]) : Icon(LucideIcons.userCheck, size: 18, color: Palette.green[500]),
                      ),
                      if (onDelete != null)
                        AppIconButton(
                          label: 'Delete student',
                          size: 44,
                          onPressed: onDelete,
                          icon: Icon(LucideIcons.trash2, size: 18, color: Palette.red[600]),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialog A: Add / Edit. Owns its form state so the sheet re-renders independently of the list.
class _UserFormSheet extends HookConsumerWidget {
  final UserRole role;
  final Profile? editing;
  final Future<void> Function(Profile? updated) onSaved;
  const _UserFormSheet({required this.role, required this.editing, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final copy = _copy[role]!;
    final u = editing;
    final form = useState<_Form>(
      u == null
          ? _empty
          : {
              'full_name': u.fullName ?? '',
              'email': u.email,
              'password': '',
              'phone': u.phone ?? '',
              'father_name': u.fatherName ?? '',
              'father_phone': u.fatherPhone ?? '',
              'mother_name': u.motherName ?? '',
              'mother_phone': u.motherPhone ?? '',
              'address': u.address ?? '',
              'date_of_birth': u.dateOfBirth ?? '',
            },
    );
    final errors = useState<Map<String, String>>(const {});
    final summary = useState<List<String>>(const []);
    final saving = useState(false);

    void Function(String) set(String k) => (v) {
      form.value = {...form.value, k: v};
      errors.value = {...errors.value}..remove(k);
    };
    String f(String k) => form.value[k] ?? '';

    Future<void> submit() async {
      final v = _validate(form.value, editing != null, role);
      errors.value = v.errors;
      summary.value = v.summary;
      if (v.summary.isNotEmpty) return;
      saving.value = true;
      try {
        String t(String k) => f(k).trim();
        if (editing != null) {
          final body = role == UserRole.student
              ? {
                  'id': editing!.id,
                  'full_name': t('full_name'),
                  'phone': t('phone'),
                  'father_name': t('father_name'),
                  'father_phone': t('father_phone'),
                  'mother_name': t('mother_name'),
                  'mother_phone': t('mother_phone'),
                  'address': t('address'),
                  'date_of_birth': t('date_of_birth'),
                }
              : {'id': editing!.id, 'full_name': t('full_name'), 'phone': t('phone')};
          await api<Object?>('/api/admin/users', method: 'PATCH', body: body);
          toast.success('${copy.noun} updated', '${t('full_name')}\'s details were saved');
          if (context.mounted) Navigator.of(context).pop();
          await onSaved(patchedProfile(editing!, body));
          return;
        } else {
          final body = role == UserRole.student
              ? {
                  'email': t('email'),
                  'password': f('password'),
                  'full_name': t('full_name'),
                  'phone': t('phone'),
                  'father_name': t('father_name'),
                  'father_phone': t('father_phone'),
                  'mother_name': t('mother_name'),
                  'mother_phone': t('mother_phone'),
                  'address': t('address'),
                  'date_of_birth': t('date_of_birth'),
                  'role': role.name,
                }
              : {'email': t('email'), 'password': f('password'), 'full_name': t('full_name'), 'phone': t('phone'), 'role': role.name};
          await api<Object?>('/api/admin/users', method: 'POST', body: body);
          toast.success('${copy.noun} created', '${t('full_name')} can sign in with ${t('email')}');
        }
        if (context.mounted) Navigator.of(context).pop();
        await onSaved(null);
      } catch (e) {
        toast.error('Failed to save ${role.name}', errorMessage(e, 'Unknown error'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  if (summary.value.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(Spacing.md),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : Palette.red[50],
                        border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : Palette.red[100]!),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          const AppText('Please fix the following errors:', variant: TextVariant.label, tone: TextTone.destructive),
                          for (final s in summary.value) AppText('• $s', variant: TextVariant.small, tone: TextTone.destructive),
                        ],
                      ),
                    ),
                  AppInput(label: 'Full Name', required: true, value: f('full_name'), onChanged: set('full_name'), error: errors.value['full_name'], textCapitalization: TextCapitalization.words),
                  AppInput(
                    label: 'Email',
                    required: editing == null,
                    value: f('email'),
                    onChanged: set('email'),
                    error: errors.value['email'],
                    enabled: editing == null,
                    keyboardType: TextInputType.emailAddress,
                  ),
                  if (editing == null)
                    AppInput(label: 'Password', required: true, value: f('password'), onChanged: set('password'), error: errors.value['password'], hint: 'Minimum 6 characters', obscure: true),
                  AppInput(label: 'Phone', value: f('phone'), onChanged: set('phone'), error: errors.value['phone'], hint: 'Optional contact number', keyboardType: TextInputType.phone),
                  if (role == UserRole.student) ...[
                    AppInput(label: "Father's Name", value: f('father_name'), onChanged: set('father_name'), textCapitalization: TextCapitalization.words),
                    AppInput(label: "Father's Phone", value: f('father_phone'), onChanged: set('father_phone'), error: errors.value['father_phone'], keyboardType: TextInputType.phone),
                    AppInput(label: "Mother's Name", value: f('mother_name'), onChanged: set('mother_name'), textCapitalization: TextCapitalization.words),
                    AppInput(label: "Mother's Phone", value: f('mother_phone'), onChanged: set('mother_phone'), error: errors.value['mother_phone'], keyboardType: TextInputType.phone),
                    DateField(label: 'Date of Birth', value: f('date_of_birth'), onChanged: set('date_of_birth'), error: errors.value['date_of_birth'], maximumDate: DateTime.now()),
                    AppInput(label: 'Address', value: f('address'), onChanged: set('address'), error: errors.value['address'], multiline: true),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
                ),
                Expanded(
                  child: AppButton(
                    title: saving.value
                        ? 'Saving...'
                        : editing != null
                        ? 'Update'
                        : 'Create',
                    onPressed: submit,
                    loading: saving.value,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialog B: Reset password.
class _ResetPasswordSheet extends HookConsumerWidget {
  final Profile user;
  const _ResetPasswordSheet({required this.user});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final newPassword = useState('');
    final resetting = useState(false);

    Future<void> resetPassword() async {
      if (newPassword.value.length < 6) {
        toast.error('Password must be at least 6 characters');
        return;
      }
      resetting.value = true;
      try {
        await api<Object?>('/api/admin/users/reset-password', method: 'POST', body: {'userId': user.id, 'newPassword': newPassword.value});
        toast.success('Password reset', 'Share the new password with ${user.displayName}');
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Failed to reset password', errorMessage(e, 'Unknown error'));
      } finally {
        if (context.mounted) resetting.value = false;
      }
    }

    return PopScope(
      canPop: !resetting.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppInput(
            label: 'New Password',
            required: true,
            value: newPassword.value,
            onChanged: (v) => newPassword.value = v,
            hint: 'Minimum 6 characters',
            placeholder: 'Min. 6 characters',
            obscure: true,
            autofocus: true,
            onSubmitted: resetPassword,
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: resetting.value),
                ),
                Expanded(
                  child: AppButton(title: resetting.value ? 'Resetting...' : 'Update Password', onPressed: resetPassword, loading: resetting.value, color: Palette.amber[600]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialog C: Delete (students only).
class _DeleteDialog extends HookConsumerWidget {
  final Profile user;
  final Future<void> Function() onDeleted;
  const _DeleteDialog({required this.user, required this.onDeleted});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final deleting = useState(false);

    Future<void> remove() async {
      // Owner controls: a sub-admin's delete may need the owner's approval first (Admin › Approvals).
      final allowed = await approvalGate(context, ref, type: ApprovalType.deleteStudent, summary: 'Delete student ${user.displayName}', payload: {'student_id': user.id, 'student_name': user.displayName});
      if (!allowed) {
        if (context.mounted) Navigator.of(context).pop();
        return;
      }
      if (!context.mounted) return;
      deleting.value = true;
      try {
        await api<Object?>('/api/admin/users?id=${Uri.encodeComponent(user.id)}', method: 'DELETE');
        toast.success('Student deleted', '${user.displayName} and their records were removed');
        if (context.mounted) Navigator.of(context).pop();
        await onDeleted();
      } catch (e) {
        toast.error('Failed to delete student', errorMessage(e, 'Unknown error'));
      } finally {
        if (context.mounted) deleting.value = false;
      }

    }

    return PopScope(
      canPop: !deleting.value,
      child: ConfirmDialog(
        title: 'Confirm Deletion',
        message: 'Are you sure you want to permanently delete ${user.displayName}? This action cannot be undone.',
        confirmLabel: deleting.value ? 'Deleting...' : 'Delete Permanently',
        destructive: true,
        loading: deleting.value,
        onConfirm: remove,
        onCancel: () => Navigator.of(context).pop(),
        child: const Padding(
          padding: EdgeInsets.only(top: Spacing.md),
          child: AppText('All data associated with this student, including their authentication account, will be permanently removed.', variant: TextVariant.small, tone: TextTone.muted),
        ),
      ),
    );
  }
}
