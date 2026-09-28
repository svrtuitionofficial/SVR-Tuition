import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestException;

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/class_qr.dart';
import '../../lib/class_qr_print.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatDisplayDate, formatDisplayDateIST, getDaysAgoIST;
import '../../lib/finance.dart' show isMissingTableError;
import '../../lib/haptics.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/admin_data.dart';

/// A `class_qr_codes` row as listed (never the secret: that is read only when printing, so it stays out of the
/// offline cache).
class ClassQrCode {
  final Map<String, dynamic> row;
  const ClassQrCode(this.row);

  String get id => (row['id'] ?? '').toString();
  String? get batchId => row['batch_id'] as String?;
  String get label => ((row['label'] as String?) ?? '').trim();
  bool get isActive => row['is_active'] != false;
  String get createdAt => (row['created_at'] ?? '').toString();
  String? get rotatedAt => row['rotated_at'] as String?;

  /// Where the code works.
  String get scope => batchId == null ? 'Whole centre' : ((row['batch'] as Map?)?['name'] as String? ?? 'Batch');

  /// Short reference printed on the poster, so a printout can be matched to its row.
  String get ref => id.length >= 8 ? id.substring(0, 8).toUpperCase() : id.toUpperCase();
}

/// An `attendance_checkins` row with its tutor / batch embedded.
class ClassQrCheckin {
  final Map<String, dynamic> row;
  const ClassQrCheckin(this.row);

  String get tutorName {
    final t = row['tutor'] as Map?;
    final n = (t?['full_name'] as String?)?.trim() ?? '';
    return n.isNotEmpty ? n : (t?['email'] ?? 'Tutor').toString();
  }

  String get where => (row['batch'] as Map?)?['name'] as String? ?? 'Whole centre';
  bool get scanned => row['source'] == 'scan';
  String get when => '${formatDisplayDate(row['checkin_date'])} · ${formatDisplayDateIST(row['created_at'], 'h:mm a')}';
}

class ClassQrAdminData {
  final List<ClassQrCode> codes;
  final List<ClassQrCheckin> checkins;

  /// Active batches, for the create picker.
  final List<QrBatch> batches;

  /// Attendance saves in the last 30 days with a scanned class QR / without one. Null = not countable.
  final int? qrSaves;
  final int? manualSaves;

  /// 20260929_class_qr.sql has not run yet.
  final bool unavailable;
  const ClassQrAdminData({this.codes = const [], this.checkins = const [], this.batches = const [], this.qrSaves, this.manualSaves, this.unavailable = false});

  ClassQrAdminData copyWith({List<ClassQrCode>? codes}) => ClassQrAdminData(
    codes: codes ?? this.codes,
    checkins: checkins,
    batches: batches,
    qrSaves: qrSaves,
    manualSaves: manualSaves,
    unavailable: unavailable,
  );

  Map<String, dynamic> toJson() => {
    'codes': [for (final c in codes) c.row],
    'checkins': [for (final c in checkins) c.row],
    'batches': [
      for (final b in batches) {'id': b.id, 'name': b.name},
    ],
    'qrSaves': qrSaves,
    'manualSaves': manualSaves,
    'unavailable': unavailable,
  };

  factory ClassQrAdminData.fromJson(Object? json) {
    final j = (json as Map).cast<String, dynamic>();
    List<Map<String, dynamic>> rows(String k) => [for (final r in (j[k] as List?) ?? const []) Map<String, dynamic>.from(r as Map)];
    return ClassQrAdminData(
      codes: rows('codes').map(ClassQrCode.new).toList(),
      checkins: rows('checkins').map(ClassQrCheckin.new).toList(),
      batches: [for (final b in rows('batches')) (id: (b['id'] ?? '').toString(), name: (b['name'] ?? 'Batch').toString())],
      qrSaves: (j['qrSaves'] as num?)?.toInt(),
      manualSaves: (j['manualSaves'] as num?)?.toInt(),
      unavailable: j['unavailable'] == true,
    );
  }
}

Future<ClassQrAdminData> _load() async {
  try {
    final r = await Future.wait<Object?>([
      supabase
          .from('class_qr_codes')
          .select('id, batch_id, label, is_active, created_at, rotated_at, batch:batches(name)')
          .order('created_at', ascending: false),
      supabase
          .from('attendance_checkins')
          .select('id, batch_id, checkin_date, source, created_at, tutor:profiles(full_name, email), batch:batches(name)')
          .order('created_at', ascending: false)
          .limit(50),
      supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
      // Head counts only: 'save' = saved with a scanned class QR, 'manual' = saved without one.
      optional(supabase.from('attendance_checkins').count(CountOption.exact).eq('source', 'save').gte('checkin_date', getDaysAgoIST(30))),
      optional(supabase.from('attendance_checkins').count(CountOption.exact).eq('source', 'manual').gte('checkin_date', getDaysAgoIST(30))),
    ]);
    return ClassQrAdminData(
      codes: (r[0] as List).map((e) => ClassQrCode(Map<String, dynamic>.from(e as Map))).toList(),
      checkins: (r[1] as List).map((e) => ClassQrCheckin(Map<String, dynamic>.from(e as Map))).toList(),
      batches: [for (final b in r[2] as List) (id: (b['id'] ?? '').toString(), name: (b['name'] ?? 'Batch').toString())],
      qrSaves: r[3] as int?,
      manualSaves: r[4] as int?,
    );
  } on PostgrestException catch (e) {
    if (isMissingTableError(e.code, e.message)) return const ClassQrAdminData(unavailable: true);
    rethrow;
  }
}

