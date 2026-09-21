import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption;

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart' show getDaysAgoIST, getISTDateParts, monthNames;
import '../../lib/payment_status.dart';
import '../../lib/whatsapp.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class QuickStudent {
  final String id;
  final String? fullName;
  final String email;
  const QuickStudent({required this.id, required this.fullName, required this.email});
}

class _Mark {
  final String name;
  final double score;
  final double total;
  const _Mark({required this.name, required this.score, required this.total});
  Map<String, dynamic> toJson() => {'name': name, 'score': score, 'total': total};
  factory _Mark.fromJson(Map<String, dynamic> j) => _Mark(name: (j['name'] ?? 'Exam').toString(), score: (j['score'] as num?)?.toDouble() ?? 0, total: (j['total'] as num?)?.toDouble() ?? 100);
}

class _Summary {
  final int present, total, ungraded;
  final List<_Mark> marks;
  final String? lastPaid, phone;
  final bool paidThisMonth;
  const _Summary({required this.present, required this.total, required this.marks, required this.lastPaid, required this.paidThisMonth, required this.ungraded, required this.phone});
  Map<String, dynamic> toJson() => {'present': present, 'total': total, 'marks': marks.map((m) => m.toJson()).toList(), 'lastPaid': lastPaid, 'paidThisMonth': paidThisMonth, 'ungraded': ungraded, 'phone': phone};
  factory _Summary.fromJson(Map<String, dynamic> j) => _Summary(
        present: (j['present'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        marks: ((j['marks'] as List?) ?? const []).whereType<Map>().map((m) => _Mark.fromJson(Map<String, dynamic>.from(m))).toList(),
        lastPaid: j['lastPaid'] as String?,
        paidThisMonth: j['paidThisMonth'] == true,
        ungraded: (j['ungraded'] as num?)?.toInt() ?? 0,
        phone: j['phone'] as String?,
      );
}

/// One-tap student overview for tutors: attendance %, last marks, fee status, contact.
/// Port of `src/components/students/StudentQuickSheet.tsx`.
Future<void> showStudentQuickSheet(BuildContext context, {required QuickStudent student, void Function(QuickStudent s)? onChat, void Function(QuickStudent s)? onRecordFee}) {
  final c = ProviderScope.containerOf(context).read(colorsProvider);
  final name = (student.fullName ?? '').isNotEmpty ? student.fullName! : 'Student';
  return showAppSheet<void>(
    context,
    header: Padding(
      padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, bottom: Spacing.sm),
      child: Row(
        spacing: Spacing.md,
        children: [
          Avatar(name: name, email: student.email, size: 48),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(name, variant: TextVariant.heading, maxLines: 1),
                AppText(student.email, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
              ],
            ),
          ),
          Builder(builder: (ctx) => AppIconButton(label: 'Close', size: 40, onPressed: () => Navigator.of(ctx).pop(), icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground))),
        ],
      ),
    ),
    builder: (_) => _QuickBody(student: student, onChat: onChat, onRecordFee: onRecordFee),
  );
}

