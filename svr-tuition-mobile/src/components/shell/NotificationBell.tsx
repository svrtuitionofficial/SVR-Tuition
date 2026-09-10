
import React, { useCallback, useEffect, useId, useRef, useState } from 'react'
import { Animated, Pressable, StyleSheet, View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { Bell } from 'lucide-react-native'
import { supabase } from '../../lib/supabase'
import { useAuth } from '../../auth/AuthProvider'
import { useTheme, palette, radius } from '../../theme'
import { Text } from '../ui'
import { haptics } from '../../lib/haptics'
import { prefersReducedMotion } from '../ui/Motion'

/** Ported from HeaderNotificationBell: unread notifications + unread messages, realtime refresh. */
export function useUnreadCount(): number {
  const { profile } = useAuth()
  const uid = profile?.id
  const instanceId = useId()
  const [count, setCount] = useState(0)

  const fetchCount = useCallback(async () => {
    if (!uid) return
    try {
      const [n, m] = await Promise.all([
        supabase.from('notifications').select('*', { count: 'exact', head: true }).eq('user_id', uid).eq('read' as any, false),
        supabase.from('messages').select('*', { count: 'exact', head: true }).eq('receiver_id', uid).eq('is_read', false),
      ])
      setCount((n.count ?? 0) + (m.count ?? 0))
    } catch {
      // keep last value
    }
  }, [uid])

  useEffect(() => {
    if (!uid) return
    fetchCount()
    const channel = supabase
      .channel(`header-notification-badge-${uid}-${instanceId}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'notifications', filter: `user_id=eq.${uid}` }, fetchCount)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'messages', filter: `receiver_id=eq.${uid}` }, fetchCount)
      .subscribe()
    return () => { supabase.removeChannel(channel) }
  }, [uid, fetchCount, instanceId])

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

