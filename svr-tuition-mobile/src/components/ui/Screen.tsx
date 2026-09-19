import React from 'react'
import { KeyboardAvoidingView, Platform, RefreshControl, ScrollView, StyleSheet, View, type ScrollViewProps, type StyleProp, type ViewStyle } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { spacing, useTheme } from '../../theme'
import { usePullRefresh } from '../../hooks/usePullRefresh'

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
  const pull = usePullRefresh(onRefresh, refreshing)
  const body = scroll ? (
    <ScrollView
      keyboardShouldPersistTaps="handled"
      keyboardDismissMode="on-drag"
      showsVerticalScrollIndicator={false}
      contentContainerStyle={[padded && styles.padded, { paddingBottom: spacing.xxl + insets.bottom + bottomInset }, contentStyle]}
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
    <View style={[{ flex: 1 }, padded && styles.padded, contentStyle]}>{children}</View>
  )
  return (
    <View style={[{ flex: 1, backgroundColor: colors.background }, style]}>
      {keyboard ? (
        <KeyboardAvoidingView style={{ flex: 1 }} behavior={Platform.OS === 'ios' ? 'padding' : undefined} keyboardVerticalOffset={Platform.OS === 'ios' ? 88 : 0}>
          {body}
        </KeyboardAvoidingView>
      ) : body}
    </View>
  )
}

const styles = StyleSheet.create({ padded: { padding: spacing.lg, gap: spacing.md } })
