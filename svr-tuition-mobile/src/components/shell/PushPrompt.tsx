import React, { useEffect, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { BellRing, Sparkles, X } from 'lucide-react-native'
import { useAuth } from '../../auth/AuthProvider'
import { useOnline } from '../../hooks/useOnline'
import { getPermissionStatus, saveSubscriptionToServer, subscribeToPush, syncPushRegistration } from '../../lib/push'
import { ensurePermission } from '../../lib/permissions'
import { storage } from '../../lib/storage'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { Button, IconButton, Text, useToast } from '../ui'

const K_SUBSCRIBED = 'svr-push-subscribed'
const K_DISMISSED_AT = 'svr-push-dismissed-at'
const COOLDOWN_24H_MS = 86_400_000
let sessionDismissed = false

/** Ported PushNotificationProvider soft-ask: 24h + per-session cooldown, silent sync when already granted. */
export function PushPrompt() {
  const { session } = useAuth()
  const online = useOnline()
  const insets = useSafeAreaInsets()
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [show, setShow] = useState(false)
  const [busy, setBusy] = useState(false)

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined
    ;(async () => {
      if (!session || !online) { setShow(false); return }
      const status = await getPermissionStatus()
      if (status === 'unsupported' || status === 'denied') return
      if (status === 'granted') { if (await syncPushRegistration()) await storage.setJSON(K_SUBSCRIBED, true); return }
      if (sessionDismissed) return
      const dismissedAt = await storage.getJSON<number>(K_DISMISSED_AT, 0)
      if (Date.now() - dismissedAt < COOLDOWN_24H_MS) return
      timer = setTimeout(() => setShow(true), 1000)
    })()
    return () => { if (timer) clearTimeout(timer) }
  }, [session, online])

  if (!show) return null

  const allow = async () => {
    setBusy(true)
    try {
      // Native prompt (Android 13+ / iOS); if previously blocked, offers "Open Settings" instead of failing silently.
      if (!(await ensurePermission('notifications'))) { await decline(); return }
      const token = await subscribeToPush()
      if (!token) { await decline(); return }
      const ok = await saveSubscriptionToServer(token)
      if (ok) {
        await storage.setJSON(K_SUBSCRIBED, true)
        toast.success('Notifications enabled!', 'You will receive updates for homework, exams, and attendance.')
      } else {
        toast.error('Failed to enable push notifications.')
      }
      setShow(false)
    } catch (e) {
      toast.error('Failed to enable push notifications.', e instanceof Error ? e.message : undefined)
    } finally {
      setBusy(false)
    }
  }
  const decline = async () => {
    sessionDismissed = true
    await storage.setJSON(K_DISMISSED_AT, Date.now())
    setShow(false)
  }

  return (
    <View pointerEvents="box-none" style={[styles.host, { bottom: insets.bottom + 72 }]}>
      <View style={[styles.card, shadow.raised, { backgroundColor: colors.card, borderColor: isDark ? palette.indigo[700] : palette.indigo[200] }]}>
        <View style={styles.row}>
          <View style={styles.iconChip}><BellRing size={22} color="#fff" /></View>
          <View style={{ flex: 1 }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Sparkles size={14} color={palette.indigo[500]} />
              <Text variant="label">Enable Notifications</Text>
            </View>
            <Text variant="small" tone="muted">Get instant alerts for homework, test papers, attendance and fee updates.</Text>
          </View>
          <IconButton label="Close" onPress={decline} size={32}><X size={16} color={colors.mutedForeground} /></IconButton>
        </View>
        <View style={[styles.row, { marginTop: spacing.md }]}>
          <Button title={busy ? 'Enabling...' : 'Allow'} loading={busy} onPress={allow} style={{ flex: 1 }} size="sm" />
          <Button title="Don't Allow" variant="secondary" onPress={decline} size="sm" />
        </View>
      </View>
    </View>
  )
}

const styles = StyleSheet.create({
  host: { position: 'absolute', left: spacing.lg, right: spacing.lg, zIndex: 900 },
  card: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.lg },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  iconChip: { width: 44, height: 44, borderRadius: radius.lg, backgroundColor: palette.indigo[600], alignItems: 'center', justifyContent: 'center' },
})
