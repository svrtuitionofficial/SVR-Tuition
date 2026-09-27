import React from 'react'
import { KeyboardAvoidingView, Modal, Platform, Pressable, ScrollView, StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { X } from 'lucide-react-native'
import { radius, spacing, useTheme } from '../../theme'
import { Button, IconButton } from './Button'
import { Text } from './Text'
import { useLayout } from '../../hooks/useLayout'

type Props = {
  visible: boolean
  onClose: () => void
  title?: string
  subtitle?: string
  headerComponent?: React.ReactNode
  children: React.ReactNode
  footer?: React.ReactNode
  /** Max height as a fraction of the screen (default 0.9). */
  maxHeight?: `${number}%`
  scroll?: boolean
}

/** Bottom sheet replacement for Radix Dialog / DialogBase. */
export function Sheet({ visible, onClose, title, subtitle, headerComponent, children, footer, maxHeight = '90%', scroll = true }: Props) {
  const { colors } = useTheme()
  const insets = useSafeAreaInsets()
  const { isTablet } = useLayout()
  return (
    <Modal visible={visible} transparent animationType="slide" onRequestClose={onClose} statusBarTranslucent>
      <View style={styles.root}>
        <Pressable style={[StyleSheet.absoluteFill, { backgroundColor: colors.overlay }]} onPress={onClose} accessibilityLabel="Close" />
        <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={[{ maxHeight, justifyContent: 'flex-end' }, isTablet && styles.sheetWide]}>
          <View style={[styles.sheet, { backgroundColor: colors.card, paddingBottom: insets.bottom + spacing.md }]}>
            <View style={[styles.handle, { backgroundColor: colors.border }]} />
            {headerComponent}
            {(title || subtitle) && !headerComponent ? (
              <View style={styles.header}>
                <View style={{ flex: 1 }}>
                  {title ? <Text variant="heading">{title}</Text> : null}
                  {subtitle ? <Text variant="caption" tone="muted">{subtitle}</Text> : null}
                </View>
                <IconButton label="Close" onPress={onClose} size={40}><X size={20} color={colors.mutedForeground} /></IconButton>
              </View>
            ) : null}
            {scroll ? (
              <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={styles.body} showsVerticalScrollIndicator={false}>{children}</ScrollView>
            ) : <View style={styles.body}>{children}</View>}
            {footer ? <View style={styles.footer}>{footer}</View> : null}
          </View>
        </KeyboardAvoidingView>
      </View>
    </Modal>
  )
}

/** Centered confirm dialog. */
export function ConfirmDialog({ visible, title, message, confirmLabel = 'Confirm', cancelLabel = 'Cancel', destructive, loading, onConfirm, onCancel, children }: {
  visible: boolean; title: string; message?: string; confirmLabel?: string; cancelLabel?: string; destructive?: boolean; loading?: boolean; onConfirm: () => void; onCancel: () => void; children?: React.ReactNode
}) {
  const { colors } = useTheme()
  return (
    <Modal visible={visible} transparent animationType="fade" onRequestClose={onCancel} statusBarTranslucent>
      <View style={[styles.centerRoot, { backgroundColor: colors.overlay }]}>
        <View style={[styles.dialog, { backgroundColor: colors.card }]}>
          <Text variant="heading">{title}</Text>
          {message ? <Text variant="caption" tone="muted" style={{ marginTop: spacing.sm }}>{message}</Text> : null}
          {children}
          <View style={styles.actions}>
            <Button title={cancelLabel} variant="outline" onPress={onCancel} style={{ flex: 1 }} disabled={loading} />
            <Button title={confirmLabel} variant={destructive ? 'destructive' : 'primary'} onPress={onConfirm} loading={loading} style={{ flex: 1 }} />
          </View>
        </View>
      </View>
    </Modal>
  )
}

const styles = StyleSheet.create({
  root: { flex: 1, justifyContent: 'flex-end' },
  sheet: { borderTopLeftRadius: radius.xxl, borderTopRightRadius: radius.xxl, paddingTop: spacing.sm, maxHeight: '100%' },
  sheetWide: { width: '100%', maxWidth: 640, alignSelf: 'center' },
  handle: { alignSelf: 'center', width: 44, height: 5, borderRadius: 3, marginBottom: spacing.sm },
  header: { flexDirection: 'row', alignItems: 'center', paddingHorizontal: spacing.lg, paddingBottom: spacing.sm, gap: spacing.md },
  body: { paddingHorizontal: spacing.lg, paddingVertical: spacing.sm, gap: spacing.md },
  footer: { paddingHorizontal: spacing.lg, paddingTop: spacing.md, flexDirection: 'row', gap: spacing.md },
  centerRoot: { flex: 1, alignItems: 'center', justifyContent: 'center', padding: spacing.xxl },
  dialog: { width: '100%', maxWidth: 420, borderRadius: radius.xl, padding: spacing.xl },
  actions: { flexDirection: 'row', gap: spacing.md, marginTop: spacing.xl },
})
