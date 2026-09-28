import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../lib/class_qr.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// How the roster starts once the tutor picks a mode; a row tap then toggles present / absent.
enum MarkMode {
  /// Everyone present (approved leave keeps its status); tap the absentees.
  allPresent,

  /// Everyone absent; tap the students who came.
  selectPresent,
}

/// Top of the tutor attendance screen: the optional "Scan class QR" / "Mark without QR" choice, or the result banner
/// once a scan covers the open batch + date (green = verified by the server, amber = scanned offline, checked when
/// the save syncs). The QR is never a gate: marking and saving work without it.
class ClassQrCard extends HookConsumerWidget {
  final ScannedClassQr? scan;
  /// Checking a scan with the server.
  final bool busy;
  final VoidCallback onScan;
  const ClassQrCard({super.key, this.scan, this.busy = false, required this.onScan});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    // "Mark without QR" folds the card to one line for the rest of the visit; the scan stays one tap away.
    final withoutQr = useState(false);
    final s = scan;
    if (s == null) {
      final scanBtn = AppButton(
        title: 'Scan class QR',
        size: ButtonSize.sm,
        variant: withoutQr.value ? ButtonVariant.outline : ButtonVariant.primary,
        loading: busy,
        onPressed: onScan,
        icon: Icon(LucideIcons.scanQrCode, size: 16, color: withoutQr.value ? c.foreground : Palette.white),
      );
      if (withoutQr.value) {
        return AppCard(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            children: [
              Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                Icon(LucideIcons.clipboardCheck, size: 16, color: c.mutedForeground),
                const AppText('Marking without QR', variant: TextVariant.small, tone: TextTone.muted),
              ]),
              scanBtn,
            ],
          ),
        );
      }
      return AppCard(
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(LucideIcons.scanQrCode, size: 20, color: c.primary),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText('Class QR · optional', variant: TextVariant.label),
                      AppText("Scan your centre's printed code, or mark without it.", variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ),
              ],
            ),
            // Side by side when they fit; stacked at 320 dp with large text.
            LayoutBuilder(
              builder: (context, box) {
                final without = AppButton(title: 'Mark without QR', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => withoutQr.value = true);
                if (box.maxWidth < 300) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [scanBtn, without]);
                return Row(spacing: Spacing.sm, children: [Expanded(child: scanBtn), Expanded(child: without)]);
              },
            ),
          ],
        ),
      );
    }
    final isDark = ref.watch(isDarkProvider);
    final tone = s.verified ? Palette.green : Palette.amber;
    final fg = isDark ? tone[400]! : tone[700]!;
    return AppCard(
      color: isDark ? tone[500]!.withValues(alpha: 0.12) : tone[50],
      borderColor: isDark ? tone[500]!.withValues(alpha: 0.4) : tone[200],
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(s.verified ? LucideIcons.shieldCheck : LucideIcons.cloudOff, size: 22, color: fg),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Semantics(liveRegion: true, child: AppText(s.verified ? 'QR verified' : 'QR scanned offline', variant: TextVariant.label, color: fg)),
                AppText(s.label, variant: TextVariant.caption, maxLines: 2),
                AppText(s.verified ? 'Mark attendance below, then Save.' : 'It is checked when attendance syncs.', variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
          AppIconButton(
            label: 'Scan again',
            onPressed: busy ? null : onScan,
            icon: busy
                ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                : Icon(LucideIcons.scanQrCode, size: 20, color: fg),
          ),
        ],
      ),
    );
  }
}

