import React, { useCallback, useEffect, useRef, useState } from 'react'
import { AppState, BackHandler, StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { Image } from 'expo-image'
import { Fingerprint, LogOut, ScanFace, ShieldCheck } from 'lucide-react-native'
import { useAuth } from '../../auth/AuthProvider'
import { authenticateBiometric, BIOMETRIC_RELOCK_MS, getBiometricInfo, isBiometricLockEnabled, markBiometricPromptShown, setBiometricLockEnabled, wasBiometricPromptShown, type BiometricInfo } from '../../lib/biometrics'
import { haptics } from '../../lib/haptics'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { Button, Sheet, Text, useToast } from '../ui'

/**
 * App lock overlay. When the user enabled biometric unlock, the signed-in UI is covered
 * on cold start and whenever the app returns after BIOMETRIC_RELOCK_MS in the background.
 * Also offers the one-time "Enable biometric unlock?" sheet right after sign-in.
 */
export function BiometricGate({ children }: { children: React.ReactNode }) {
  const { session, signOut } = useAuth()
  const toast = useToast()
  const [info, setInfo] = useState<BiometricInfo>({ available: false, label: 'Biometrics' })
  const [enabled, setEnabled] = useState<boolean | null>(null)
  const [locked, setLocked] = useState(false)
  const [authing, setAuthing] = useState(false)
  const [offer, setOffer] = useState(false)
  const backgroundedAt = useRef<number | null>(null)
  const coldStart = useRef(true)

  // Load hardware availability + preference.
  useEffect(() => {
    ;(async () => {
      const [i, on] = await Promise.all([getBiometricInfo(), isBiometricLockEnabled()])
      setInfo(i)
      setEnabled(on)
    })()
  }, [])

  // Cold start with a persisted session + lock enabled → locked.
  useEffect(() => {
    if (enabled === null) return
    if (session && enabled && info.available && coldStart.current) setLocked(true)
    if (session) coldStart.current = false
  }, [session, enabled, info.available])

  // Re-lock after long background.
  useEffect(() => {
    const sub = AppState.addEventListener('change', (state) => {
      if (state === 'background' || state === 'inactive') {
        if (backgroundedAt.current === null) backgroundedAt.current = Date.now()
        return
      }
      if (state === 'active' && backgroundedAt.current !== null) {
        const away = Date.now() - backgroundedAt.current
        backgroundedAt.current = null
        if (session && enabled && info.available && away >= BIOMETRIC_RELOCK_MS) setLocked(true)
      }
    })
    return () => sub.remove()
  }, [session, enabled, info.available])

  // Signed out → never locked; also clear offer.
  useEffect(() => {
    if (!session) { setLocked(false); setOffer(false) }
  }, [session])

  // One-time opt-in offer after the first sign-in on this device.
  useEffect(() => {
    if (!session || enabled === null || enabled || !info.available) return
    let timer: ReturnType<typeof setTimeout> | undefined
    wasBiometricPromptShown().then((asked) => {
      if (!asked) timer = setTimeout(() => setOffer(true), 1500)
    })
    return () => { if (timer) clearTimeout(timer) }
  }, [session, enabled, info.available])

  const authingRef = useRef(false)

  const unlock = useCallback(async () => {
    if (authingRef.current) return
    authingRef.current = true
    setAuthing(true)
    try {
      const r = await authenticateBiometric()
      if (r.success) {
        haptics.successPattern()
        setLocked(false)
      } else if (r.error && !['user_cancel', 'system_cancel', 'app_cancel'].includes(r.error)) {
        haptics.errorPattern()
      }
    } finally {
      authingRef.current = false
      setAuthing(false)
    }
  }, [])

  // Auto-prompt once as soon as the lock screen appears; do not loop on cancel.
  const prevLocked = useRef(false)
  useEffect(() => {
    if (locked && !prevLocked.current) {
      unlock()
    }
    prevLocked.current = locked
  }, [locked, unlock])

  // Prevent hardware back button from dismissing beneath the lock screen
  useEffect(() => {
    if (!locked) return
    const sub = BackHandler.addEventListener('hardwareBackPress', () => true)
    return () => sub.remove()
  }, [locked])

  const enableFromOffer = async () => {
    await markBiometricPromptShown()
    const r = await authenticateBiometric(`Enable ${info.label} unlock`)
    if (!r.success) { setOffer(false); return }
    await setBiometricLockEnabled(true)
    setEnabled(true)
    setOffer(false)
    toast.success(`${info.label} unlock enabled`, 'You can turn it off any time from Profile.')
  }
  const declineOffer = async () => {
    await markBiometricPromptShown()
    setOffer(false)
  }

  return (
    <>
      {children}
      {locked ? <LockScreen info={info} authing={authing} onUnlock={unlock} onSignOut={async () => { setLocked(false); await signOut() }} /> : null}
      <Sheet visible={offer && !locked} onClose={declineOffer} title={`Unlock with ${info.label}?`} subtitle="Skip typing your password when you come back to the app.">
        <View style={styles.offerRow}>
          <View style={[styles.iconChip, { backgroundColor: palette.indigo[600] }]}><ShieldCheck size={22} color="#fff" /></View>
          <Text variant="caption" tone="muted" style={{ flex: 1 }}>Your sign-in stays on this device. The app will ask for {info.label} when it reopens after a while.</Text>
        </View>
        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <Button title="Not now" variant="outline" onPress={declineOffer} style={{ flex: 1 }} />
          <Button title="Enable" onPress={enableFromOffer} style={{ flex: 1 }} />
        </View>
      </Sheet>
    </>
  )
}

function LockScreen({ info, authing, onUnlock, onSignOut }: { info: BiometricInfo; authing: boolean; onUnlock: () => void; onSignOut: () => void }) {
  const { colors, isDark } = useTheme()
  const insets = useSafeAreaInsets()
  const Icon = info.label.startsWith('Face') ? ScanFace : Fingerprint
  return (
    <View style={[StyleSheet.absoluteFill, styles.lock, { backgroundColor: colors.background, paddingTop: insets.top + spacing.xxl, paddingBottom: insets.bottom + spacing.xxl }]} accessibilityViewIsModal>
      <View style={{ alignItems: 'center' }}>
        <Image source={require('../../../assets/icon.png')} style={styles.logo} contentFit="contain" />
        <Text variant="title" style={{ marginTop: spacing.lg }}>SVR Tuition</Text>
        <Text variant="caption" tone="muted">Locked</Text>
      </View>
      <View style={[styles.card, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
        <View style={[styles.iconChip, { width: 64, height: 64, borderRadius: 32, backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50] }]}>
          <Icon size={32} color={palette.indigo[isDark ? 400 : 600]} />
        </View>
        <Text variant="heading" style={{ textAlign: 'center' }}>Unlock with {info.label}</Text>
        <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Confirm it is you to continue to your dashboard.</Text>
        <Button title={authing ? 'Waiting…' : `Use ${info.label}`} loading={authing} onPress={onUnlock} fullWidth icon={<Icon size={18} color="#fff" />} />
      </View>
      <Button title="Sign out and use password" variant="ghost" onPress={onSignOut} icon={<LogOut size={16} color={colors.primary} />} />
    </View>
  )
}

const styles = StyleSheet.create({
  lock: { zIndex: 2000, elevation: 20, alignItems: 'center', justifyContent: 'space-between', padding: spacing.xxl },
  logo: { width: 88, height: 88, borderRadius: 22 },
  card: { width: '100%', maxWidth: 380, alignItems: 'center', gap: spacing.md, padding: spacing.xxl, borderRadius: radius.xxl, borderWidth: 1 },
  iconChip: { width: 44, height: 44, borderRadius: radius.lg, alignItems: 'center', justifyContent: 'center' },
  offerRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
})