/// 32 hex chars from the platform CSPRNG, same shape as the column default.
String _newSecret() {
  final r = Random.secure();
  return [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// Overflow-menu actions on one code.
enum ClassQrAction { rotate, toggle, delete }

/// Admin: printed class QR codes for attendance (one per batch, or one for the whole centre), how many saves were
/// QR-verified vs manual, and recent tutor check-ins. Route: /admin/class-qr.
class AdminClassQrScreen extends HookConsumerWidget {
  const AdminClassQrScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final q = useAsyncData<ClassQrAdminData>(_load, cacheKey: 'admin-class-qr', encode: (d) => d.toJson(), decode: ClassQrAdminData.fromJson);
    final data = q.data;
    final busyId = useState<String?>(null);
    final codeRows = useWindowed(data?.codes ?? const <ClassQrCode>[]);
    final checkinRows = useWindowed(data?.checkins ?? const <ClassQrCheckin>[]);

    Future<void> run(String? id, Future<void> Function() action, String failure) async {
      busyId.value = id;
      try {
        await action();
      } catch (e) {
        haptics.errorPattern();
        toast.error(failure, errorMessage(e));
      } finally {
        if (context.mounted) busyId.value = null;
      }
    }

    Future<void> output(ClassQrCode code, {required bool print}) => run(code.id, () async {
      // Fresh read: the secret never sits in the list cache, and a renewal elsewhere is picked up.
      final row = await supabase.from('class_qr_codes').select('id, batch_id, secret, created_at, rotated_at').eq('id', code.id).single();
      final title = code.batchId == null ? 'All batches' : code.scope;
      final label = code.label.isNotEmpty && code.label != title && code.label != code.scope ? code.label : null;
      final bytes = await buildClassQrPdf([
        (
          qr: ClassQr(id: row['id'] as String, batchId: row['batch_id'] as String?, secret: row['secret'] as String),
          title: title,
          label: label,
          issued: formatDisplayDate(row['rotated_at'] ?? row['created_at']),
        ),
      ]);
      final file = 'SVR-class-QR-${title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')}.pdf';
      if (print) {
        await Printing.layoutPdf(name: file, onLayout: (_) async => bytes);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: file, subject: 'SVR attendance QR - $title');
      }
    }, 'Could not create the QR printout');

    Future<void> create() async {
      final d = data;
      if (d == null) return;
      final input = await showAppSheet<({String? batchId, String label})>(
        context,
        title: 'New class QR',
        subtitle: 'Print it and hand it to the tutor. One code per batch, or one for the whole centre.',
        builder: (_) => _CreateSheet(batches: d.batches),
      );
      if (input == null || !context.mounted) return;
      await run(null, () async {
        await supabase.from('class_qr_codes').insert({'batch_id': input.batchId, 'label': input.label});
        haptics.successPattern();
        toast.success('QR code created', 'Print it and hand it to the tutor.');
        await q.refetch();
      }, 'Could not create the QR code');
    }

    Future<void> act(ClassQrCode code, ClassQrAction a) async {
      switch (a) {
        case ClassQrAction.rotate:
          final ok = await confirm(
            context,
            'Printouts of "${code.label.isEmpty ? code.scope : code.label}" stop working immediately. Print the new code and replace the old one.',
            title: 'Regenerate this QR?',
            confirmLabel: 'Regenerate',
            destructive: true,
          );
          if (!ok || !context.mounted) return;
          await run(code.id, () async {
            await supabase.from('class_qr_codes').update({'secret': _newSecret(), 'rotated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', code.id);
            toast.success('New QR ready', 'Print it now: the old printout no longer works.');
            await q.refetch();
          }, 'Could not regenerate the QR code');
        case ClassQrAction.toggle:
          final next = !code.isActive;
          await run(code.id, () async {
            await supabase.from('class_qr_codes').update({'is_active': next}).eq('id', code.id);
            q.setData(
              (d) => d?.copyWith(
                codes: [
                  for (final x in d.codes) x.id == code.id ? ClassQrCode({...x.row, 'is_active': next}) : x,
                ],
              ),
            );
            toast.success(next ? 'QR code activated' : 'QR code deactivated', next ? null : 'Its printouts stop working until you activate it again.');
          }, 'Could not update the QR code');
        case ClassQrAction.delete:
          final ok = await confirm(
            context,
            'Delete "${code.label.isEmpty ? code.scope : code.label}"? Its printouts stop working. Past check-ins stay in the log.',
            title: 'Delete QR code',
            confirmLabel: 'Delete',
            destructive: true,
          );
          if (!ok || !context.mounted) return;
          await run(code.id, () async {
            await supabase.from('class_qr_codes').delete().eq('id', code.id);
            q.setData((d) => d?.copyWith(codes: d.codes.where((x) => x.id != code.id).toList()));
            toast.success('QR code deleted');
          }, 'Could not delete the QR code');
      }
    }

    Widget body;
    if (data?.unavailable == true) {
      body = EmptyState(
        title: 'Apply the class QR migration',
        description: 'Run supabase/migrations/20260929_class_qr.sql in the Supabase SQL editor, then pull to refresh.',
        icon: Icon(LucideIcons.qrCode, size: 26, color: c.mutedForeground),
      );
    } else if (data == null) {
      body = q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonList(count: 3);
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          const AppCard(
            child: AppText(
              "Print one QR per batch (or one for the whole centre) and hand it to the tutor. Tutors scan it each day from Attendance » Scan class QR, then mark 'All present except…' or 'Select present'. Scanning is optional: a tutor can always skip it.",
              variant: TextVariant.caption,
              tone: TextTone.muted,
            ),
          ),
          ClassQrVerificationCard(qrSaves: data.qrSaves, manualSaves: data.manualSaves),
          SectionHeader(
            title: 'QR codes',
            margin: EdgeInsets.zero,
            right: AppButton(
              title: 'New QR',
              size: ButtonSize.sm,
              onPressed: busyId.value == null ? create : null,
              icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
            ),
          ),
          if (data.codes.isEmpty)
            EmptyState(
              title: 'No QR codes yet',
              description: 'Create one per batch, or one for the whole centre.',
              icon: Icon(LucideIcons.qrCode, size: 26, color: c.mutedForeground),
            )
          else ...[
            for (final code in codeRows.visible)
              ClassQrCodeRow(
                key: ValueKey(code.id),
                code: code,
                busy: busyId.value == code.id,
                onPrint: () => output(code, print: true),
                onShare: () => output(code, print: false),
                onAction: (a) => act(code, a),
              ),
            ShowMore(remaining: codeRows.remaining, pageSize: codeRows.pageSize, onTap: codeRows.showMore),
          ],
          const SectionHeader(title: 'Recent check-ins', subtitle: 'Scans and QR-verified saves, newest first', margin: EdgeInsets.zero),
          if (data.checkins.isEmpty)
            const AppText('No check-ins yet.', variant: TextVariant.caption, tone: TextTone.muted)
          else
            AppCard(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, ch) in checkinRows.visible.indexed) ...[
                    if (i > 0) const AppDivider(),
                    ClassQrCheckinRow(key: ValueKey(ch.row['id']), checkin: ch),
                  ],
                  ShowMore(remaining: checkinRows.remaining, pageSize: checkinRows.pageSize, onTap: checkinRows.showMore),
                ],
              ),
            ),
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Class QR Codes'),
      body: AppScreen(onRefresh: q.refresh, refreshing: q.refreshing, child: body),
    );
  }
}

