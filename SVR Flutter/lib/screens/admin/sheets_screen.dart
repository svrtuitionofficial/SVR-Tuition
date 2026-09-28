import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/csv_export.dart';
import '../../lib/device_profile.dart';
import '../../lib/monitoring.dart';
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
  _Export(ExportType.attendance, 'Attendance', 'Full attendance records', Palette.teal[600]!, LucideIcons.clipboardCheck),
  _Export(ExportType.payments, 'Payments', 'All fee payment records', Palette.orange[600]!, LucideIcons.creditCard),
  _Export(ExportType.marks, 'Results', 'Exam scores and percentages', Palette.indigo[600]!, LucideIcons.graduationCap),
  _Export(ExportType.analytics, 'Analytics', 'Daily performance metrics', Palette.indigo[500]!, LucideIcons.chartColumn),
];

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Port of `screens/admin/SheetsScreen.tsx`.
class AdminSheetsScreen extends HookConsumerWidget {
  const AdminSheetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final exporting = useState<ExportType?>(null);
    final exportingAll = useState(false);
    final exported = useState<Set<ExportType>>(const {});
    // Rows fetched by the running export (pages of 1000), shown on its card.
    final progress = useState(0);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    ExportOptions track() {
      progress.value = 0;
      return ExportOptions(onProgress: (n) {
        if (context.mounted) progress.value = n;
      });
    }

    Future<void> runExport(ExportType type) async {
      exporting.value = type;
      try {
        // A dismissed share sheet is not an export: don't tick the card or claim success.
        if (await exportData(type, track())) {
          exported.value = {...exported.value, type};
          toast.success('${_cap(type.name)} exported successfully');
        } else {
          toast.info('${_cap(type.name)} export cancelled');
        }
      } catch (e, st) {
        captureException(e, stack: st);
        toast.error('Export failed. Please try again.');
      } finally {
        exporting.value = null;
      }
    }

    Future<void> exportAll() async {
      exportingAll.value = true;
      var done = 0;
      var failed = 0;
      for (final item in _exports) {
        try {
          exporting.value = item.type;
          if (await exportData(item.type, track())) {
            exported.value = {...exported.value, item.type};
            done++;
          } else {
            failed++;
          }
        } catch (e, st) {
          captureException(e, stack: st);
          failed++;
          toast.error('Failed to export ${item.type.name}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      exporting.value = null;
      exportingAll.value = false;
      // "All data exported" used to appear even when every single export had failed.
      if (failed == 0) {
        toast.success('All data exported');
      } else if (done == 0) {
        toast.error('No data was exported');
      } else {
        toast.info('$done of ${_exports.length} exports completed, $failed did not');
      }
    }

    final busy = exporting.value != null || exportingAll.value;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Export Data'),
      body: AppScreen(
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
                      AppText('Export Data', variant: TextVariant.title),
                      AppText('Download your data as CSV — open in Excel or Google Sheets', variant: TextVariant.caption, tone: TextTone.muted),
                    ],
                  ),
                ),
              ],
            ),
            AppButton(
              title: exportingAll.value ? 'Exporting…' : 'Export All',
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
                    return RepaintBoundary(
                      key: ValueKey(item.type),
                      child: Opacity(
                      opacity: busy && !isExporting ? 0.6 : 1,
                      child: Tap(
                        onTap: busy ? null : () => runExport(item.type),
                        scale: 1,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 150),
                          padding: const EdgeInsets.all(Spacing.lg),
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
                              AppText(item.label, variant: TextVariant.subheading),
                              AppText(item.description, variant: TextVariant.small, tone: TextTone.muted),
                              Container(
                                margin: const EdgeInsets.only(top: Spacing.sm),
                                padding: const EdgeInsets.only(top: Spacing.sm),
                                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
                                child: Row(
                                  spacing: 6,
                                  children: isExporting
                                      ? [
                                          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: item.color)),
                                          Flexible(child: AppText(progress.value > 0 ? 'Exporting… ${progress.value} rows' : 'Exporting…', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                                        ]
                                      : done
                                          ? [
                                              Icon(LucideIcons.circleCheckBig, size: 14, color: Palette.green[600]),
                                              AppText('Downloaded', variant: TextVariant.small, color: isDark ? Palette.emerald[400] : Palette.green[700]),
                                            ]
                                          : [
                                              Icon(LucideIcons.download, size: 14, color: c.mutedForeground),
                                              const AppText('Download CSV', variant: TextVariant.small, tone: TextTone.muted),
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
