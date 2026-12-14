import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/retry.dart';
import '../../../core/supabase.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart';
import '../../../lib/haptics.dart';
import '../../../lib/payment_status.dart';
import '../../../lib/tuition_dues.dart';
import '../../../models/profile.dart';
import '../../../shell/role_shell.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../components/paged_select.dart';
import 'person_profile_screen.dart';
import 'profile_parts.dart';

typedef _Row = Map<String, dynamic>;

_Row? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : (v is List && v.isNotEmpty && v.first is Map ? Map<String, dynamic>.from(v.first as Map) : null);

// ---- Pure summaries (covered by test/admin_student_profile_test.dart) ----

typedef AttendanceSummary = ({int total, int present, int late, int absent, int percent, List<String> absentDates});

/// Attendance rows (`date`, `status`) → counts, % attended (present + late) and absence dates, newest first.
AttendanceSummary summarizeAttendance(List<Map<String, dynamic>> rows) {
  var present = 0, late = 0, absent = 0;
  final absentDates = <String>[];
  for (final r in rows) {
    switch ((r['status'] as String? ?? '').toLowerCase()) {
      case 'present':
        present++;
      case 'late':
        late++;
      case 'absent':
        absent++;
        absentDates.add(r['date'] as String? ?? '');
    }
  }
  absentDates.sort((a, b) => b.compareTo(a));
  final total = present + late + absent;
  return (total: total, present: present, late: late, absent: absent, percent: total == 0 ? 0 : ((present + late) * 100 / total).round(), absentDates: absentDates);
}

/// Score as a whole percentage of [total] (null when the exam has no total).
int? scorePercent(num? score, num? total) => score == null || total == null || total <= 0 ? null : (score * 100 / total).round();

BadgeTone _pctTone(int? pct) => pct == null
    ? BadgeTone.neutral
    : pct >= 75
    ? BadgeTone.success
    : pct >= 50
    ? BadgeTone.warning
    : BadgeTone.destructive;

String _date(String? ymd) => ymd == null || ymd.isEmpty ? '-' : formatDisplayDateIST(ymd);