/// Segmented "how to mark" switch at the top of the roster. [mode] stays null until the tutor picks one, so
/// opening a saved sheet never rewrites it.
class AttendanceModeSwitch extends ConsumerWidget {
  final MarkMode? mode;
  final int onLeaveCount;
  final ValueChanged<MarkMode> onChanged;
  const AttendanceModeSwitch({super.key, required this.mode, required this.onLeaveCount, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leave = onLeaveCount > 0 ? ' except $onLeaveCount on approved leave' : '';
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          // Scrollable: both labels stay whole at 320 dp with large text instead of ellipsizing.
          Segmented<MarkMode?>(
            value: mode,
            scrollable: true,
            onChanged: (m) => onChanged(m!),
            options: const [
              SegmentOption(value: MarkMode.allPresent, label: 'All present except…'),
              SegmentOption(value: MarkMode.selectPresent, label: 'Select present'),
            ],
          ),
          AppText(
            switch (mode) {
              null => 'Start with everyone present and tap the absentees, or start with everyone absent and tap who came.',
              MarkMode.allPresent => 'Everyone is marked present$leave. Tap a student to mark absent, or the clock for late, then Save.',
              MarkMode.selectPresent => 'Everyone starts absent. Tap each student who is present, then Save.',
            },
            variant: TextVariant.caption,
            tone: TextTone.muted,
          ),
        ],
      ),
    );
  }
}

/// Full-screen camera for the printed class QR. Pops the first valid [ClassQr]; any other code shows
/// [notClassQrMessage] and scanning continues. Camera problems fall back to marking manually.
class ClassQrScannerPage extends HookConsumerWidget {
  const ClassQrScannerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // noDuplicates: a code held in view fires once, not every frame.
    final controller = useMemoized(() => MobileScannerController(detectionSpeed: DetectionSpeed.noDuplicates, formats: const [BarcodeFormat.qrCode]));
    useEffect(() => () => controller.dispose(), [controller]);
    final done = useRef(false);
    final rejected = useState(false);

    void onDetect(BarcodeCapture capture) {
      if (done.value) return;
      for (final b in capture.barcodes) {
        final qr = parseClassQr(b.rawValue);
        if (qr == null) continue;
        done.value = true; // first valid code wins
        haptics.mediumClick();
        Navigator.of(context).pop(qr);
        return;
      }
      if (!rejected.value) haptics.errorPattern();
      rejected.value = true;
    }

