import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../auth/auth_provider.dart';
import '../../components/announcements/announce_sheet.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../lib/csv_export.dart' show fetchAllPages;
import '../../lib/date_utils.dart' show getISTDateParts, getStartOfMonthIST, monthNames;
import '../../lib/device_tier.dart' show listCacheExtent;
import '../../lib/isolates.dart';
import '../../lib/my_batches.dart';
import '../../lib/payment_status.dart';
import '../../lib/whatsapp.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'attendance_register_screen.dart' show routeQueryParam;

typedef _Row = Map<String, dynamic>;

/// This month's fee for one student: approved, submitted and waiting for approval, or nothing yet.
enum FeeState { paid, awaiting, due }

class TutorStudent {
  final String id;
  final String? fullName;
  final String email;

  /// The student's own number and the first parent number on file (father, then mother).
  final String? phone, parentPhone;
  final String? avatarUrl;
  final List<String> batchIds;

  /// Classes marked / attended (present or late) this month; null when attendance could not be read.
  final int? marked, attended;

  /// Null when payments could not be read.
  final FeeState? fee;
  const TutorStudent({
    required this.id,
    this.fullName,
    required this.email,
    this.phone,
    this.parentPhone,
    this.avatarUrl,
    this.batchIds = const [],
    this.marked,
    this.attended,
    this.fee,
  });

  String get displayName => (fullName ?? '').trim().isNotEmpty ? fullName!.trim() : email;

  /// Attendance rate this month; null before the first marked class.
  int? get percent => marked == null || marked == 0 ? null : ((attended ?? 0) / marked! * 100).round();

  /// Number a family is reached on: a parent first, the student's own otherwise.
  String? get familyPhone => parentPhone ?? phone;

  Map<String, dynamic> toJson() => {
    'id': id,
    'full_name': fullName,
    'email': email,
    'phone': phone,
    'parent_phone': parentPhone,
    'avatar_url': avatarUrl,
    'batch_ids': batchIds,
    'marked': marked,
    'attended': attended,
    'fee': fee?.name,
  };

  factory TutorStudent.fromJson(Map<String, dynamic> j) => TutorStudent(
    id: (j['id'] ?? '').toString(),
    fullName: j['full_name'] as String?,
    email: (j['email'] ?? '').toString(),
    phone: j['phone'] as String?,
    parentPhone: j['parent_phone'] as String?,
    avatarUrl: j['avatar_url'] as String?,
    batchIds: [for (final b in (j['batch_ids'] as List? ?? const [])) b.toString()],
    marked: (j['marked'] as num?)?.toInt(),
    attended: (j['attended'] as num?)?.toInt(),
    fee: FeeState.values.where((f) => f.name == j['fee']).firstOrNull,
  );
}

class TutorStudentsData {
  /// Batch id → name, in display order.
  final Map<String, String> batches;
  final List<TutorStudent> students;
  const TutorStudentsData({this.batches = const {}, this.students = const []});

  Map<String, dynamic> toJson() => {
    'batches': [
      for (final b in batches.entries) [b.key, b.value],
    ],
    'students': [for (final s in students) s.toJson()],
  };

  factory TutorStudentsData.fromJson(Map<String, dynamic> j) => TutorStudentsData(
    batches: {for (final b in (j['batches'] as List? ?? const []).whereType<List>()) '${b[0]}': '${b[1]}'},
    students: [for (final s in (j['students'] as List? ?? const []).whereType<Map>()) TutorStudent.fromJson(Map<String, dynamic>.from(s))],
  );
}

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

