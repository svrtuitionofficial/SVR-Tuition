
import React, { useEffect, useRef, useState } from 'react'
import type { RealtimeChannel } from '@supabase/supabase-js'
import { Animated, Pressable, StyleSheet, View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { Bell } from 'lucide-react-native'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../auth/AuthProvider'
import { useTheme, palette, radius } from '../../theme'
import { Text } from '../ui'
import { haptics } from '../../lib/haptics'
import { prefersReducedMotion } from '../ui/Motion'

/**
 * One realtime channel + one pair of count queries per signed-in user, shared by every mounted bell
 * (each tab screen's header mounts one). Ref-counted: the channel closes when the last bell unmounts.
 */
type BadgeStore = { uid: string; count: number; listeners: Set<(n: number) => void>; channel: RealtimeChannel; timer?: ReturnType<typeof setTimeout> }
let badge: BadgeStore | null = null

function subscribeBadge(uid: string, listener: (n: number) => void): () => void {
  if (badge && badge.uid !== uid) { clearTimeout(badge.timer); supabase.removeChannel(badge.channel); badge = null }
  if (!badge) {
    const s = { uid, count: 0, listeners: new Set() } as unknown as BadgeStore
    const fetchCount = async () => {
      try {
        const [n, m] = await Promise.all([
          supabase.from('notifications').select('*', { count: 'exact', head: true }).eq('user_id', uid).eq('read' as any, false),
          supabase.from('messages').select('*', { count: 'exact', head: true }).eq('receiver_id', uid).eq('is_read', false),
        ])
        s.count = (n.count ?? 0) + (m.count ?? 0)
        s.listeners.forEach((l) => l(s.count))
      } catch {
        // keep last value
      }
    }
    // Bulk "mark all read" fires one change event per row: coalesce into a single recount.
    const refresh = () => { clearTimeout(s.timer); s.timer = setTimeout(fetchCount, 300) }
    s.channel = supabase
      // Unique topic: a same-name channel still being removed would be reused and reject `.on()` after subscribe.
      .channel(`header-notification-badge-${uid}-${Date.now()}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'notifications', filter: `user_id=eq.${uid}` }, refresh)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'messages', filter: `receiver_id=eq.${uid}` }, refresh)
      .subscribe()
    badge = s
    fetchCount()
  }
  const s = badge
  s.listeners.add(listener)
  listener(s.count)
  return () => {
    s.listeners.delete(listener)
    if (s.listeners.size === 0) {
      clearTimeout(s.timer)
      supabase.removeChannel(s.channel)
      if (badge === s) badge = null
    }
  }
}

/** Ported from HeaderNotificationBell: unread notifications + unread messages, realtime refresh. */
export function useUnreadCount(): number {
  const { profile } = useAuth()
  const uid = profile?.id
  const [count, setCount] = useState(0)
  useEffect(() => (uid ? subscribeBadge(uid, setCount) : undefined), [uid])
  return count
}

export function NotificationBell({ active, size = 40 }: { active?: boolean; size?: number }) {
  const navigation = useNavigation<any>()
  const { colors } = useTheme()
  const count = useUnreadCount()
  const pressScale = useRef(new Animated.Value(1)).current
  const badgeScale = useRef(new Animated.Value(count > 0 ? 1 : 0)).current

  useEffect(() => {
    if (count > 0) {
      if (prefersReducedMotion()) {
        badgeScale.setValue(1)
      } else {
        badgeScale.setValue(0.5)
        Animated.spring(badgeScale, {
          toValue: 1,
          speed: 40,
          bounciness: 8,
          useNativeDriver: true,
        }).start()
      }
    } else {
      badgeScale.setValue(0)
    }
  }, [count, badgeScale])

  const onIn = () => {
    if (!prefersReducedMotion()) {
      Animated.spring(pressScale, { toValue: 0.9, speed: 50, bounciness: 3, useNativeDriver: true }).start()
    }
  }

  const onOut = () => {
    if (!prefersReducedMotion()) {
      Animated.spring(pressScale, { toValue: 1, speed: 50, bounciness: 3, useNativeDriver: true }).start()
    }
  }

  return (
    <Animated.View style={{ transform: [{ scale: pressScale }] }}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={count > 0 ? `${count} unread notifications` : 'Notifications'}
        onPressIn={onIn}
        onPressOut={onOut}
        onPress={() => {
          haptics.lightClick()
          navigation.navigate('Notifications')
        }}
        hitSlop={6}
        style={[
          styles.btn,
          {
            width: size,
            height: size,
            backgroundColor: active ? palette.indigo[600] : colors.muted,
            borderColor: active ? palette.indigo[500] : colors.border,
          },
        ]}
      >
        <Bell size={18} color={active ? '#fff' : colors.foreground} />
        {count > 0 ? (
          <Animated.View style={[styles.badge, { transform: [{ scale: badgeScale }] }]}>
            <Text style={styles.badgeText}>{count > 9 ? '9+' : count}</Text>
          </Animated.View>
        ) : null}
      </Pressable>
    </Animated.View>
  )
}

const styles = StyleSheet.create({
  btn: { borderRadius: radius.full, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  badge: {
    position: 'absolute',
    top: -5,
    right: -5,
    minWidth: 18,
    height: 18,
    paddingHorizontal: 4,
    borderRadius: 9,
    backgroundColor: palette.indigo[600],
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 2,
    borderColor: '#fff',
  },
  badgeText: { color: '#fff', fontSize: 10, fontWeight: '800', lineHeight: 12 },
})

