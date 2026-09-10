import React from 'react'
import { StyleSheet, View } from 'react-native'
import { Image } from 'expo-image'
import { palette, useTheme } from '../../theme'
import { Text } from '../ui'

// Ported from web components/ui/logo.tsx (sizes sm/md/lg).
const SIZES = { sm: { icon: 32, text: 18, sub: 10 }, md: { icon: 48, text: 20, sub: 12 }, lg: { icon: 96, text: 34, sub: 16 } } as const

export function Logo({ size = 'md', showText = true, vertical = false }: { size?: keyof typeof SIZES; showText?: boolean; vertical?: boolean }) {
  const { colors, isDark } = useTheme()
  const s = SIZES[size]
  return (
    <View style={[styles.row, vertical && styles.column]}>
      <Image
        source={require('../../../assets/svr-logo.jpeg')}
        style={{ width: s.icon, height: s.icon, borderRadius: 16, borderWidth: 1, borderColor: isDark ? 'rgba(255,255,255,0.1)' : 'rgba(255,255,255,0.3)' }}
        contentFit="cover"
        accessibilityLabel="SVR Tuition logo"
      />
      {showText ? (
        <View style={vertical ? { alignItems: 'center' } : undefined}>
          <View style={{ flexDirection: 'row', gap: 4 }}>
            <Text style={{ fontSize: s.text, fontWeight: '900', letterSpacing: -0.5, color: colors.foreground }}>SVR</Text>
            <Text style={{ fontSize: s.text, fontWeight: '500', color: isDark ? palette.blue[400] : palette.blue[600] }}>Tuition</Text>
          </View>
          {size !== 'sm' ? (
            <Text style={{ fontSize: s.sub, fontWeight: '500', letterSpacing: s.sub * 0.2, textTransform: 'uppercase', color: colors.mutedForeground, marginTop: -2 }}>Excellence in Education</Text>
          ) : null}
        </View>
      ) : null}
    </View>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: 12 },
  column: { flexDirection: 'column', gap: 8 },
})
