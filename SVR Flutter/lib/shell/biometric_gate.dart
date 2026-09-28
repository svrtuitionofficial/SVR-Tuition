import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../auth/auth_provider.dart';
import '../lib/biometrics.dart';
import '../lib/device_profile.dart';
import '../lib/haptics.dart';
import '../navigation/router.dart' show rootNavigatorKey;
import '../lib/images.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

/// App lock overlay. When the user enabled biometric unlock, the signed-in UI is covered
/// on cold start and whenever the app returns after [biometricRelockMs] in the background.
/// Also offers the one-time "Enable biometric unlock?" sheet right after sign-in.
class BiometricGate extends ConsumerStatefulWidget {
  final Widget child;
  const BiometricGate({super.key, required this.child});

  @override
  ConsumerState<BiometricGate> createState() => _BiometricGateState();
}

const _cancelCodes = {'user_cancel', 'system_cancel', 'app_cancel', 'userCanceled', 'userCancel', 'systemCanceled', 'systemCancel'};

/// What to tell the user after a failed unlock (null for a cancel: they know what they did). The OS sheet
/// closes without a word on lockout or when the enrolled fingerprints were removed, which used to leave the
/// lock screen looking like the button did nothing.
String? biometricFailureMessage(String? code) {
  if (code == null || _cancelCodes.contains(code)) return null;
  final c = code.toLowerCase();
  // local_auth codes: temporaryLockout / biometricLockout; noBiometricsEnrolled / noCredentialsSet / noBiometricHardware.
  if (c.contains('lockout')) return 'Too many attempts. Use your device PIN, or sign out and use your password.';
  if (c.contains('enrolled') || c.contains('nocredentials') || c.contains('nobiometrichardware')) {
    return 'This phone has no fingerprint, face or screen lock set up any more. Sign out and use your password.';
  }
  return 'Could not confirm it is you. Try again, or sign out and use your password.';
}

class _BiometricGateState extends ConsumerState<BiometricGate> with WidgetsBindingObserver {
  BiometricInfo _info = const BiometricInfo(available: false, label: 'Biometrics');
  bool? _enabled;
  bool _locked = false;
  bool _authing = false;
  bool _authingFlag = false;
  String? _error;
  bool _offerOpen = false;
  int? _backgroundedAt;
  bool _coldStart = true;
  Timer? _offerTimer;

  bool get _hasSession => ref.read(sessionProvider) != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Load hardware availability + preference.
    Future.wait([getBiometricInfo(), isBiometricLockEnabled()]).then((r) {
      if (!mounted) return;
      setState(() {
        _info = r[0] as BiometricInfo;
        _enabled = r[1] as bool;
      });
      _evaluate();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _offerTimer?.cancel();
    super.dispose();
  }

  // Re-lock after long background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.hidden) {
      _backgroundedAt ??= DateTime.now().millisecondsSinceEpoch;
      return;
    }
    if (state == AppLifecycleState.resumed && _backgroundedAt != null) {
      final away = DateTime.now().millisecondsSinceEpoch - _backgroundedAt!;
      _backgroundedAt = null;
      if (_hasSession && _enabled == true && _info.available && away >= biometricRelockMs) _setLocked(true);
    }
  }

  // Prevent the hardware back button from dismissing beneath the lock screen.
  @override
  Future<bool> didPopRoute() async => _locked;

  /// Mirrors the RN session/enabled/available effects: cold-start lock, sign-out reset, one-time offer.
  void _evaluate() {
    if (_enabled == null) return;
    final session = _hasSession;
    if (session && _enabled! && _info.available && _coldStart) _setLocked(true);
    if (session) _coldStart = false;
    if (!session) {
      _setLocked(false);
      _offerTimer?.cancel();
      if (_offerOpen) rootNavigatorKey.currentState?.pop();
      return;
    }
    // One-time opt-in offer after the first sign-in on this device.
    if (_enabled! || !_info.available || _offerOpen) return;
    wasBiometricPromptShown().then((asked) {
      if (asked || !mounted) return;
      _offerTimer?.cancel();
      _offerTimer = Timer(const Duration(milliseconds: 1500), _showOffer);
    });
  }

  void _setLocked(bool v) {
    if (_locked == v) return;
    setState(() => _locked = v);
    // Auto-prompt once as soon as the lock screen appears; do not loop on cancel.
    if (v) _unlock();
  }

  Future<void> _unlock() async {
    if (_authingFlag) return;
    _authingFlag = true;
    setState(() {
      _authing = true;
      _error = null;
    });
    try {
      final r = await authenticateBiometric();
      if (r.success) {
        haptics.successPattern();
        _setLocked(false);
      } else if (r.error != null && !_cancelCodes.contains(r.error)) {
        haptics.errorPattern();
        if (mounted) setState(() => _error = biometricFailureMessage(r.error));
      }
    } finally {
      _authingFlag = false;
      if (mounted) setState(() => _authing = false);
    }
  }

  Future<void> _enableFromOffer() async {
    await markBiometricPromptShown();
    final r = await authenticateBiometric('Enable ${_info.label} unlock');
    if (!r.success) return;
    await setBiometricLockEnabled(true);
    if (mounted) setState(() => _enabled = true);
    ref.read(toastProvider).success('${_info.label} unlock enabled', 'You can turn it off any time from Profile.');
  }

  Future<void> _declineOffer() => markBiometricPromptShown();

  void _showOffer() {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !mounted || _locked || _offerOpen || !_hasSession) return;
    _offerOpen = true;
    var handled = false;
    showAppSheet<void>(
      ctx,
      title: 'Unlock with ${_info.label}?',
      subtitle: 'Skip typing your password when you come back to the app.',
      builder: (sheetCtx) => _OfferBody(
        label: _info.label,
        onEnable: () async {
          handled = true;
          await _enableFromOffer();
          if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
        },
        onDecline: () {
          handled = true;
          _declineOffer();
          Navigator.of(sheetCtx).pop();
        },
      ),
    ).whenComplete(() {
      _offerOpen = false;
      if (!handled) _declineOffer();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Signed in / out (user id, not the refreshing session object) drives lock + offer.
    ref.listen<String?>(authProvider.select((s) => s.session?.user.id), (_, _) => _evaluate());
    return Stack(
      children: [
        widget.child,
        if (_locked)
          Positioned.fill(
            child: BlockSemantics(
              child: BiometricLockScreen(
                info: _info,
                authing: _authing,
                error: _error,
                onUnlock: _unlock,
                onSignOut: () async {
                  _setLocked(false);
                  await ref.read(authProvider.notifier).signOut();
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _OfferBody extends StatelessWidget {
  final String label;
  final Future<void> Function() onEnable;
  final VoidCallback onDecline;
  const _OfferBody({required this.label, required this.onEnable, required this.onDecline});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: Palette.indigo[600], borderRadius: BorderRadius.circular(Radii.lg)),
                child: const Center(child: Icon(LucideIcons.shieldCheck, size: 22, color: Palette.white)),
              ),
              Expanded(
                child: AppText('Your sign-in stays on this device. The app will ask for $label when it reopens after a while.', variant: TextVariant.caption, tone: TextTone.muted),
              ),
            ],
          ),
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppButton(title: 'Not now', variant: ButtonVariant.outline, onPressed: onDecline)),
              Expanded(child: AppButton(title: 'Enable', onPressed: onEnable)),
            ],
          ),
        ],
      );
}