/// Joins the roster with this month's marks and fees. [attendance] / [payments] are null when that read failed:
/// the rows then carry no rate / fee state instead of a wrong one.
List<TutorStudent> foldTutorStudents({
  required List<Map<String, dynamic>> profiles,
  required List<Map<String, dynamic>> enrollments,
  List<Map<String, dynamic>>? attendance,
  List<Map<String, dynamic>>? payments,
}) {
  final batchesOf = <String, List<String>>{};
  for (final e in enrollments) {
    final list = batchesOf[(e['student_id'] ?? '').toString()] ??= [];
    final b = (e['batch_id'] ?? '').toString();
    if (b.isNotEmpty && !list.contains(b)) list.add(b);
  }
  final marks = <String, List<int>>{}; // id → [marked, attended]
  for (final a in attendance ?? const <_Row>[]) {
    final m = marks[(a['student_id'] ?? '').toString()] ??= [0, 0];
    m[0]++;
    if (a['status'] == 'present' || a['status'] == 'late') m[1]++;
  }
  final fees = <String, FeeState>{};
  for (final p in payments ?? const <_Row>[]) {
    final id = (p['student_id'] ?? '').toString();
    if (isPaidLikePaymentStatus(p['status'])) {
      fees[id] = FeeState.paid;
    } else if (fees[id] != FeeState.paid && isPendingPaymentStatus(p['status']) && (_str(p['proof_url']) != null || _str(p['transaction_id']) != null)) {
      fees[id] = FeeState.awaiting;
    }
  }
  return [
    for (final p in profiles)
      () {
        final id = (p['id'] ?? '').toString();
        return TutorStudent(
          id: id,
          fullName: _str(p['full_name']),
          email: (p['email'] ?? '').toString(),
          phone: _str(p['phone']),
          parentPhone: _str(p['father_phone']) ?? _str(p['mother_phone']),
          avatarUrl: _str(p['avatar_url']),
          batchIds: batchesOf[id] ?? const [],
          marked: attendance == null ? null : (marks[id]?[0] ?? 0),
          attended: attendance == null ? null : (marks[id]?[1] ?? 0),
          fee: payments == null ? null : (fees[id] ?? FeeState.due),
        );
      }(),
  ]..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
}

enum StudentFilter { everyone, feeDue, lowAttendance }

/// Attendance under this rate counts as low (the app's colour bands use the same line).
const lowAttendancePercent = 75;

/// Name, email or phone match (digits only for numbers, so "98765 43210" finds "+91 9876543210"), one batch, one flag.
List<TutorStudent> filterTutorStudents(List<TutorStudent> all, {String query = '', String? batchId, StudentFilter filter = StudentFilter.everyone}) {
  final q = query.trim().toLowerCase();
  final digits = q.replaceAll(RegExp(r'\D'), '');
  bool phoneHit(String? p) => digits.length >= 3 && p != null && p.replaceAll(RegExp(r'\D'), '').contains(digits);
  return [
    for (final s in all)
      if ((batchId == null || s.batchIds.contains(batchId)) &&
          (q.isEmpty || s.displayName.toLowerCase().contains(q) || s.email.toLowerCase().contains(q) || phoneHit(s.phone) || phoneHit(s.parentPhone)) &&
          switch (filter) {
            StudentFilter.everyone => true,
            StudentFilter.feeDue => s.fee == FeeState.due,
            StudentFilter.lowAttendance => s.percent != null && s.percent! < lowAttendancePercent,
          })
        s,
  ];
}

// Own scope on purpose: the closure sent to the isolate must capture plain data only.
Future<List<TutorStudent>> _fold(List<_Row> profiles, List<_Row> enrollments, List<_Row>? attendance, List<_Row>? payments) => runHeavy(
  () => foldTutorStudents(profiles: profiles, enrollments: enrollments, attendance: attendance, payments: payments),
  size: (attendance?.length ?? 0) * 48 + profiles.length * 200,
);

Future<T?> _optional<T>(Future<T> f) => f.then<T?>((v) => v, onError: (Object _) => null);

List<List<String>> _chunks(List<String> ids) => [for (var i = 0; i < ids.length; i += 200) ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200)];

