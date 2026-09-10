import * as LocalAuthentication from 'expo-local-authentication'
import { storage } from './storage'

/**
 * Biometric app lock (Face ID / fingerprint / device PIN fallback).
 * The Supabase session stays persisted; this only gates access to the UI
 * on cold start and after the app has been in the background for a while.
 */
const K_ENABLED = 'svr:biometric-lock'
const K_ASKED = 'svr:biometric-asked'

/** Re-lock when the app was backgrounded longer than this. */
export const BIOMETRIC_RELOCK_MS = 2 * 60 * 1000

export type BiometricInfo = { available: boolean; label: string }

export async function getBiometricInfo(): Promise<BiometricInfo> {
  try {
    const [hardware, enrolled, types] = await Promise.all([
      LocalAuthentication.hasHardwareAsync(),
      LocalAuthentication.isEnrolledAsync(),
      LocalAuthentication.supportedAuthenticationTypesAsync(),
    ])
    if (!hardware || !enrolled) return { available: false, label: 'Biometrics' }
    const face = types.includes(LocalAuthentication.AuthenticationType.FACIAL_RECOGNITION)
    const finger = types.includes(LocalAuthentication.AuthenticationType.FINGERPRINT)
    const label = face && finger ? 'Face or Fingerprint' : face ? 'Face ID' : finger ? 'Fingerprint' : 'Biometrics'
    return { available: true, label }
  } catch {
    return { available: false, label: 'Biometrics' }
  }
}

export const isBiometricLockEnabled = () => storage.getJSON<boolean>(K_ENABLED, false)
export const setBiometricLockEnabled = (on: boolean) => storage.setJSON(K_ENABLED, on)
export const wasBiometricPromptShown = () => storage.getJSON<boolean>(K_ASKED, false)
export const markBiometricPromptShown = () => storage.setJSON(K_ASKED, true)

/** Prompt the OS biometric sheet; device passcode is allowed as fallback. */
export async function authenticateBiometric(promptMessage = 'Unlock SVR Tuition'): Promise<{ success: boolean; error?: string }> {
  try {
    const result = await LocalAuthentication.authenticateAsync({
      promptMessage,
      cancelLabel: 'Cancel',
      fallbackLabel: 'Use device passcode',
      disableDeviceFallback: false,
    })
    if (result.success) return { success: true }
    return { success: false, error: result.error }
  } catch (e: any) {
    return { success: false, error: e?.message || 'unknown' }
  }
}
