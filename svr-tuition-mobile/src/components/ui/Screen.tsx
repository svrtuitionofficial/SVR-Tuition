import React from 'react'
import { KeyboardAvoidingView, Platform, RefreshControl, ScrollView, StyleSheet, View, type ScrollViewProps, type StyleProp, type ViewStyle } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { spacing, useTheme } from '../../theme'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { useLayout } from '../../hooks/useLayout'

type Props = {
  children: React.ReactNode
  /** Scrollable content (default). Use `scroll={false}` when the screen renders its own FlatList. */
  scroll?: boolean
  refreshing?: boolean
  /** Return the refresh promise so the pull spinner stays until the data has actually reloaded. */
  onRefresh?: () => unknown
  padded?: boolean
  contentStyle?: StyleProp<ViewStyle>
  style?: StyleProp<ViewStyle>
  keyboard?: boolean
  /** Extra bottom inset (e.g. when a sticky footer is rendered). */
  bottomInset?: number
  scrollProps?: Partial<ScrollViewProps>
}

/**
 * Screen wrapper: safe-area aware, keyboard aware, pull-to-refresh, consistent padding.
 * Top inset is handled by the navigator header, so only bottom padding is added here.
 */
export function Screen({ children, scroll = true, refreshing = false, onRefresh, padded = true, contentStyle, style, keyboard = true, bottomInset = 0, scrollProps }: Props) {
  const { colors } = useTheme()
  const insets = useSafeAreaInsets()
  const { contentMaxWidth } = useLayout()
  const pull = usePullRefresh(onRefresh, refreshing)
  // Tablets / unfolded foldables: cap line length and center instead of stretching cards edge to edge.
  const wide = contentMaxWidth ? { maxWidth: contentMaxWidth, width: '100%' as const, alignSelf: 'center' as const } : null
  const body = scroll ? (
    <ScrollView
      keyboardShouldPersistTaps="handled"
      keyboardDismissMode="on-drag"
      showsVerticalScrollIndicator={false}
      contentContainerStyle={[padded && styles.padded, { paddingBottom: spacing.xxl + insets.bottom + bottomInset }, wide, contentStyle]}
      refreshControl={
        onRefresh ? (
          <RefreshControl
            refreshing={pull.refreshing}
            onRefresh={pull.onRefresh}
            colors={[colors.primary]}
            tintColor={colors.primary}
            progressBackgroundColor={colors.card}
          />
        ) : undefined
      }
      {...scrollProps}
    >
      {children}
    </ScrollView>
  ) : (
    <View style={[{ flex: 1 }, padded && styles.padded, wide, contentStyle]}>{children}</View>
  )
  return (
    <View style={[{ flex: 1, backgroundColor: colors.background }, style]}>
      {keyboard ? (
        <KeyboardAvoidingView style={{ flex: 1 }} behavior={Platform.OS === 'ios' ? 'padding' : undefined} keyboardVerticalOffset={Platform.OS === 'ios' ? insets.top + 56 : 0}>
          {body}
        </KeyboardAvoidingView>
      ) : body}
    </View>
  )
}

const styles = StyleSheet.create({ padded: { padding: spacing.lg, gap: spacing.md } })