Future<TutorStudentsData> loadTutorStudents(String uid) async {
  final ids = (await tutorBatchLinkRows(uid)).map((l) => (l['batch_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
  if (ids.isEmpty) return const TutorStudentsData();
  final now = getISTDateParts(DateTime.now());
  final (batches, enrollments) = await (
    supabase.from('batches').select('id, name').inFilter('id', ids).eq('is_active', true).order('name'),
    fetchAllPages(
      cap: 5000,
      (from, to) => supabase
          .from('enrollments')
          .select('batch_id, student_id')
          .inFilter('batch_id', ids)
          .eq('is_active', true)
          .order('student_id')
          .order('batch_id')
          .range(from, to),
    ),
  ).wait;
  final names = {for (final b in batches) (b['id'] ?? '').toString(): (b['name'] ?? '').toString()};
  final enrolled = [
    for (final e in enrollments)
      if (names.containsKey(e['batch_id'])) e,
  ];
  final studentIds = {for (final e in enrolled) (e['student_id'] ?? '').toString()}.where((id) => id.isNotEmpty).toList();
  if (studentIds.isEmpty) return TutorStudentsData(batches: names);
  final active = names.keys.toList();
  final (profiles, attendance, payments) = await (
    Future.wait([
      for (final c in _chunks(studentIds))
        supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone, avatar_url').inFilter('id', c).eq('is_active', true),
    ]),
    // Marks and fees decorate the rows; the directory still opens when either cannot be read.
    _optional(
      fetchAllPages(
        cap: 20000,
        (from, to) =>
            supabase.from('attendance').select('student_id, status').inFilter('batch_id', active).gte('date', getStartOfMonthIST()).order('id').range(from, to),
      ),
    ),
    _optional(
      Future.wait([
        for (final c in _chunks(studentIds))
          supabase
              .from('payments')
              .select('student_id, status, proof_url, transaction_id')
              .inFilter('student_id', c)
              .eq('month', now.month)
              .eq('year', now.year)
              .limit(1000),
      ]),
    ),
  ).wait;
  return TutorStudentsData(
    batches: names,
    students: await _fold([for (final c in profiles) ...c], enrolled, attendance, payments == null ? null : [for (final c in payments) ...c]),
  );
}

/// My Students: everyone across this tutor's active batches. Route '/tutor/students' ([batchId] preselects a batch).
class TutorStudentsScreen extends HookConsumerWidget {
  final String? batchId;
  const TutorStudentsScreen({super.key, this.batchId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final layout = useLayout();
    final wanted = batchId ?? routeQueryParam(context, 'batchId');
    final batch = useState<String?>(wanted);
    final flag = useState(StudentFilter.everyone);
    final search = useTextEditingController();
    final query = useDebouncedText(search, 250);
    useEffect(() {
      if (wanted != null) batch.value = wanted;
      return null;
    }, [wanted]);

    final q = useAsyncData<TutorStudentsData>(
      () => loadTutorStudents(uid),
      cacheKey: 'tutor-students:v1:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: (j) => TutorStudentsData.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final data = q.data;
    final all = data?.students ?? const <TutorStudent>[];
    final batches = data?.batches ?? const <String, String>{};
    // A batch from the link that this tutor no longer teaches shows everyone instead of an empty list.
    final batchKey = batches.containsKey(batch.value) ? batch.value : null;
    final shown = useMemoized(() => filterTutorStudents(all, query: query, batchId: batchKey, filter: flag.value), [all, query, batchKey, flag.value]);
    final month = monthNames[getISTDateParts(DateTime.now()).month - 1];

    String batchLabel(TutorStudent s) => s.batchIds.map((b) => batches[b]).whereType<String>().join(', ');

    Future<void> call(String? number) async {
      final digits = (number ?? '').replaceAll(RegExp(r'[^0-9+]'), '');
      var ok = false;
      try {
        ok = digits.isNotEmpty && await launchUrl(Uri(scheme: 'tel', path: digits));
      } catch (_) {}
      if (!ok) toast.error('Could not start the call', digits.isEmpty ? 'No phone number on this profile' : 'Dial $digits from your phone');
    }

    void openProfile(TutorStudent s) => context.push('/tutor/students/${s.id}');

    void actions(TutorStudent s) => showAppSheet<void>(
      context,
      title: s.displayName,
      subtitle: batchLabel(s),
      builder: (ctx) {
        Widget item(String title, IconData icon, VoidCallback run, {String? subtitle, Color? color}) => ListRow(
          title: title,
          subtitle: subtitle,
          left: Icon(icon, size: 20, color: color ?? c.foreground),
          chevron: false,
          onTap: () {
            Navigator.of(ctx).pop();
            run();
          },
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            item('Open profile', LucideIcons.user, () => openProfile(s)),
            item(
              'Quick summary',
              LucideIcons.chartColumn,
              () => showStudentQuickSheet(
                context,
                student: QuickStudent(id: s.id, fullName: s.fullName, email: s.email),
                onChat: (x) => context.push(Uri(path: '/tutor/chat/${x.id}', queryParameters: {'name': s.displayName, 'email': s.email}).toString()),
                onRecordFee: (x) => context.push(Uri(path: '/tutor/fees', queryParameters: {'studentId': x.id}).toString()),
              ),
              subtitle: 'Attendance, marks and fees',
            ),
            if (s.parentPhone != null) item('Call parent', LucideIcons.phone, () => call(s.parentPhone), subtitle: s.parentPhone),
            if (s.phone != null) item('Call student', LucideIcons.phone, () => call(s.phone), subtitle: s.phone),
            if (toWhatsAppNumber(s.familyPhone) != null)
              item('WhatsApp parent', LucideIcons.messageCircle, () async {
                if (!await openWhatsApp(s.familyPhone, "Hi, this is ${s.displayName}'s tutor from SVR Tuition.")) toast.error('Could not open WhatsApp');
              }, color: Palette.green[600]),
            item(
              'Message in app',
              LucideIcons.messageSquare,
              () => context.push(Uri(path: '/tutor/chat/${s.id}', queryParameters: {'name': s.displayName, 'email': s.email}).toString()),
            ),
            item(
              'Notify family',
              LucideIcons.bellRing,
              () => showAnnounceSheet(context, recipients: ['family:${s.id}'], audienceLabel: "${s.displayName}'s family"),
              subtitle: 'Student and linked parents',
            ),
            if (s.batchIds.isNotEmpty)
              item(
                'Open attendance',
                LucideIcons.clipboardCheck,
                () => context.push(Uri(path: '/tutor/attendance', queryParameters: {'batchId': batchKey ?? s.batchIds.first}).toString()),
              ),
            item('Record fee', LucideIcons.indianRupee, () => context.push(Uri(path: '/tutor/fees', queryParameters: {'studentId': s.id}).toString())),
          ],
        );
      },
    );

    /// Fee reminder / notice to every family in the current view (the announce sheet confirms before sending).
    void notifyShown() {
      if (shown.isEmpty) return;
      // The send route takes at most 500 targets.
      final targets = shown.take(500).toList();
      final due = flag.value == StudentFilter.feeDue;
      showAnnounceSheet(
        context,
        recipients: [for (final s in targets) 'family:${s.id}'],
        audienceLabel: targets.length == 1 ? "${targets.first.displayName}'s family" : '${targets.length} families',
        title: due ? 'Fee reminder: $month' : null,
        message: due ? 'The tuition fee for $month is pending. Please pay by cash or UPI at the next class. Thank you!' : null,
        type: due ? 'payment' : 'announcement',
        link: due ? '/student/payments' : null,
      );
    }

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          AppInput(
            placeholder: 'Search by name or phone',
            controller: search,
            textInputAction: TextInputAction.search,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: Spacing.sm,
              children: [
                AppChip(label: 'All batches', selected: batchKey == null, outline: true, onTap: () => batch.value = null),
                for (final b in batches.entries) AppChip(label: b.value, selected: batchKey == b.key, outline: true, onTap: () => batch.value = b.key),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: Spacing.sm,
              children: [
                AppChip(label: 'Everyone', selected: flag.value == StudentFilter.everyone, onTap: () => flag.value = StudentFilter.everyone),
                AppChip(
                  label: 'Fee due',
                  selected: flag.value == StudentFilter.feeDue,
                  color: Palette.amber[600],
                  onTap: () => flag.value = StudentFilter.feeDue,
                ),
                AppChip(
                  label: 'Below $lowAttendancePercent%',
                  selected: flag.value == StudentFilter.lowAttendance,
                  color: Palette.red[600],
                  onTap: () => flag.value = StudentFilter.lowAttendance,
                ),
              ],
            ),
          ),
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: AppText(
                  '${shown.length} of ${all.length} student${all.length == 1 ? '' : 's'}${q.fromCache ? ' · offline copy' : ''}',
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                  maxLines: 1,
                ),
              ),
              AppButton(
                title: 'Notify',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                disabled: shown.isEmpty,
                onPressed: notifyShown,
                icon: Icon(LucideIcons.megaphone, size: 14, color: c.foreground),
              ),
            ],
          ),
        ],
      ),
    );

    Widget scrollable(Widget child) => AppScreen(
      onRefresh: q.refresh,
      contentPadding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
      child: child,
    );

    Widget list;
    if (q.loading && data == null) {
      list = scrollable(const SkeletonList(count: 6));
    } else if (q.error != null && data == null) {
      list = scrollable(ErrorState(error: q.error, onRetry: q.refetch));
    } else if (all.isEmpty) {
      list = scrollable(
        EmptyState(
          title: batches.isEmpty ? 'No batches assigned yet' : 'No students yet',
          description: batches.isEmpty ? 'Ask an admin to link you to a batch first.' : 'Students appear here once they are enrolled in your batches.',
          icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
        ),
      );
    } else if (shown.isEmpty) {
      list = scrollable(
        EmptyState(
          title: 'No students match',
          description: 'Try another name, batch or filter.',
          icon: Icon(LucideIcons.searchX, size: 26, color: c.mutedForeground),
          action: () {
            search.clear();
            batch.value = null;
            flag.value = StudentFilter.everyone;
          },
          actionLabel: 'Clear filters',
        ),
      );
    } else {
      // Tablets lay the same rows out in columns; each list item is one line of cards.
      final cols = layout.columns;
      final lines = (shown.length / cols).ceil();
      Widget card(TutorStudent s) =>
          TutorStudentRow(key: ValueKey(s.id), student: s, batches: batchLabel(s), month: month, onTap: () => openProfile(s), onMore: () => actions(s));
      list = RefreshIndicator.adaptive(
        onRefresh: q.refresh,
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
          scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
          addAutomaticKeepAlives: false,
          itemCount: lines,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: cols == 1
                ? card(shown[i])
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Spacing.sm,
                    children: [for (var k = i * cols; k < (i + 1) * cols; k++) Expanded(child: k < shown.length ? card(shown[k]) : const SizedBox.shrink())],
                  ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(
        context,
        ref,
        'My Students',
        actions: [
          AppIconButton(
            label: 'Announcements',
            onPressed: () => context.push('/tutor/announcements'),
            icon: Icon(LucideIcons.megaphone, size: 20, color: c.foreground),
          ),
          const SizedBox(width: Spacing.xs),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (data != null && all.isNotEmpty) header,
            Expanded(child: list),
          ],
        ),
      ),
    );
  }
}

