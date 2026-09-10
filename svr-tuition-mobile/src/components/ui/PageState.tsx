import React, { useEffect, useRef } from 'react'
import { ActivityIndicator, Animated, Easing, StyleSheet, View } from 'react-native'
import { AlertTriangle, Inbox, RefreshCw, WifiOff } from 'lucide-react-native'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { Button } from './Button'
import { Reveal, prefersReducedMotion } from './Motion'
import { Text } from './Text'
import { isNetworkError } from '../../lib/api'

export function LoadingState({ label = 'Loading…' }: { label?: string }) {
  const { colors, isDark } = useTheme()
  const pulse = useRef(new Animated.Value(0)).current

  useEffect(() => {
    if (prefersReducedMotion()) return
    const loop = Animated.loop(
      Animated.sequence([
        Animated.timing(pulse, {
          toValue: 1,
          duration: 900,
          easing: Easing.inOut(Easing.ease),
          useNativeDriver: true,
        }),
        Animated.timing(pulse, {
          toValue: 0,
          duration: 900,
          easing: Easing.inOut(Easing.ease),
          useNativeDriver: true,
        }),
      ])
    )
    loop.start()
    return () => loop.stop()
  }, [pulse])

  const scale = pulse.interpolate({
    inputRange: [0, 1],
    outputRange: [0.95, 1.1],
  })
  const haloOpacity = pulse.interpolate({
    inputRange: [0, 1],
    outputRange: [0.12, 0.28],
  })

  return (
    <View style={styles.center} accessibilityRole="progressbar">
      <View style={styles.loaderContainer}>
        <Animated.View
          style={[
            styles.halo,
            {
              backgroundColor: colors.primary,
              transform: [{ scale }],
              opacity: haloOpacity,
            },
          ]}
        />
        <View
          style={[
            styles.loaderBadge,
            shadow.card,
            {
              backgroundColor: isDark ? colors.card : '#ffffff',
              borderColor: isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[100],
            },
          ]}
        >
          <ActivityIndicator size="small" color={colors.primary} />
        </View>
      </View>
      <Text variant="caption" tone="muted" style={{ marginTop: spacing.md, fontWeight: '600', letterSpacing: 0.2 }}>
        {label}
      </Text>
    </View>
  )
}

export function EmptyState({
  title,
  description,
  icon,
  action,
  actionLabel,
}: {
  title: string
  description?: string
  icon?: React.ReactNode
  action?: () => void
  actionLabel?: string
}) {
  const { colors } = useTheme()
  return (
    <Reveal from={10} scaleFrom={0.97}>
      <View style={[styles.box, { borderColor: colors.border, backgroundColor: colors.card }]}>
        <View style={[styles.iconWrap, { backgroundColor: colors.muted }]}>
          {icon ?? <Inbox size={26} color={colors.mutedForeground} />}
        </View>
        <Text variant="subheading" style={{ textAlign: 'center', fontWeight: '700' }}>
          {title}
        </Text>
        {description ? (
          <Text variant="caption" tone="muted" style={{ textAlign: 'center', marginTop: 4 }}>
            {description}
          </Text>
        ) : null}
        {action && actionLabel ? (
          <Button title={actionLabel} variant="outline" size="sm" onPress={action} style={{ marginTop: spacing.md }} />
        ) : null}
      </View>
    </Reveal>
  )
}

export function ErrorState({ error, onRetry, title }: { error?: unknown; onRetry?: () => void; title?: string }) {
  const { colors } = useTheme()
  const offline = isNetworkError(error)
  const message = error instanceof Error ? error.message : typeof error === 'string' ? error : 'Something went wrong.'
  return (
    <Reveal from={10} scaleFrom={0.97}>
      <View style={[styles.box, { borderColor: colors.border, backgroundColor: colors.card }]}>
        <View style={[styles.iconWrap, { backgroundColor: offline ? 'rgba(245,158,11,0.15)' : 'rgba(244,63,94,0.12)' }]}>
          {offline ? <WifiOff size={26} color={colors.warning} /> : <AlertTriangle size={26} color={colors.destructive} />}
        </View>
        <Text variant="subheading" style={{ textAlign: 'center', fontWeight: '700' }}>
          {title ?? (offline ? 'You appear to be offline' : 'Unable to load')}
        </Text>
        <Text variant="caption" tone="muted" style={{ textAlign: 'center', marginTop: 4 }}>
          {offline ? 'Check your internet connection and try again.' : message}
        </Text>
        {onRetry ? (
          <Button
            title="Try again"
            variant="outline"
            size="sm"
            onPress={onRetry}
            icon={<RefreshCw size={16} color={colors.foreground} />}
            style={{ marginTop: spacing.md }}
          />
        ) : null}
      </View>
    </Reveal>
  )
}

/** Renders loading / error / empty / content in the standard order. */
export function DataState<T>({
  loading,
  error,
  data,
  isEmpty,
  empty,
  onRetry,
  children,
  loader,
}: {
  loading: boolean
  error?: unknown
  data: T
  isEmpty?: (d: T) => boolean
  empty?: React.ReactNode
  onRetry?: () => void
  children: (data: T) => React.ReactNode
  loader?: React.ReactNode
}) {
  if (loading && (data === null || data === undefined || (Array.isArray(data) && data.length === 0))) {
    return <>{loader ?? <LoadingState />}</>
  }
  if (error && (data === null || data === undefined || (Array.isArray(data) && data.length === 0))) {
    return <ErrorState error={error} onRetry={onRetry} />
  }
  if (isEmpty ? isEmpty(data) : Array.isArray(data) && data.length === 0) {
    return <>{empty ?? <EmptyState title="Nothing here yet" />}</>
  }
  return <>{children(data)}</>
}

const styles = StyleSheet.create({
  center: { flex: 1, minHeight: 220, alignItems: 'center', justifyContent: 'center', padding: spacing.xxl },
  loaderContainer: { width: 64, height: 64, alignItems: 'center', justifyContent: 'center' },
  halo: { position: 'absolute', width: 64, height: 64, borderRadius: 32 },
  loaderBadge: { width: 44, height: 44, borderRadius: 22, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  box: { alignItems: 'center', padding: spacing.xxl, borderRadius: radius.xl, borderWidth: 1, borderStyle: 'dashed' },
  iconWrap: { width: 56, height: 56, borderRadius: 28, alignItems: 'center', justifyContent: 'center', marginBottom: spacing.md },
})