/// The lock screen itself (public for layout tests). Scrolls when the window is shorter than its content:
/// 320x568 at 1.6x text, a split-screen half, a landscape phone.
class BiometricLockScreen extends ConsumerWidget {
  final BiometricInfo info;
  final bool authing;
  final String? error;
  final VoidCallback onUnlock;
  final VoidCallback onSignOut;
  const BiometricLockScreen({super.key, required this.info, required this.authing, this.error, required this.onUnlock, required this.onSignOut});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final insets = MediaQuery.paddingOf(context);
    final icon = info.label.startsWith('Face') ? LucideIcons.scanFace : LucideIcons.fingerprintPattern;
    final padding = EdgeInsets.only(top: insets.top + Spacing.xxl, bottom: insets.bottom + Spacing.xxl, left: insets.left + Spacing.xxl, right: insets.right + Spacing.xxl);
    return Material(
      color: c.background,
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            // Tall windows keep the three blocks spread top / middle / bottom; short ones scroll.
            constraints: BoxConstraints(minHeight: (box.maxHeight - padding.vertical).clamp(0.0, double.infinity)),
            child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: Spacing.lg,
          children: [
            Column(
              children: [
                ClipRRect(borderRadius: BorderRadius.circular(22), child: Image.asset('assets/icon.png', width: 88, height: 88, fit: BoxFit.contain, cacheWidth: cacheWidthFor(context, 88))),
                const Padding(padding: EdgeInsets.only(top: Spacing.lg), child: AppText('SVR Tuition', variant: TextVariant.title)),
                const AppText('Locked', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxWidth: 380),
              padding: const EdgeInsets.all(Spacing.xxl),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(Radii.xxl),
                border: Border.all(color: c.cardBorder),
                boxShadow: shadows ? Shadows.card : null,
              ),
              child: Column(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50], shape: BoxShape.circle),
                    child: Center(child: Icon(icon, size: 32, color: isDark ? Palette.indigo[400] : Palette.indigo[600])),
                  ),
                  AppText('Unlock with ${info.label}', variant: TextVariant.heading, textAlign: TextAlign.center),
                  const AppText('Confirm it is you to continue to your dashboard.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                  if (error != null) Semantics(liveRegion: true, child: AppText(error!, variant: TextVariant.caption, tone: TextTone.destructive, textAlign: TextAlign.center)),
                  AppButton(
                    title: authing ? 'Waiting…' : 'Use ${info.label}',
                    loading: authing,
                    onPressed: onUnlock,
                    fullWidth: true,
                    icon: Icon(icon, size: 18, color: Palette.white),
                  ),
                ],
              ),
            ),
            AppButton(title: 'Sign out and use password', variant: ButtonVariant.ghost, onPressed: onSignOut, icon: Icon(LucideIcons.logOut, size: 16, color: c.primary)),
          ],
            ),
          ),
        ),
      ),
    );
  }
}