/// Student 360: who they are, how to reach them and their family, and their batches, fees, attendance and marks.
/// Every section loads on its own (bounded queries) when it scrolls into view.
class StudentProfileScreen extends HookConsumerWidget {
  final Profile user;
  /// Called with the updated row after an edit / (de)activation here, so the list behind patches it.
  final ValueChanged<Profile>? onChanged;
  const StudentProfileScreen({super.key, required this.user, this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final current = useState(user);
    final toggling = useState(false);
    final u = current.value;
    final id = u.id;
    final first = (u.fullName ?? '').split(' ').first;

    void changed(Profile p) {
      if (!context.mounted) return;
      current.value = p;
      onChanged?.call(p);
    }

    final father = nonEmpty(u.fatherPhone), mother = nonEmpty(u.motherPhone);
    final greet = 'Hello, this is SVR Tuition regarding ${u.displayName}.';

    // ---- Batches ----
    Future<List<_Row>> loadBatches() => supabase.from('enrollments').select('id, is_active, enrolled_at, batches(id, name, subject, is_active, capacity)').eq('student_id', id).order('enrolled_at', ascending: false).limit(50);

    Future<void> addToBatch(List<_Row> current, Future<void> Function() reload) async {
      List<_Row> batches;
      try {
        batches = await supabase.from('batches').select('id, name, subject, capacity').eq('is_active', true).order('name');
      } catch (e) {
        toast.error('Could not load batches', errorMessage(e, ''));
        return;
      }
      final activeIds = {for (final r in current) if (r['is_active'] == true) _map(r['batches'])?['id']};
      if (!context.mounted) return;
      final pick = await showAppSheet<String>(
        context,
        title: 'Add ${u.displayName} to a batch',
        scroll: false,
        builder: (_) => PickerSheet(
          emptyText: 'No other active batches',
          options: [
            for (final b in batches)
              if (!activeIds.contains(b['id'])) (id: b['id'] as String, title: b['name'] as String? ?? 'Batch', subtitle: b['subject'] as String?),
          ],
        ),
      );
      if (pick == null || !context.mounted) return;
      final b = batches.firstWhere((x) => x['id'] == pick);
      final name = b['name'] as String? ?? 'the batch';
      if (activeIds.isNotEmpty &&
          !await confirm(context, '${u.displayName} is already in another batch. Add them to $name as well? They will attend both.', title: 'Enrol in two batches?', confirmLabel: 'Add to both')) {
        return;
      }
      try {
        final cap = (b['capacity'] as num?)?.toInt();
        if (cap != null) {
          final taken = await supabase.from('enrollments').count().eq('batch_id', pick).eq('is_active', true);
          if (taken >= cap) {
            toast.error('$name is full', '$taken of $cap seats taken. Raise its capacity first.');
            return;
          }
        }
        final existing = await supabase.from('enrollments').select('id').eq('student_id', id).eq('batch_id', pick).maybeSingle();
        if (existing != null) {
          await supabase.from('enrollments').update({'is_active': true, 'enrolled_at': DateTime.now().toUtc().toIso8601String()}).eq('id', existing['id'] as String);
        } else {
          await supabase.from('enrollments').insert({'student_id': id, 'batch_id': pick, 'is_active': true});
        }
        haptics.lightClick();
        toast.success('Added to $name', '${u.displayName} can now see this batch');
        await reload();
      } catch (e) {
        toast.error('Could not add to batch', errorMessage(e, 'Unknown error'));
      }
    }

    Future<void> removeFromBatch(_Row r, Future<void> Function() reload) async {
      final name = _map(r['batches'])?['name'] ?? 'this batch';
      if (!await confirm(context, 'Remove ${u.displayName} from $name? They lose access to it. You can add them back any time.', confirmLabel: 'Remove', destructive: true)) return;
      try {
        await supabase.from('enrollments').update({'is_active': false}).eq('id', r['id'] as String);
        toast.success('Removed from $name');
        await reload();
      } catch (e) {
        toast.error('Could not remove', errorMessage(e, 'Unknown error'));
      }
    }

    // ---- Parents ----
    Future<List<_Row>> loadParents() => supabase.from('parent_student').select('id, relationship, is_primary, parent:parent_id(id, full_name, email, phone, is_active, role, created_at)').eq('student_id', id).limit(20);

    Future<void> linkParent(List<_Row> links, Future<void> Function() reload) async {
      List<_Row> parents;
      try {
        parents = await selectAll((f, t) => supabase.from('profiles').select('id, full_name, email, phone').eq('role', 'parent').eq('is_active', true).order('full_name').order('id').range(f, t));
      } catch (e) {
        toast.error('Could not load parents', errorMessage(e, ''));
        return;
      }
      final linked = {for (final l in links) _map(l['parent'])?['id']};
      if (!context.mounted) return;
      final pick = await showAppSheet<String>(
        context,
        title: 'Link a parent',
        subtitle: 'The parent sees ${first.isEmpty ? 'this student' : first}\'s attendance, marks and fees',
        scroll: false,
        builder: (_) => PickerSheet(
          emptyText: 'No parent accounts yet. Add one under Parents first.',
          options: [
            for (final p in parents)
              if (!linked.contains(p['id'])) (id: p['id'] as String, title: (p['full_name'] as String?)?.isNotEmpty == true ? p['full_name'] as String : p['email'] as String? ?? 'Parent', subtitle: [p['email'], p['phone']].whereType<String>().where((s) => s.isNotEmpty).join(' · ')),
          ],
        ),
      );
      if (pick == null) return;
      try {
        await supabase.from('parent_student').insert({'parent_id': pick, 'student_id': id, 'relationship': 'parent', 'is_primary': links.isEmpty});
        haptics.lightClick();
        toast.success('Parent linked', links.isEmpty ? 'Set as the primary guardian' : null);
        await reload();
      } catch (e) {
        toast.error('Could not link parent', errorMessage(e, 'Unknown error'));
      }
    }

    Future<void> unlinkParent(_Row l, Future<void> Function() reload) async {
      final p = _map(l['parent']);
      if (!await confirm(context, 'Unlink ${p?['full_name'] ?? 'this parent'} from ${u.displayName}? They lose access to the child\'s records.', confirmLabel: 'Unlink', destructive: true)) return;
      try {
        await supabase.from('parent_student').delete().eq('id', l['id'] as String);
        toast.success('Parent unlinked');
        await reload();
      } catch (e) {
        toast.error('Could not unlink', errorMessage(e, 'Unknown error'));
      }
    }

    Future<void> setPrimaryParent(_Row l, Future<void> Function() reload) async {
      final parentId = _map(l['parent'])?['id'] as String?;
      if (parentId == null) return;
      try {
        await supabase.from('parent_student').update({'is_primary': true}).eq('id', l['id'] as String);
        await supabase.from('parent_student').update({'is_primary': false}).eq('student_id', id).neq('parent_id', parentId);
        toast.success('Primary guardian updated');
      } catch (e) {
        toast.error('Could not set primary guardian', errorMessage(e, 'Unknown error'));
      }
      await reload();
    }

    // ---- Fees / attendance / marks (bounded reads) ----
    Future<List<_Row>> loadPayments() => supabase
        .from('payments')
        .select('id, student_id, amount, status, description, notes, month, year, due_date, paid_at, waived_by, waived_at, proof_url, transaction_id, created_at')
        .eq('student_id', id)
        .order('created_at', ascending: false)
        .limit(240);
    Future<List<_Row>> loadAttendance() => supabase.from('attendance').select('date, status').eq('student_id', id).gte('date', getDaysAgoIST(30)).order('date', ascending: false).limit(300);
    Future<List<_Row>> loadMarks() async {
      final rows = await supabase.from('marks').select('id, score, exams(name, exam_date, total_marks)').eq('student_id', id).order('created_at', ascending: false).limit(20);
      rows.sort((a, b) => ((_map(b['exams'])?['exam_date'] as String?) ?? '').compareTo((_map(a['exams'])?['exam_date'] as String?) ?? ''));
      return rows;
    }

    Widget contactLine(String who, String? name, String phone) => SectionLine(
      title: name != null ? '$name ($who)' : who,
      subtitle: phone,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          lineIcon(ref, LucideIcons.phone, 'Call $who', () => callPhone(ref, phone)),
          lineIcon(ref, LucideIcons.messageCircle, 'WhatsApp $who', () => whatsAppTo(ref, phone, greet), color: Palette.green[600]),
        ],
      ),
    );

