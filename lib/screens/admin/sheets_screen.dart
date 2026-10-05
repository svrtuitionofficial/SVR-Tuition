import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/csv_export.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart' show perfProvider;
import '../../lib/haptics.dart';
import '../../lib/monitoring.dart';
import '../../lib/share.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class _Export {
  final ExportType type;
  final String label;
  final String description;
  final Color color;
  final IconData icon;
  const _Export(this.type, this.label, this.description, this.color, this.icon);
}

final _exports = <_Export>[
  _Export(ExportType.students, 'Students', 'All students with batch info', Palette.blue[600]!, LucideIcons.users),
  _Export(ExportType.tutors, 'Tutors', 'All tutors with batch assignments', Palette.emerald[600]!, LucideIcons.userCog),
  _Export(ExportType.attendance, 'Attendance', 'Attendance records', Palette.teal[600]!, LucideIcons.clipboardCheck),
  _Export(ExportType.payments, 'Payments', 'Fee payment records', Palette.orange[600]!, LucideIcons.creditCard),
  _Export(ExportType.marks, 'Results', 'Exam scores and percentages', Palette.indigo[600]!, LucideIcons.graduationCap),
  _Export(ExportType.analytics, 'Analytics', 'Daily performance metrics', Palette.indigo[500]!, LucideIcons.chartColumn),
];

enum ExportRange { all, thisMonth, last30, last90, custom }

const _rangeLabels = {ExportRange.all: 'All time', ExportRange.thisMonth: 'This month', ExportRange.last30: 'Last 30 days', ExportRange.last90: 'Last 90 days', ExportRange.custom: 'Custom'};

/// (from, to) YYYY-MM-DD for a preset in IST; null bounds = open-ended.
({String? from, String? to}) exportRangeDates(ExportRange r, {String? customFrom, String? customTo}) => switch (r) {
      ExportRange.all => (from: null, to: null),
      ExportRange.thisMonth => (from: getStartOfMonthIST(), to: getTodayIST()),
      ExportRange.last30 => (from: getDaysAgoIST(29), to: getTodayIST()),
      ExportRange.last90 => (from: getDaysAgoIST(89), to: getTodayIST()),
      ExportRange.custom => (from: customFrom, to: customTo),
    };

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Port of `screens/admin/SheetsScreen.tsx`, plus date-range / batch filters and a single combined share.
class AdminSheetsScreen extends HookConsumerWidget {
  const AdminSheetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final toast = ref.read(toastProvider);
    final exporting = useState<ExportType?>(null);
    final exportingAll = useState(false);
    final exported = useState<Set<ExportType>>(const {});
    final range = useState(ExportRange.all);
    final customFrom = useState<String?>(null);
    final customTo = useState<String?>(null);
    final batchId = useState<String>('');

    final batches = useAsyncData<List<Map<String, dynamic>>>(
      () => supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(1000),
      cacheKey: 'admin-export-batches',
      decode: (j) => [for (final b in j as List) Map<String, dynamic>.from(b as Map)],
    );

    final dates = exportRangeDates(range.value, customFrom: customFrom.value, customTo: customTo.value);
    final rangeError = range.value == ExportRange.custom && dates.from != null && dates.to != null && dates.from!.compareTo(dates.to!) > 0 ? 'Start date is after the end date' : null;
    final options = ExportOptions(dateFrom: dates.from, dateTo: dates.to, batchId: batchId.value.isEmpty ? null : batchId.value);
    final batchName = batchId.value.isEmpty ? null : batches.data?.where((b) => b['id'] == batchId.value).firstOrNull?['name'] as String?;

    /// What a filter actually changes for this export ('' = exports everything).
    String filterNote(ExportType t) => [
          if ((dates.from != null || dates.to != null) && exportSupportsDates.contains(t)) range.value == ExportRange.custom ? '${dates.from ?? '…'} → ${dates.to ?? '…'}' : _rangeLabels[range.value]!,
          if (batchName != null && exportSupportsBatch.contains(t)) batchName,
        ].join(' · ');

    bool blocked() {
      if (rangeError == null) return false;
      toast.error('Fix the date range first', rangeError);
      return true;
    }

    Future<void> runExport(ExportType type) async {
      if (blocked()) return;
      haptics.lightClick();
      exporting.value = type;
      try {
        // A dismissed share sheet is not an export: don't tick the card or claim success.
        final shared = await exportData(type, options);
        if (!context.mounted) return;
        if (shared) {
          exported.value = {...exported.value, type};
          toast.success('${_cap(type.name)} exported successfully');
        } else {
          toast.info('${_cap(type.name)} export cancelled');
        }
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Export failed. Please try again.');
      } finally {
        if (context.mounted) exporting.value = null;
      }
    }

    /// Builds every CSV, then ONE share sheet with all the files (was one share sheet per export).
    Future<void> exportAll() async {
      if (blocked()) return;
      haptics.lightClick();
      exportingAll.value = true;
      final files = <CsvFile>[];
      final built = <ExportType>{};
      final failed = <String>[];
      try {
        for (final item in _exports) {
          if (!context.mounted) return;
          exporting.value = item.type;
          try {
            files.add(await buildExport(item.type, options));
            built.add(item.type);
          } catch (e, st) {
            captureException(e, stack: st);
            failed.add(item.label);
          }
        }
        if (!context.mounted) return;
        exporting.value = null;
        if (files.isEmpty) {
          toast.error('No data was exported', 'Check your connection and try again.');
          return;
        }
        final shared = await shareTextFiles(files, 'text/csv', title: 'SVR exports ${getTodayIST()}');
        if (!context.mounted) return;
        if (!shared) {
          toast.info('Export cancelled');
        } else {
          exported.value = {...exported.value, ...built};
          failed.isEmpty ? toast.success('All ${files.length} files exported') : toast.info('${files.length} of ${_exports.length} files exported', 'Failed: ${failed.join(', ')}');
        }
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Export failed. Please try again.');
      } finally {
        if (context.mounted) {
          exporting.value = null;
          exportingAll.value = false;
        }
      }
    }

