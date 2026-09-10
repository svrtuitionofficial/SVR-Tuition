import React, { useEffect, useRef, useState } from 'react'
import { Animated, Pressable, StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { ChevronRight, CloudOff, RefreshCw } from 'lucide-react-native'
import { useOnline } from '../../hooks/useOnline'
import { flushOfflineQueue, onQueueChange } from '../../lib/offline-queue'
import { palette, spacing } from '../../theme'
import { Text, useToast } from '../ui'
import { OfflineQueueSheet } from './OfflineQueueSheet'

/**
 * OfflineBanner + OfflineStatusBanner + useOnlineSync:
 * - offline → amber bar ("You are offline", queued count)
 * - online with queued writes → blue "Syncing N changes…" bar
 * Tap either to open the queue sheet (per-item status, Retry now, Discard).
 */
export function OfflineBanner() {
  const online = useOnline()
  const toast = useToast()
  const insets = useSafeAreaInsets()
  const wasOffline = useRef(false)
  const [pending, setPending] = useState(0)
  const [sheet, setSheet] = useState(false)
  const anim = useRef(new Animated.Value(0)).current

  useEffect(() => onQueueChange((q) => setPending(q.length)), [])

  const visible = !online || pending > 0

  useEffect(() => {
    Animated.timing(anim, { toValue: visible ? 1 : 0, duration: 200, useNativeDriver: true }).start()
  }, [visible, anim])

  useEffect(() => {
    if (!online) { wasOffline.current = true; return }
    if (wasOffline.current) {
      wasOffline.current = false
      toast.info('Back online — syncing your data...')
      flushOfflineQueue().then((r) => {
        if (r.sent > 0) toast.success(`Synced ${r.sent} pending change${r.sent === 1 ? '' : 's'}`)
      })
    }
  }, [online, toast])

  if (!visible) return <OfflineQueueSheet visible={sheet} onClose={() => setSheet(false)} />

  const bg = online ? palette.blue[100] : palette.amber[100]
  const border = online ? palette.blue[200] : palette.amber[200]
  const fg = online ? palette.blue[900] : palette.amber[900]
  const sub = online ? palette.blue[800] : palette.amber[800]
  const title = online ? `Syncing ${pending} change${pending === 1 ? '' : 's'}…` : 'You are offline'
  const detail = !online
    ? pending > 0 ? `${pending} change${pending === 1 ? '' : 's'} queued — tap to review.` : 'Showing cached data. Changes will sync when you reconnect.'
    : 'Tap to see what is still waiting to reach the server.'

  return (
    <>
      <Animated.View style={{ opacity: anim }}>
        <Pressable
          accessibilityRole="button"
          accessibilityLabel={`${title}. ${detail}`}
          onPress={() => setSheet(true)}
          style={({ pressed }) => [styles.bar, { paddingTop: insets.top + spacing.sm, backgroundColor: bg, borderBottomColor: border, opacity: pressed ? 0.85 : 1 }]}
        >
          {online ? <RefreshCw size={16} color={sub} /> : <CloudOff size={16} color={sub} />}
          <View style={{ flex: 1 }}>
            <Text variant="label" style={{ color: fg }}>{title}</Text>
            <Text variant="small" style={{ color: sub }}>{detail}</Text>
          </View>
          <ChevronRight size={16} color={sub} />
        </Pressable>
      </Animated.View>
      <OfflineQueueSheet visible={sheet} onClose={() => setSheet(false)} />
    </>
  )
}

const styles = StyleSheet.create({
  bar: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingHorizontal: spacing.lg, paddingBottom: spacing.sm, borderBottomWidth: 1, minHeight: 48 },
})
