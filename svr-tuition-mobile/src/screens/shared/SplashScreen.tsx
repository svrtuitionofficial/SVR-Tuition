import React from 'react'
import { ActivityIndicator, StyleSheet, View } from 'react-native'
import { Image } from 'expo-image'
import { palette, spacing, useTheme } from '../../theme'
import { Text } from '../../components/ui'

/** AppOpeningSplash equivalent shown while the persisted session is restored. */
export default function SplashScreen() {
  const { colors, isDark } = useTheme()
  return (
    <View style={[styles.root, { backgroundColor: colors.background }]}>
      <Image source={require('../../../assets/icon.png')} style={styles.logo} contentFit="contain" />
      <Text variant="title" style={{ marginTop: spacing.lg }}>SVR Tuition</Text>
      <Text variant="small" tone="muted" style={{ letterSpacing: 2 }}>EXCELLENCE IN EDUCATION</Text>
      <ActivityIndicator style={{ marginTop: spacing.xxl }} color={palette.indigo[isDark ? 400 : 600]} />
    </View>
  )
}

const styles = StyleSheet.create({ root: { flex: 1, alignItems: 'center', justifyContent: 'center' }, logo: { width: 112, height: 112, borderRadius: 28 } })