    final size = MediaQuery.sizeOf(context);
    final frame = math.min(size.width, size.height) * 0.65;
    return Scaffold(
      backgroundColor: Palette.black,
      appBar: AppBar(
        backgroundColor: Palette.black,
        foregroundColor: Palette.white,
        title: const Text('Scan class QR'),
        actions: [
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: controller,
            builder: (_, state, _) => state.torchState == TorchState.unavailable
                ? const SizedBox.shrink()
                : AppIconButton(
                    label: state.torchState == TorchState.on ? 'Turn torch off' : 'Turn torch on',
                    onPressed: controller.toggleTorch,
                    icon: Icon(state.torchState == TorchState.on ? LucideIcons.flashlightOff : LucideIcons.flashlight, size: 22, color: Palette.white),
                  ),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: controller, onDetect: onDetect, errorBuilder: (_, e) => _CameraError(error: e)),
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: controller,
            builder: (_, state, _) => state.error != null
                ? const SizedBox.shrink()
                : Stack(
                    children: [
                      IgnorePointer(
                        child: Center(
                          child: Container(
                            width: frame,
                            height: frame,
                            decoration: BoxDecoration(
                              border: Border.all(color: Palette.white.withValues(alpha: 0.85), width: 3),
                              borderRadius: BorderRadius.circular(Radii.xl),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: Spacing.lg,
                        right: Spacing.lg,
                        bottom: MediaQuery.paddingOf(context).bottom + Spacing.lg,
                        child: ClassQrScanHint(rejected: rejected.value),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Instruction under the camera; turns into [notClassQrMessage] after a code that is not a class QR.
class ClassQrScanHint extends StatelessWidget {
  final bool rejected;
  const ClassQrScanHint({super.key, required this.rejected});

  @override
  Widget build(BuildContext context) {
    final color = rejected ? Palette.amber[400]! : Palette.white;
    return Container(
      constraints: const BoxConstraints(minHeight: kTouchTarget),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
      decoration: BoxDecoration(color: Palette.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(Radii.lg)),
      child: Semantics(
        liveRegion: true,
        child: Row(
          spacing: Spacing.sm,
          children: [
            Icon(rejected ? LucideIcons.triangleAlert : LucideIcons.scanLine, size: 20, color: color),
            Expanded(
              child: AppText(rejected ? notClassQrMessage : 'Point the camera at the class QR your centre printed.', variant: TextVariant.label, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraError extends StatelessWidget {
  final MobileScannerException error;
  const _CameraError({required this.error});

  @override
  Widget build(BuildContext context) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return ColoredBox(
      color: Palette.slate[900]!,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Spacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: Spacing.sm,
            children: [
              const Icon(LucideIcons.cameraOff, size: 28, color: Palette.white),
              AppText(denied ? 'Camera permission denied' : 'Camera unavailable', variant: TextVariant.label, color: Palette.white, textAlign: TextAlign.center),
              AppText(
                denied ? 'Allow camera access in Settings, or pick the batch and mark attendance manually.' : 'Close this and mark attendance manually on the roster.',
                variant: TextVariant.small,
                color: Palette.slate[300],
                textAlign: TextAlign.center,
              ),
              AppButton(title: 'Mark manually', size: ButtonSize.sm, variant: ButtonVariant.secondary, onPressed: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ),
    );
  }
}

/// Late-arrival quick picks (minutes). Anything else goes through the custom field (1–[maxLateMinutes]).
const lateMinuteChoices = [10, 30, 60, 120];
const maxLateMinutes = 600;

/// "10 min", "1 hr", "1 hr 30 min".
String formatLateMinutes(int m) => m < 60 ? '$m min' : (m % 60 == 0 ? '${m ~/ 60} hr' : '${m ~/ 60} hr ${m % 60} min');

/// Custom late minutes typed by the tutor: null when empty or outside 1..[maxLateMinutes].
int? parseLateMinutes(String input) {
  final v = int.tryParse(input.trim());
  return v == null || v < 1 || v > maxLateMinutes ? null : v;
}

/// Asks how late [studentName] arrived. Pops `(minutes: n)` for a pick, `(minutes: null)` for "late, time not noted",
/// nothing when dismissed.
Future<({int? minutes})?> showLateMinutesSheet(BuildContext context, {required String studentName, int? current}) =>
    showAppSheet<({int? minutes})>(context, title: 'Arrived late', subtitle: studentName, builder: (_) => LateMinutesSheet(current: current));

class LateMinutesSheet extends HookConsumerWidget {
  final int? current;
  const LateMinutesSheet({super.key, this.current});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final custom = useTextEditingController(text: current != null && !lateMinuteChoices.contains(current) ? '$current' : '');
    final error = useState<String?>(null);
    void pick(int? m) {
      haptics.selection();
      Navigator.of(context).pop((minutes: m));
    }

    void applyCustom() {
      final t = custom.text.trim();
      if (t.isEmpty) return pick(null);
      final m = parseLateMinutes(t);
      if (m == null) {
        error.value = 'Enter minutes between 1 and $maxLateMinutes';
        return;
      }
      pick(m);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            for (final m in lateMinuteChoices) AppChip(label: formatLateMinutes(m), selected: current == m, outline: true, color: Palette.amber[600], onTap: () => pick(m)),
          ],
        ),
        AppInput(
          label: 'Custom (minutes)',
          placeholder: 'e.g. 45',
          controller: custom,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 3,
          textInputAction: TextInputAction.done,
          onSubmitted: applyCustom,
          error: error.value,
          hint: 'Leave empty to mark late without a time.',
        ),
        AppButton(title: 'Mark late', color: Palette.amber[600], fullWidth: true, onPressed: applyCustom, icon: const Icon(LucideIcons.clock, size: 16, color: Palette.white)),
      ],
    );
  }
}