/// Last 30 days of attendance saves: with a scanned class QR vs without (tutors may always skip the scan).
class ClassQrVerificationCard extends ConsumerWidget {
  final int? qrSaves;
  final int? manualSaves;
  const ClassQrVerificationCard({super.key, required this.qrSaves, required this.manualSaves});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final qr = qrSaves ?? 0, manual = manualSaves ?? 0, total = qr + manual;
    final share = total == 0 ? null : (qr / total * 100).round();
    Widget figure(String label, String value, Color color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(value, variant: TextVariant.title, color: color, maxLines: 1)),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
        ],
      ),
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          const CardHeader(title: 'Verification', subtitle: 'Attendance saves in the last 30 days'),
          if (qrSaves == null && manualSaves == null)
            const AppText('Save counts are not available yet.', variant: TextVariant.small, tone: TextTone.muted)
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.md,
              children: [
                figure('QR-verified saves', '$qr', Palette.emerald[600]!),
                figure('Manual saves (QR skipped)', '$manual', Palette.amber[600]!),
                figure('Verified share', share == null ? '—' : '$share%', c.foreground),
              ],
            ),
            RepaintBoundary(
              child: Container(
                height: 8,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: total == 0 ? c.muted : Palette.amber[400], borderRadius: BorderRadius.circular(4)),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(widthFactor: total == 0 ? 0 : qr / total, child: Container(color: Palette.emerald[500])),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One printed code: label, where it works, status, dates and its actions.
class ClassQrCodeRow extends ConsumerWidget {
  final ClassQrCode code;

  /// Printing / updating this code.
  final bool busy;
  final VoidCallback onPrint;
  final VoidCallback onShare;
  final ValueChanged<ClassQrAction> onAction;
  const ClassQrCodeRow({super.key, required this.code, required this.busy, required this.onPrint, required this.onShare, required this.onAction});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final title = code.label.isEmpty ? code.scope : code.label;
    final dates = [
      'Created ${formatDisplayDate(code.createdAt)}',
      if (code.rotatedAt != null) 'renewed ${formatDisplayDate(code.rotatedAt)}',
      'Ref ${code.ref}',
    ].join(' · ');
    PopupMenuItem<ClassQrAction> item(ClassQrAction a, IconData icon, String text, [Color? color]) => PopupMenuItem(
      value: a,
      child: Row(
        spacing: Spacing.sm,
        children: [
          Icon(icon, size: 18, color: color ?? c.foreground),
          Text(text, style: TextStyle(color: color ?? c.foreground)),
        ],
      ),
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(Radii.md)),
                child: Icon(LucideIcons.qrCode, size: 20, color: c.primary),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(title, variant: TextVariant.subheading, maxLines: 2),
                    if (title != code.scope) AppText(code.scope, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                    AppText(dates, variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              ),
              AppBadge(label: code.isActive ? 'Active' : 'Inactive', tone: code.isActive ? BadgeTone.success : BadgeTone.neutral),
            ],
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppButton(
                title: 'Print',
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                loading: busy,
                onPressed: onPrint,
                icon: Icon(LucideIcons.printer, size: 16, color: c.foreground),
              ),
              AppButton(
                title: 'Share PDF',
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                disabled: busy,
                onPressed: onShare,
                icon: Icon(LucideIcons.share2, size: 16, color: c.foreground),
              ),
              PopupMenuButton<ClassQrAction>(
                tooltip: 'More actions',
                enabled: !busy,
                onSelected: onAction,
                icon: Icon(LucideIcons.ellipsisVertical, color: c.foreground),
                itemBuilder: (_) => [
                  item(ClassQrAction.rotate, LucideIcons.rotateCw, 'Regenerate secret'),
                  item(ClassQrAction.toggle, code.isActive ? LucideIcons.powerOff : LucideIcons.power, code.isActive ? 'Deactivate' : 'Activate'),
                  item(ClassQrAction.delete, LucideIcons.trash2, 'Delete', c.destructive),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One line of the check-in log: who, where, when, and whether it was a scan or a QR-verified save.
class ClassQrCheckinRow extends ConsumerWidget {
  final ClassQrCheckin checkin;
  const ClassQrCheckinRow({super.key, required this.checkin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(checkin.scanned ? LucideIcons.scanQrCode : LucideIcons.save, size: 18, color: c.mutedForeground),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                AppText(checkin.tutorName, variant: TextVariant.label, maxLines: 1),
                AppText(checkin.where, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                AppText('${checkin.when} · ${checkin.scanned ? 'Scanned QR' : 'Saved attendance'}', variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateSheet extends HookConsumerWidget {
  final List<QrBatch> batches;
  const _CreateSheet({required this.batches});

  static const _centre = 'all';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = useState(_centre);
    final label = useTextEditingController(text: 'Whole centre');
    String auto(String v) => v == _centre ? 'Whole centre' : batches.firstWhere((b) => b.id == v, orElse: () => (id: v, name: 'Batch')).name;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String>(
          label: 'QR for',
          placeholder: 'Pick a batch',
          value: target.value,
          searchable: batches.length > 8,
          options: [
            const SelectOption(value: _centre, label: 'Whole centre (all batches)', description: 'Works for every batch the scanning tutor teaches'),
            for (final b in batches) SelectOption(value: b.id, label: b.name),
          ],
          onChanged: (v) {
            // Keep a label the admin typed; replace one that was only the previous auto-fill.
            if (label.text.trim().isEmpty || label.text == auto(target.value)) label.text = auto(v);
            target.value = v;
          },
        ),
        AppInput(label: 'Label', controller: label, maxLength: 120, hint: 'Printed under the batch name, e.g. "Room 2 door".'),
        AppButton(
          title: 'Create QR code',
          fullWidth: true,
          icon: const Icon(LucideIcons.qrCode, size: 18, color: Palette.white),
          onPressed: () {
            final text = label.text.trim();
            Navigator.of(context).pop((batchId: target.value == _centre ? null : target.value, label: text.isEmpty ? auto(target.value) : text));
          },
        ),
      ],
    );
  }
}