class _QuickBody extends HookConsumerWidget {
  final QuickStudent student;
  final void Function(QuickStudent s)? onChat;
  final void Function(QuickStudent s)? onRecordFee;
  const _QuickBody({required this.student, required this.onChat, required this.onRecordFee});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final id = student.id;
    final q = useAsyncData<_Summary>(
      () async {
        final now = getISTDateParts(DateTime.now());
        final results = await Future.wait<Object?>([
          supabase.from('attendance').select('status').eq('student_id', id).gte('date', getDaysAgoIST(60)),
          supabase.from('marks').select('score, created_at, exam:exam_id(name, total_marks)').eq('student_id', id).order('created_at', ascending: false).limit(3),
          supabase.from('payments').select('month, year, status').eq('student_id', id).order('created_at', ascending: false).limit(12),
          supabase.from('homework_submissions').count(CountOption.exact).eq('student_id', id).isFilter('grade', null),
          supabase.from('profiles').select('phone, father_phone, mother_phone').eq('id', id).maybeSingle(),
        ]);
        final rows = results[0] as List<Map<String, dynamic>>;
        final marks = results[1] as List<Map<String, dynamic>>;
        final pays = results[2] as List<Map<String, dynamic>>;
        final hwCount = results[3] as int;
        final prof = results[4] as Map<String, dynamic>?;
        final paid = pays.where((p) => isPaidLikePaymentStatus(p['status']) && (p['month'] as num?) != null && (p['month'] as num) != 0 && (p['year'] as num?) != null && (p['year'] as num) != 0).toList()
          ..sort((a, b) {
            final y = (b['year'] as num).toInt() - (a['year'] as num).toInt();
            return y != 0 ? y : (b['month'] as num).toInt() - (a['month'] as num).toInt();
          });
        final last = paid.isNotEmpty ? paid.first : null;
        String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
        return _Summary(
          present: rows.where((r) => r['status'] == 'present' || r['status'] == 'late').length,
          total: rows.length,
          marks: marks.map((m) {
            final raw = m['exam'];
            final e = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
            return _Mark(name: (e?['name'] as String?) ?? 'Exam', score: (m['score'] as num?)?.toDouble() ?? 0, total: ((e?['total_marks'] as num?) ?? 0) != 0 ? (e!['total_marks'] as num).toDouble() : 100);
          }).toList(),
          lastPaid: last != null ? '${monthNames[(last['month'] as num).toInt() - 1]} ${(last['year'] as num).toInt()}' : null,
          paidThisMonth: paid.any((p) => (p['month'] as num).toInt() == now.month && (p['year'] as num).toInt() == now.year),
          ungraded: hwCount,
          phone: str(prof?['phone']) ?? str(prof?['father_phone']) ?? str(prof?['mother_phone']),
        );
      },
      cacheKey: 'student-quick:$id',
      refetchOnFocus: false,
      keys: [id],
      encode: (s) => s.toJson(),
      decode: (j) => _Summary.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    final data = q.data;
    if (q.loading && data == null) return const LoadingState(label: 'Loading student summary...');
    if (q.error != null && data == null) return const AppText('Could not load summary.', variant: TextVariant.caption, tone: TextTone.destructive);
    if (data == null) return const SizedBox.shrink();

    final pct = data.total > 0 ? (data.present / data.total * 100).round() : null;
    final pctColor = pct == null ? c.mutedForeground : pct >= 75 ? Palette.green[600]! : pct >= 50 ? Palette.amber[600]! : Palette.red[600]!;
    final name = (student.fullName ?? '').isNotEmpty ? student.fullName! : 'Student';

    Widget tile(Widget icon, Widget value, Widget label) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(Spacing.sm),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [icon, value, label]),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            tile(Icon(LucideIcons.clipboardCheck, size: 16, color: pctColor), AppText(pct == null ? '—' : '$pct%', variant: TextVariant.heading, color: pctColor), const AppText('Attendance · 60d', variant: TextVariant.small, tone: TextTone.muted)),
            tile(
              Icon(LucideIcons.indianRupee, size: 16, color: data.paidThisMonth ? Palette.green[600] : Palette.amber[600]),
              AppText(data.paidThisMonth ? 'Paid' : 'Due', variant: TextVariant.heading, color: data.paidThisMonth ? Palette.green[600] : Palette.amber[600]),
              AppText(data.lastPaid != null ? 'Last: ${data.lastPaid}' : 'No fee record', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
            ),
            tile(
              Icon(LucideIcons.bookOpen, size: 16, color: data.ungraded > 0 ? Palette.rose[600] : c.mutedForeground),
              AppText('${data.ungraded}', variant: TextVariant.heading, color: data.ungraded > 0 ? Palette.rose[600] : c.foreground),
              const AppText('Ungraded HW', variant: TextVariant.small, tone: TextTone.muted),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Row(spacing: Spacing.xs, children: [Icon(LucideIcons.award, size: 16, color: c.mutedForeground), const AppText('Recent marks', variant: TextVariant.label)]),
            if (data.marks.isEmpty)
              const AppText('No marks entered yet.', variant: TextVariant.small, tone: TextTone.muted)
            else
              for (final m in data.marks)
                () {
                  final p = (m.score / (m.total != 0 ? m.total : 100) * 100).round();
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: Spacing.sm,
                    children: [
                      Expanded(child: AppText(m.name, variant: TextVariant.small, maxLines: 1)),
                      AppBadge(label: '${_num(m.score)}/${_num(m.total)} · $p%', tone: p >= 40 ? BadgeTone.success : BadgeTone.destructive),
                    ],
                  );
                }(),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.sm),
          child: Row(
            spacing: Spacing.sm,
            children: [
              if (onChat != null)
                Expanded(
                  child: AppButton(
                    title: 'Chat',
                    size: ButtonSize.sm,
                    onPressed: () {
                      Navigator.of(context).pop();
                      onChat!(student);
                    },
                    icon: const Icon(LucideIcons.messageSquare, size: 16, color: Palette.white),
                  ),
                ),
              if (onRecordFee != null)
                Expanded(
                  child: AppButton(
                    title: 'Record Fee',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: () {
                      Navigator.of(context).pop();
                      onRecordFee!(student);
                    },
                    icon: Icon(LucideIcons.indianRupee, size: 16, color: c.foreground),
                  ),
                ),
              if (data.phone != null)
                Expanded(
                  child: AppButton(
                    title: 'WhatsApp',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: () => openWhatsApp(data.phone, "Hi, this is $name's tutor from SVR Tuition."),
                    icon: Icon(LucideIcons.phone, size: 16, color: isDark ? Palette.green[400] : Palette.green[600]),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// JS number → string: 46 not 46.0.
String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();