    final sections = <Widget>[
      ProfileHeader(user: u, roleLabel: 'Student', extraBadges: [if (nonEmpty(u.dateOfBirth) != null) AppBadge(label: 'DOB ${_date(u.dateOfBirth)}')]),
      Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          ...contactActions(ref, u, whatsAppText: 'Hello ${first.isEmpty ? '' : '$first, '}this is SVR Tuition.'),
          if (father != null) QuickAction(label: 'WhatsApp father', icon: LucideIcons.messageCircle, onPressed: () => whatsAppTo(ref, father, greet)),
          if (mother != null) QuickAction(label: 'WhatsApp mother', icon: LucideIcons.messageCircle, onPressed: () => whatsAppTo(ref, mother, greet)),
          ...accountActions(context, ref, u, onChanged: changed, toggling: toggling),
        ],
      ),
      ProfileSection(
        title: 'Batches',
        icon: LucideIcons.layers,
        child: SectionLoader<List<_Row>>(
          fetch: loadBatches,
          builder: (rows, reload) {
            final active = rows.where((r) => r['is_active'] == true).toList();
            final past = rows.length - active.length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (active.isEmpty) const AppText('Not in any batch right now.', variant: TextVariant.caption, tone: TextTone.muted),
                for (final r in active)
                  () {
                    final b = _map(r['batches']);
                    return SectionLine(
                      key: ValueKey(r['id']),
                      title: '${b?['name'] ?? 'Batch'}${b?['is_active'] == false ? ' (batch inactive)' : ''}',
                      subtitle: '${b?['subject'] ?? ''} · since ${_date(r['enrolled_at'] as String?)}',
                      onTap: b?['id'] == null ? null : () => context.push('/admin/batches/${b!['id']}/enrollments'),
                      trailing: lineIcon(ref, LucideIcons.userMinus, 'Remove from batch', () => removeFromBatch(r, reload), color: Palette.red[600]),
                    );
                  }(),
                if (past > 0) Padding(padding: const EdgeInsets.only(top: Spacing.xs), child: AppText('$past earlier batch${past == 1 ? '' : 'es'}', variant: TextVariant.small, tone: TextTone.muted)),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(title: 'Add to batch', size: ButtonSize.sm, variant: ButtonVariant.secondary, icon: Icon(LucideIcons.plus, size: 15, color: c.secondaryForeground), onPressed: () => addToBatch(rows, reload)),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      ProfileSection(
        title: 'Family',
        icon: LucideIcons.users,
        child: SectionLoader<List<_Row>>(
          fetch: loadParents,
          builder: (links, reload) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (father != null) contactLine('father', nonEmpty(u.fatherName), father),
              if (mother != null) contactLine('mother', nonEmpty(u.motherName), mother),
              for (final l in links)
                () {
                  final p = _map(l['parent']);
                  final phone = nonEmpty(p?['phone'] as String?);
                  return SectionLine(
                    key: ValueKey(l['id']),
                    title: '${(p?['full_name'] as String?)?.isNotEmpty == true ? p!['full_name'] : p?['email'] ?? 'Parent'}${l['is_primary'] == true ? ' · Primary' : ''}',
                    subtitle: 'Parent account · ${l['relationship'] ?? 'parent'}${p?['is_active'] == false ? ' · deactivated' : ''}${phone != null ? ' · $phone' : ''}',
                    onTap: p == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PersonProfileScreen(user: Profile.fromJson({...p, 'role': 'parent'})))),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (phone != null) lineIcon(ref, LucideIcons.messageCircle, 'WhatsApp parent', () => whatsAppTo(ref, phone, greet), color: Palette.green[600]),
                        if (l['is_primary'] != true) lineIcon(ref, LucideIcons.star, 'Make primary guardian', () => setPrimaryParent(l, reload)),
                        lineIcon(ref, LucideIcons.unlink, 'Unlink parent', () => unlinkParent(l, reload), color: Palette.red[600]),
                      ],
                    ),
                  );
                }(),
              if (father == null && mother == null && links.isEmpty) const AppText('No parent contact on file.', variant: TextVariant.caption, tone: TextTone.muted),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(title: 'Link a parent account', size: ButtonSize.sm, variant: ButtonVariant.secondary, icon: Icon(LucideIcons.link, size: 15, color: c.secondaryForeground), onPressed: () => linkParent(links, reload)),
                ),
              ),
            ],
          ),
        ),
      ),
      ProfileSection(
        title: 'Fees',
        icon: LucideIcons.wallet,
        action: AppButton(
          title: 'Payments',
          size: ButtonSize.sm,
          variant: ButtonVariant.ghost,
          icon: Icon(LucideIcons.arrowUpRight, size: 15, color: c.primary),
          onPressed: () => context.push('/admin/payments'),
        ),
        child: SectionLoader<List<_Row>>(
          fetch: loadPayments,
          builder: (rows, _) {
            final year = DateTime.now().year;
            final dues = computeStudentDues(u.createdAt, rows, year);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                StatGrid(
                  children: [
                    StatTile(label: 'Due ($year)', value: formatRupees(dues.totalDuePaise), color: dues.totalDuePaise > 0 ? Palette.red[600] : Palette.emerald[600]),
                    StatTile(label: 'Paid ($year)', value: formatRupees(dues.thisYearPaidPaise), color: Palette.emerald[600]),
                  ],
                ),
                if (dues.unpaidMonths.isNotEmpty)
                  AppText('Unpaid: ${dues.unpaidMonths.map((m) => m.shortMonthName).join(', ')}', variant: TextVariant.small, tone: TextTone.destructive),
                if (rows.isEmpty) const AppText('No payments recorded yet.', variant: TextVariant.caption, tone: TextTone.muted),
                for (final p in rows.take(8))
                  () {
                    final exempt = isExemptPaymentRecord(p);
                    final isPaid = isPaidLikePaymentStatus(p['status']);
                    final isPending = isPendingPaymentStatus(p['status']);
                    final desc = p['description'] as String? ?? '';
                    final subtitle = exempt
                        ? (desc.isNotEmpty ? desc : (p['waived_at'] != null ? 'Exempted ${formatDisplayDateIST(p['waived_at'])}' : 'Fee waived / exempt'))
                        : (p['paid_at'] != null ? 'Paid ${formatDisplayDateIST(p['paid_at'])}' : (p['due_date'] != null ? 'Due ${_date(p['due_date'] as String)}' : null));
                    return SectionLine(
                      key: ValueKey(p['id']),
                      title: (p['month'] is num && p['year'] is num) ? '${monthNames[(p['month'] as num).toInt().clamp(1, 12) - 1]} ${p['year']}' : (desc.isNotEmpty ? desc : 'Payment'),
                      subtitle: subtitle,
                      trailing: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          AppText(
                            exempt ? 'Exempt' : formatRupees(p['amount'] as num?),
                            variant: TextVariant.label,
                            tone: exempt ? TextTone.muted : TextTone.defaultTone,
                          ),
                          AppBadge(
                            label: exempt ? 'Exempt' : formatPaymentStatusLabel(p['status']),
                            tone: exempt
                                ? BadgeTone.neutral
                                : isPaid
                                ? BadgeTone.success
                                : isPending
                                ? BadgeTone.warning
                                : BadgeTone.neutral,
                          ),
                        ],
                      ),
                    );
                  }(),
                if (rows.length > 8) AppText('+${rows.length - 8} older payments (see Payments)', variant: TextVariant.small, tone: TextTone.muted),
              ],
            );
          },
        ),
      ),
      ProfileSection(
        title: 'Attendance · last 30 days',
        icon: LucideIcons.calendarCheck,
        child: SectionLoader<List<_Row>>(
          fetch: loadAttendance,
          builder: (rows, _) {
            final s = summarizeAttendance(rows);
            if (s.total == 0) return const AppText('No attendance marked in the last 30 days.', variant: TextVariant.caption, tone: TextTone.muted);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AppText('${s.percent}%', variant: TextVariant.title, color: s.percent >= 75 ? Palette.emerald[600] : s.percent >= 50 ? Palette.amber[600] : Palette.red[600]),
                    AppText('attended · ${s.present + s.late} of ${s.total} classes', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
                Wrap(
                  spacing: Spacing.xs,
                  runSpacing: Spacing.xs,
                  children: [
                    AppBadge(label: '${s.present} present', tone: BadgeTone.success),
                    if (s.late > 0) AppBadge(label: '${s.late} late', tone: BadgeTone.warning),
                    AppBadge(label: '${s.absent} absent', tone: s.absent > 0 ? BadgeTone.destructive : BadgeTone.neutral),
                  ],
                ),
                if (s.absentDates.isNotEmpty) AppText('Recent absences: ${s.absentDates.take(6).map((d) => formatDisplayDateIST(d, 'd MMM')).join(', ')}', variant: TextVariant.small, tone: TextTone.muted),
              ],
            );
          },
        ),
      ),
      ProfileSection(
        title: 'Marks',
        icon: LucideIcons.award,
        action: AppButton(title: 'Report cards', size: ButtonSize.sm, variant: ButtonVariant.ghost, icon: Icon(LucideIcons.fileText, size: 15, color: c.primary), onPressed: () => context.push('/admin/report-cards')),
        child: SectionLoader<List<_Row>>(
          fetch: loadMarks,
          builder: (rows, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isEmpty) const AppText('No marks entered yet.', variant: TextVariant.caption, tone: TextTone.muted),
              for (final m in rows)
                () {
                  final e = _map(m['exams']);
                  final pct = scorePercent(m['score'] as num?, e?['total_marks'] as num?);
                  return SectionLine(
                    key: ValueKey(m['id']),
                    title: e?['name'] as String? ?? 'Exam',
                    subtitle: '${_date(e?['exam_date'] as String?)} · ${m['score']}/${e?['total_marks'] ?? '-'}',
                    trailing: AppBadge(label: pct == null ? '-' : '$pct%', tone: _pctTone(pct)),
                  );
                }(),
            ],
          ),
        ),
      ),
    ];

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Student profile'),
      // A fixed handful of cards (not a long list): each section fetches its own bounded slice in parallel and
      // shows its own skeleton, so the header and actions paint at once.
      body: AppScreen(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: sections)),
    );
  }
}