/// One student card: tap opens the profile, long-press or the trailing button opens the actions.
class TutorStudentRow extends ConsumerWidget {
  final TutorStudent student;

  /// Batch names, already joined.
  final String batches;

  /// Month the attendance rate covers ("September").
  final String month;
  final VoidCallback onTap;
  final VoidCallback onMore;
  const TutorStudentRow({super.key, required this.student, required this.batches, required this.month, required this.onTap, required this.onMore});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = student;
    final pct = s.percent;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.xs, Spacing.sm),
      onTap: onTap,
      onLongPress: onMore,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kTouchTarget + 8),
        child: Row(
          spacing: Spacing.md,
          children: [
            Avatar(name: s.fullName, email: s.email, url: s.avatarUrl, size: 44),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  AppText(s.displayName, variant: TextVariant.label, maxLines: 1),
                  AppText(batches.isEmpty ? s.email : batches, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                  if (s.marked != null || s.fee != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (s.marked != null)
                            AppBadge(
                              label: pct == null ? 'No classes in $month' : '$pct% in $month',
                              tone: pct == null
                                  ? BadgeTone.neutral
                                  : pct >= lowAttendancePercent
                                  ? BadgeTone.success
                                  : pct >= 50
                                  ? BadgeTone.warning
                                  : BadgeTone.destructive,
                            ),
                          if (s.fee != null)
                            AppBadge(
                              label: switch (s.fee!) {
                                FeeState.paid => 'Fee paid',
                                FeeState.awaiting => 'Awaiting approval',
                                FeeState.due => 'Fee due',
                              },
                              tone: switch (s.fee!) {
                                FeeState.paid => BadgeTone.success,
                                FeeState.awaiting => BadgeTone.info,
                                FeeState.due => BadgeTone.warning,
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            AppIconButton(
              label: 'Actions for ${s.displayName}',
              onPressed: onMore,
              icon: Icon(LucideIcons.ellipsisVertical, size: 20, color: c.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }
}