    final busy = exporting.value != null || exportingAll.value;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Export Data'),
      body: AppScreen(
        onRefresh: batches.refresh,
        refreshing: batches.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Row(
              spacing: Spacing.md,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: Palette.green[600], borderRadius: BorderRadius.circular(Radii.md)),
                  child: const Center(child: Icon(LucideIcons.fileSpreadsheet, size: 22, color: Palette.white)),
                ),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText('Export Data', variant: TextVariant.title, maxLines: 1),
                      AppText('Download your data as CSV — open in Excel or Google Sheets', variant: TextVariant.caption, tone: TextTone.muted),
                    ],
                  ),
                ),
              ],
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  const CardHeader(title: 'Filters', subtitle: 'Dates apply to Attendance, Payments and Analytics. Batch applies to Attendance and Results.'),
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      for (final r in ExportRange.values)
                        AppChip(
                          label: _rangeLabels[r]!,
                          selected: range.value == r,
                          onTap: busy
                              ? () {}
                              : () {
                                  haptics.selection();
                                  range.value = r;
                                },
                        ),
                    ],
                  ),
                  if (range.value == ExportRange.custom)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: DateField(label: 'From', value: customFrom.value, onChanged: (v) => customFrom.value = v, disabled: busy, error: rangeError)),
                        Expanded(child: DateField(label: 'To', value: customTo.value, onChanged: (v) => customTo.value = v, disabled: busy)),
                      ],
                    ),
                  AppSelect<String>(
                    label: 'Batch',
                    value: batchId.value,
                    searchable: true,
                    disabled: busy,
                    hint: batches.error != null && batches.data == null ? 'Could not load batches. Pull down to retry.' : null,
                    options: [
                      const SelectOption(value: '', label: 'All batches'),
                      for (final b in batches.data ?? const <Map<String, dynamic>>[]) SelectOption(value: '${b['id']}', label: '${b['name'] ?? 'Batch'}'),
                    ],
                    onChanged: (v) => batchId.value = v,
                  ),
                ],
              ),
            ),
            AppButton(
              title: exportingAll.value ? 'Preparing ${_exports.length} files…' : 'Export All (one share)',
              onPressed: exportAll,
              disabled: busy,
              loading: exportingAll.value,
              icon: const Icon(LucideIcons.download, size: 16, color: Palette.white),
              color: Palette.green[600],
              fullWidth: true,
            ),
            StatGrid(
              children: [
                for (final item in _exports)
                  () {
                    final isExporting = exporting.value == item.type;
                    final done = exported.value.contains(item.type);
                    final note = filterNote(item.type);
                    return RepaintBoundary(
                      key: ValueKey(item.type),
                      child: Semantics(
                        button: true,
                        label: 'Export ${item.label} as CSV${note.isEmpty ? '' : ', filtered: $note'}',
                        child: Tap(
                          onTap: busy ? null : () => runExport(item.type),
                          scale: 1,
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 150),
                            padding: const EdgeInsets.all(Spacing.lg),
                            // Idle tiles fade toward the card colour while another export runs: a tint, not an Opacity layer.
                            foregroundDecoration: busy && !isExporting ? BoxDecoration(color: c.card.withValues(alpha: 0.4), borderRadius: BorderRadius.circular(Radii.xl)) : null,
                            decoration: BoxDecoration(
                              color: c.card,
                              borderRadius: BorderRadius.circular(Radii.xl),
                              border: Border.all(color: c.cardBorder),
                              boxShadow: shadows ? Shadows.card : null,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 4,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(color: item.color, borderRadius: BorderRadius.circular(Radii.md)),
                                        child: Center(child: Icon(item.icon, size: 22, color: Palette.white)),
                                      ),
                                      if (done) Icon(LucideIcons.circleCheckBig, size: 20, color: Palette.green[600]),
                                    ],
                                  ),
                                ),
                                AppText(item.label, variant: TextVariant.subheading, maxLines: 1),
                                AppText(item.description, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                                if (note.isNotEmpty)
                                  Row(
                                    spacing: 4,
                                    children: [
                                      Icon(LucideIcons.funnel, size: 12, color: c.primary),
                                      Flexible(child: AppText(note, variant: TextVariant.small, color: c.primary, maxLines: 2)),
                                    ],
                                  ),
                                Container(
                                  margin: const EdgeInsets.only(top: Spacing.sm),
                                  padding: const EdgeInsets.only(top: Spacing.sm),
                                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
                                  child: Row(
                                    spacing: 6,
                                    children: isExporting
                                        ? [
                                            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: item.color)),
                                            const Flexible(child: AppText('Exporting…', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                                          ]
                                        : done
                                            ? [
                                                Icon(LucideIcons.circleCheckBig, size: 14, color: Palette.green[600]),
                                                Flexible(child: AppText('Downloaded', variant: TextVariant.small, color: isDark ? Palette.emerald[400] : Palette.green[700], maxLines: 1)),
                                              ]
                                            : [
                                                Icon(LucideIcons.download, size: 14, color: c.mutedForeground),
                                                const Flexible(child: AppText('Download CSV', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                                              ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }(),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
