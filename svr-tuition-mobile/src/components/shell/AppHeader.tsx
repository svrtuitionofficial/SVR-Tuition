import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { Image } from 'expo-image'
import { Menu, Moon, Sun } from 'lucide-react-native'
import { useTheme, palette, radius, spacing } from '../../theme'
import { Tap, Text } from '../ui'
import { NotificationBell } from './NotificationBell'
import { MenuSheet } from './MenuSheet'
import { haptics } from '../../lib/haptics'
import type { UserRole } from '../../types/database'

/**
 * Mobile header ported from AppShell: menu button, "SVR Tuition" wordmark (or screen title),
 * theme toggle, notification bell. Used as the custom header for tab screens.
 */
export function AppHeader({ role, title }: { role: UserRole; title?: string }) {
  const { colors, isDark, preference, setPreference } = useTheme()
  const insets = useSafeAreaInsets()
  const [menuOpen, setMenuOpen] = useState(false)
  // ~600-line menu tree per tab header: build it on first open, keep it mounted after so the close animation survives.
  const [menuMounted, setMenuMounted] = useState(false)
  const openMenu = () => { setMenuMounted(true); openMenu() }
  const toggleTheme = () => {
    haptics.lightClick()
    setPreference(isDark ? 'light' : 'dark')
  }
  return (
    <View style={[styles.wrap, { paddingTop: insets.top, backgroundColor: colors.card, borderBottomColor: colors.border }]}>
      <View style={styles.row}>
        <Tap
          accessibilityRole="button"
          accessibilityLabel="Open menu"
          onPress={() => openMenu()}
          style={[styles.iconBtn, { backgroundColor: colors.muted, borderColor: colors.border }]}
        >
          <Menu size={18} color={colors.foreground} />
        </Tap>
        <View style={styles.center} pointerEvents="none">
          {title ? (
            <Text variant="subheading" numberOfLines={1}>{title}</Text>
          ) : (
            <View style={styles.brandRow}>
              <Image
                source={require('../../../assets/svr-logo.jpeg')}
                style={[
                  styles.brandLogo,
                  { borderColor: isDark ? 'rgba(255,255,255,0.12)' : 'rgba(0,0,0,0.08)' },
                ]}
                contentFit="contain"
                accessibilityLabel="SVR logo"
              />
              <Text variant="subheading" numberOfLines={1}>
                <Text style={{ fontWeight: '900', letterSpacing: -0.3 }}>SVR </Text>
                <Text style={{ color: palette.indigo[isDark ? 400 : 600], fontWeight: '600' }}>Tuition</Text>
              </Text>
            </View>
          )}
        </View>
        <View style={styles.right}>
          <Tap
            accessibilityRole="button"
            accessibilityLabel={isDark ? 'Switch to light theme' : 'Switch to dark theme'}
            onPress={toggleTheme}
            style={[styles.iconBtn, { backgroundColor: colors.muted, borderColor: colors.border }]}
          >
            {isDark ? <Sun size={18} color={colors.foreground} /> : <Moon size={18} color={colors.foreground} />}
          </Tap>
          <NotificationBell />
        </View>
      </View>
      {menuMounted ? <MenuSheet role={role} visible={menuOpen} onClose={() => setMenuOpen(false)} themePreference={preference} /> : null}
    </View>
  )
}

const styles = StyleSheet.create({
  wrap: { borderBottomWidth: StyleSheet.hairlineWidth, elevation: 2, shadowColor: '#0f172a', shadowOpacity: 0.05, shadowRadius: 6, shadowOffset: { width: 0, height: 2 } },
  row: { height: 56, flexDirection: 'row', alignItems: 'center', paddingHorizontal: spacing.lg },
  center: { position: 'absolute', left: 0, right: 0, top: 0, bottom: 0, alignItems: 'center', justifyContent: 'center' },
  brandRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  brandLogo: { width: 26, height: 26, borderRadius: 7, borderWidth: 1 },
  right: { marginLeft: 'auto', flexDirection: 'row', gap: spacing.sm },
  iconBtn: { width: 40, height: 40, borderRadius: radius.full, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
})
