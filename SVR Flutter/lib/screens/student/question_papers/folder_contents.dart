import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../hooks/use_windowed.dart';
import '../../../lib/files.dart';
import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'illustrations.dart';
import 'qp_data.dart';

typedef DownloadProgress = ({int current, int total});

Widget _sectionIcon(bool isDark, Color lightBg, Color darkBg, Color lightBorder, Color darkBorder, Widget icon) => Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: isDark ? darkBg : lightBg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: isDark ? darkBorder : lightBorder),
      ),
      child: Center(child: icon),
    );

Widget _sectionTitle(String text, Color color) => AppText(text, fontSize: 11, fontWeight: FontWeight.w800, color: color, style: const TextStyle(letterSpacing: 0.8));

/// "SUBFOLDERS (n)" section: amber 3D folder cards, a page at a time like the files below them (a Drive
/// folder can hold a subfolder per chapter per subject). [subfolders] must be referentially stable.
class SubfoldersSection extends HookConsumerWidget {
  final List<DriveFolder> subfolders;
  final void Function(DriveFolder f) onOpen;
  const SubfoldersSection({super.key, required this.subfolders, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final windowed = useWindowed(subfolders);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            spacing: 6,
            children: [
              _sectionIcon(isDark, Palette.amber[50]!, const Color.fromRGBO(245, 158, 11, 0.15), Palette.amber[200]!, const Color.fromRGBO(245, 158, 11, 0.3), Icon(LucideIcons.folder, size: 13, color: Palette.amber[600])),
              _sectionTitle('SUBFOLDERS (${subfolders.length})', c.mutedForeground),
            ],
          ),
        ),
        for (final sf in windowed.visible)
          Tap(
            key: ValueKey(sf.id),
            onTap: () => onOpen(sf),
            semanticsLabel: '${sf.name}, subfolder',
            child: GlowCard(
              color: c.card,
              borderColor: isDark ? c.cardBorder : Palette.slate[200]!,
              orbs: [AmbientOrb(color: Palette.amber[500]!, opacity: isDark ? 0.12 : 0.08, size: 90, top: -10, right: -10)],
              child: Row(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: isDark ? const Color.fromRGBO(245, 158, 11, 0.14) : const Color(0xfffffbeb),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!),
                      boxShadow: shadows ? Shadows.card : null,
                    ),
                    alignment: Alignment.center,
                    child: subfolderSvg(28),
                  ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      spacing: Spacing.xs,
                      children: [
                        Flexible(child: AppText(sf.name, fontSize: 14, fontWeight: FontWeight.w900, color: c.foreground, maxLines: 1, style: const TextStyle(letterSpacing: -0.1))),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : Palette.amber[50],
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!),
                          ),
                          child: AppText('SUBFOLDER', fontSize: 8.5, fontWeight: FontWeight.w800, color: Palette.amber[isDark ? 400 : 700], style: const TextStyle(letterSpacing: 0.5)),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50], borderRadius: BorderRadius.circular(11)),
                    child: Icon(LucideIcons.chevronRight, size: 17, color: Palette.amber[isDark ? 400 : 600]),
                  ),
                ],
              ),
            ),
          ),
        ShowMore(remaining: windowed.remaining, pageSize: windowed.pageSize, onTap: windowed.showMore),
      ],
    );
  }
}

/// "DOCUMENTS & PAPERS (n)" section: batch toolbar (Cancel / ZIP / Download All), progress card, file cards.
/// Lives inside the screen's scroll column, so long Drive folders are paged with "Show more" rather than
/// mounting every card at once. [files] must be referentially stable (memoised by the caller).
class FilesSection extends HookConsumerWidget {
  final List<DriveFile> files;
  final DownloadProgress? progress;
  final VoidCallback onCancel;
  final VoidCallback onZip;
  final VoidCallback onDownloadAll;
  final void Function(DriveFile f) onDownload;

