import React, { useEffect, useRef } from 'react'
import { Animated, Easing, StyleSheet, View, type DimensionValue, type StyleProp, type ViewStyle } from 'react-native'
import { radius, spacing, useTheme } from '../../theme'
import { deviceTier } from '../../lib/device-tier'
import { prefersReducedMotion } from './Motion'

export function Skeleton({
  width = '100%',
  height = 16,
  borderRadius = radius.sm,
  style,
}: {
  width?: DimensionValue
  height?: number
  borderRadius?: number
  style?: StyleProp<ViewStyle>
}) {
  const { colors } = useTheme()
  const opacity = useRef(new Animated.Value(0.45)).current

  useEffect(() => {
    // Low-end phones and reduce-motion users get a static placeholder instead of a perpetual loop.
    if (deviceTier === 'low' || prefersReducedMotion()) return
    const loop = Animated.loop(
      Animated.sequence([
        Animated.timing(opacity, {
          toValue: 0.9,
          duration: 800,
          easing: Easing.inOut(Easing.ease),
          useNativeDriver: true,
        }),
        Animated.timing(opacity, {
          toValue: 0.45,
          duration: 800,
          easing: Easing.inOut(Easing.ease),
          useNativeDriver: true,
        }),
      ])
    )
    loop.start()
    return () => loop.stop()
  }, [opacity])

  return (
    <Animated.View
      style={[
        {
          width,
          height,
          borderRadius,
          backgroundColor: colors.muted,
          opacity,
        },
        style,
      ]}
    />
  )
}

export function SkeletonCard({ lines = 3 }: { lines?: number }) {
  const { colors } = useTheme()
  return (
    <View style={[styles.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
      <Skeleton width="55%" height={18} />
      {Array.from({ length: lines }).map((_, i) => (
        <Skeleton key={i} width={i % 2 ? '75%' : '90%'} style={{ marginTop: spacing.sm }} />
      ))}
    </View>
  )
}

export function SkeletonList({ count = 4, lines = 2 }: { count?: number; lines?: number }) {
  return (
    <View style={{ gap: spacing.md }}>
      {Array.from({ length: count }).map((_, i) => (
        <SkeletonCard key={i} lines={lines} />
      ))}
    </View>
  )
}

/** Specialized skeleton layout for Student Attendance Screen. */
export function SkeletonAttendance() {
  const { colors } = useTheme()
  return (
    <View style={{ gap: spacing.md }}>
      {/* Banner */}
      <View style={[styles.card, { backgroundColor: colors.card, borderColor: colors.cardBorder, gap: spacing.md }]}>
        <Skeleton width="40%" height={14} />
        <Skeleton width="65%" height={22} />
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.lg, marginTop: spacing.sm }}>
          <Skeleton width={96} height={96} borderRadius={48} />
          <View style={{ flex: 1, gap: spacing.sm }}>
            <Skeleton width="80%" height={20} />
            <Skeleton width="60%" height={14} />
          </View>
        </View>
      </View>

      {/* Grid Tiles */}
      <View style={{ flexDirection: 'row', gap: spacing.sm }}>
        {Array.from({ length: 4 }).map((_, i) => (
          <View
            key={i}
            style={{
              flex: 1,
              padding: spacing.md,
              borderRadius: radius.lg,
              borderWidth: 1,
              borderColor: colors.cardBorder,
              backgroundColor: colors.card,
              alignItems: 'center',
              gap: 6,
            }}
          >
            <Skeleton width={32} height={22} />
            <Skeleton width={44} height={12} />
          </View>
        ))}
      </View>

      {/* Search and filter */}
      <Skeleton width="100%" height={46} borderRadius={radius.lg} />
      <View style={{ flexDirection: 'row', gap: spacing.sm }}>
        <Skeleton width={72} height={36} borderRadius={radius.full} />
        <Skeleton width={76} height={36} borderRadius={radius.full} />
        <Skeleton width={68} height={36} borderRadius={radius.full} />
      </View>

      {/* Rows */}
      {Array.from({ length: 3 }).map((_, i) => (
        <View
          key={i}
          style={{
            flexDirection: 'row',
            alignItems: 'center',
            gap: spacing.md,
            padding: spacing.md,
            borderRadius: radius.lg,
            borderWidth: 1,
            borderColor: colors.cardBorder,
            backgroundColor: colors.card,
          }}
        >
          <Skeleton width={40} height={40} borderRadius={radius.md} />
          <View style={{ flex: 1, gap: 6 }}>
            <Skeleton width="60%" height={16} />
            <Skeleton width="40%" height={12} />
          </View>
          <Skeleton width={64} height={24} borderRadius={radius.full} />
        </View>
      ))}
    </View>
  )
}

/** Specialized skeleton layout for Student Payments Screen. */
export function SkeletonPayments() {
  const { colors } = useTheme()
  return (
    <View style={{ gap: spacing.md }}>
      {/* 3 Summary Cards */}
      <View style={{ flexDirection: 'row', gap: spacing.sm }}>
        {Array.from({ length: 3 }).map((_, i) => (
          <View
            key={i}
            style={{
              flex: 1,
              padding: spacing.md,
              borderRadius: radius.xl,
              borderWidth: 1,
              borderColor: colors.cardBorder,
              backgroundColor: colors.card,
              gap: 6,
            }}
          >
            <Skeleton width={28} height={28} borderRadius={14} />
            <Skeleton width="50%" height={12} style={{ marginTop: 4 }} />
            <Skeleton width="85%" height={18} />
          </View>
        ))}
      </View>

      {/* Year Filter */}
      <Skeleton width="100%" height={48} borderRadius={radius.lg} />

      {/* Receipt cards */}
      {Array.from({ length: 3 }).map((_, i) => (
        <View
          key={i}
          style={[styles.card, { backgroundColor: colors.card, borderColor: colors.cardBorder, gap: spacing.sm }]}
        >
          <View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' }}>
            <Skeleton width="45%" height={18} />
            <Skeleton width={70} height={22} borderRadius={radius.full} />
          </View>
          <Skeleton width="35%" height={14} />
          <Skeleton width="60%" height={14} />
        </View>
      ))}
    </View>
  )
}

const styles = StyleSheet.create({
  card: { padding: spacing.lg, borderRadius: radius.xl, borderWidth: 1 },
})

