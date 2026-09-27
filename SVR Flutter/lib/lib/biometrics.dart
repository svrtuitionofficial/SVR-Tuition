import 'package:local_auth/local_auth.dart';

import '../core/storage.dart';

/// Biometric app lock (Face ID / fingerprint / device PIN fallback).
/// The Supabase session stays persisted; this only gates access to the UI
/// on cold start and after the app has been in the background for a while.
const _kEnabled = 'svr:biometric-lock';
const _kAsked = 'svr:biometric-asked';

/// Re-lock when the app was backgrounded longer than this.
const biometricRelockMs = 2 * 60 * 1000;

class BiometricInfo {
  final bool available;
  final String label;
  const BiometricInfo({required this.available, required this.label});
}

class BiometricResult {
  final bool success;
  final String? error;
  const BiometricResult({required this.success, this.error});
}

final _auth = LocalAuthentication();

Future<BiometricInfo> getBiometricInfo() async {
  try {
    final hardware = await _auth.canCheckBiometrics;
    final types = await _auth.getAvailableBiometrics();
    final enrolled = types.isNotEmpty;
    if (!hardware || !enrolled) return const BiometricInfo(available: false, label: 'Biometrics');
    final face = types.contains(BiometricType.face);
    final finger = types.contains(BiometricType.fingerprint);
    final label = face && finger
        ? 'Face or Fingerprint'
        : face
            ? 'Face ID'
            : finger
                ? 'Fingerprint'
                : 'Biometrics';
    return BiometricInfo(available: true, label: label);
  } catch (_) {
    return const BiometricInfo(available: false, label: 'Biometrics');
  }
}

Future<bool> isBiometricLockEnabled() => Storage.getJSON<bool>(_kEnabled, false);
Future<void> setBiometricLockEnabled(bool on) => Storage.setJSON(_kEnabled, on);
Future<bool> wasBiometricPromptShown() => Storage.getJSON<bool>(_kAsked, false);
Future<void> markBiometricPromptShown() => Storage.setJSON(_kAsked, true);

/// Prompt the OS biometric sheet; device passcode is allowed as fallback.
Future<BiometricResult> authenticateBiometric([String promptMessage = 'Unlock SVR Tuition']) async {
  try {
    final ok = await _auth.authenticate(localizedReason: promptMessage, biometricOnly: false);
    return ok ? const BiometricResult(success: true) : const BiometricResult(success: false, error: 'not_authenticated');
  } on LocalAuthException catch (e) {
    return BiometricResult(success: false, error: e.code.name);
  } catch (e) {
    return BiometricResult(success: false, error: e.toString().isEmpty ? 'unknown' : e.toString());
  }
}