  /// Extra toolbar action ("Save all for offline"); null = none.
  final Widget? offlineAction;
  const FilesSection({
    super.key,
    this.offlineAction,
    required this.files,
    required this.progress,
    required this.onCancel,
    required this.onZip,
    required this.onDownloadAll,
    required this.onDownload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final windowed = useWindowed(files);
    final p = progress;
    final pct = p == null || p.total <= 0 ? 0.0 : p.current / p.total;

    Widget actionBtn({required VoidCallback onTap, required String label, required Color bg, required Color border, required Widget icon}) => Tap(
          onTap: onTap,
          semanticsLabel: label,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: border), boxShadow: shadows ? Shadows.card : null),
            child: Center(child: icon),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        // Batch Action Toolbar
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Spacing.xs,
          runSpacing: Spacing.xs,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                _sectionIcon(isDark, Palette.blue[50]!, const Color.fromRGBO(59, 130, 246, 0.15), Palette.blue[200]!, const Color.fromRGBO(59, 130, 246, 0.3), Icon(LucideIcons.fileText, size: 13, color: Palette.blue[600])),
                _sectionTitle('DOCUMENTS & PAPERS (${files.length})', c.mutedForeground),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (p != null) AppButton(title: 'Cancel', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onCancel),
                AppButton(title: 'ZIP', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onZip, disabled: p != null, icon: Icon(LucideIcons.archive, size: 13, color: c.foreground)),
                AppButton(
                  title: p != null ? 'Saving ${p.current}/${p.total}...' : 'Download All',
                  size: ButtonSize.sm,
                  onPressed: onDownloadAll,
                  disabled: p != null,
                  color: Palette.blue[600],
                  icon: const Icon(LucideIcons.download, size: 13, color: Palette.white),
                ),
              ],
            ),
          ],
        ),

        ?offlineAction,

        // Active Download Progress Card
        if (p != null)
          Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: BorderRadius.circular(Radii.xl),
              border: Border.all(color: Palette.blue[isDark ? 500 : 400]!),
              boxShadow: shadows ? Shadows.card : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Icon(LucideIcons.download, size: 14, color: Palette.blue[600]),
                    Expanded(child: AppText('Saving ${p.current} of ${p.total} documents...', fontSize: 12, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 2)),
                    AppText('${(pct * 100).round()}%', fontSize: 12, fontWeight: FontWeight.w900, color: Palette.blue[isDark ? 400 : 600]),
                  ],
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: Container(
                    height: 6,
                    color: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.slate[200],
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: pct.clamp(0, 1),
                      child: Container(decoration: BoxDecoration(color: Palette.blue[600], borderRadius: BorderRadius.circular(3))),
                    ),
                  ),
                ),
              ],
            ),
          ),

        // Individual File Cards
        Reveal(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              for (final file in windowed.visible)
                () {
                  final t = fileType(file.mimeType);
                  return GlowCard(
                    key: ValueKey(file.id),
                    color: c.card,
                    borderColor: isDark ? c.cardBorder : Palette.slate[200]!,
                    orbs: [AmbientOrb(color: t.glow, opacity: isDark ? 0.12 : 0.07, size: 90, top: -10, right: -10)],
                    child: Row(
                      spacing: Spacing.md,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(15), border: Border.all(color: t.border), boxShadow: shadows ? Shadows.card : null),
                          alignment: Alignment.center,
                          child: file3DSvg(file.mimeType, 28),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              AppText(file.name, fontSize: 13.5, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 2, style: const TextStyle(letterSpacing: -0.1, height: 18 / 13.5)),
                              Wrap(
                                spacing: 5,
                                runSpacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(Radii.sm), border: Border.all(color: t.border)),
                                    child: AppText(t.label, fontSize: 9, fontWeight: FontWeight.w800, color: t.color, style: const TextStyle(letterSpacing: 0.4)),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
                                      borderRadius: BorderRadius.circular(Radii.sm),
                                      border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
                                    ),
                                    child: AppText('.${t.ext}', fontSize: 9, fontWeight: FontWeight.w700, color: c.mutedForeground),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            actionBtn(
                              onTap: () => openExternal(file.webViewLink, context: context),
                              label: 'View ${file.name}',
                              bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.15) : Palette.blue[50]!,
                              border: isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!,
                              icon: Icon(LucideIcons.eye, size: 16, color: Palette.blue[isDark ? 300 : 600]),
                            ),
                            actionBtn(
                              onTap: () => onDownload(file),
                              label: 'Download ${file.name}',
                              bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50]!,
                              border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!,
                              icon: Icon(LucideIcons.download, size: 16, color: Palette.emerald[isDark ? 400 : 600]),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }(),
              ShowMore(remaining: windowed.remaining, pageSize: windowed.pageSize, onTap: windowed.showMore),
            ],
          ),
        ),
      ],
    );
  }
}

/// Dedicated empty-directory state ("Folder is Empty" / "Subfolder is Empty").
class EmptyDirectoryCard extends ConsumerWidget {
  final bool isSubfolder;
  final String folderName;
  final String? parentName;
  final String search;
  final VoidCallback onUp;
  const EmptyDirectoryCard({super.key, required this.isSubfolder, required this.folderName, this.parentName, required this.search, required this.onUp});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return GlowCard(
      color: c.card,
      borderColor: isDark ? c.cardBorder : Palette.slate[200]!,
      padding: const EdgeInsets.all(Spacing.xxl),
      margin: const EdgeInsets.symmetric(vertical: Spacing.md),
      child: Column(
        spacing: Spacing.sm,
        children: [
          Container(
            width: 64,
            height: 64,
            margin: const EdgeInsets.only(bottom: 4),
            decoration: BoxDecoration(
              color: isDark ? const Color.fromRGBO(245, 158, 11, 0.14) : const Color(0xfffffbeb),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!),
            ),
            alignment: Alignment.center,
            child: isSubfolder ? subfolderSvg(36) : miniFolderSvg(36),
          ),
          AppText(isSubfolder ? 'Subfolder is Empty' : 'Folder is Empty', fontSize: 16, fontWeight: FontWeight.w900, color: c.foreground, style: const TextStyle(letterSpacing: -0.2)),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: AppText(
              search.isNotEmpty ? 'No documents or subfolders match "$search".' : 'No question papers or subfolders found inside "$folderName".',
              fontSize: 12,
              color: c.mutedForeground,
              textAlign: TextAlign.center,
              style: const TextStyle(height: 17 / 12),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Tap(
              semanticsLabel: isSubfolder ? 'Up to $parentName' : 'Back to All Collections',
              onTap: onUp,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: Palette.blue[600], borderRadius: BorderRadius.circular(Radii.xl)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    const Icon(LucideIcons.cornerLeftUp, size: 15, color: Palette.white),
                    AppText(isSubfolder ? 'Up to "$parentName"' : 'Back to All Collections', fontSize: 12, fontWeight: FontWeight.w800, color: Palette.white),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
