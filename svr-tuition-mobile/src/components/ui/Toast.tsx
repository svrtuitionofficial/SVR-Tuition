import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react'
import { Animated, Pressable, StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { AlertCircle, CheckCircle2, Info, X } from 'lucide-react-native'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { Text } from './Text'

type Kind = 'success' | 'error' | 'info'
type ToastItem = { id: number; kind: Kind; title: string; description?: string }

type Api = {
  show: (kind: Kind, title: string, description?: string) => void
  success: (title: string, description?: string) => void
  error: (title: string, description?: string) => void
  info: (title: string, description?: string) => void
}

const Ctx = createContext<Api>({ show: () => {}, success: () => {}, error: () => {}, info: () => {} })

/** Replaces `sonner` toasts (position top-center, rich colors). */
export function ToastProvider({ children }: { children: React.ReactNode }) {
  const [items, setItems] = useState<ToastItem[]>([])
  const counter = useRef(0)
  const dismiss = useCallback((id: number) => setItems((list) => list.filter((t) => t.id !== id)), [])
  const show = useCallback((kind: Kind, title: string, description?: string) => {
    const id = ++counter.current
    setItems((list) => [...list.slice(-2), { id, kind, title, description }])
    setTimeout(() => dismiss(id), kind === 'error' ? 5000 : 3500)
  }, [dismiss])
  const api = useMemo<Api>(() => ({
    show,
    success: (t, d) => show('success', t, d),
    error: (t, d) => show('error', t, d),
    info: (t, d) => show('info', t, d),
  }), [show])
  return (
    <Ctx.Provider value={api}>
      {children}
      <ToastHost items={items} onDismiss={dismiss} />
    </Ctx.Provider>
  )
}

export const useToast = () => useContext(Ctx)

function ToastHost({ items, onDismiss }: { items: ToastItem[]; onDismiss: (id: number) => void }) {
  const insets = useSafeAreaInsets()
  if (!items.length) return null
  return (
    <View pointerEvents="box-none" style={[styles.host, { top: insets.top + spacing.sm }]}>
      {items.map((t) => <ToastCard key={t.id} item={t} onDismiss={() => onDismiss(t.id)} />)}
    </View>
  )
}

function ToastCard({ item, onDismiss }: { item: ToastItem; onDismiss: () => void }) {
  const { isDark } = useTheme()
  const anim = useRef(new Animated.Value(0)).current
  useEffect(() => { Animated.spring(anim, { toValue: 1, useNativeDriver: true, friction: 8 }).start() }, [anim])
  const tone = item.kind === 'success' ? { bg: isDark ? '#052e1c' : palette.emerald[50], fg: isDark ? palette.emerald[400] : palette.emerald[700], border: isDark ? '#065f46' : palette.emerald[200] }
    : item.kind === 'error' ? { bg: isDark ? '#3b0a12' : palette.rose[50], fg: isDark ? palette.rose[400] : palette.rose[700], border: isDark ? '#9f1239' : palette.rose[200] }
    : { bg: isDark ? '#0c2a3a' : palette.cyan[50], fg: isDark ? palette.cyan[300] : palette.cyan[700], border: isDark ? '#155e75' : palette.cyan[200] }
  const Icon = item.kind === 'success' ? CheckCircle2 : item.kind === 'error' ? AlertCircle : Info
  return (
    <Animated.View style={[styles.card, shadow.raised, { backgroundColor: tone.bg, borderColor: tone.border, opacity: anim, transform: [{ translateY: anim.interpolate({ inputRange: [0, 1], outputRange: [-20, 0] }) }] }]} accessibilityLiveRegion="polite">
      <Icon size={20} color={tone.fg} />
      <View style={{ flex: 1 }}>
        <Text variant="label" style={{ color: tone.fg }}>{item.title}</Text>
        {item.description ? <Text variant="small" style={{ color: tone.fg, opacity: 0.85 }}>{item.description}</Text> : null}
      </View>
      <Pressable onPress={onDismiss} hitSlop={10} accessibilityLabel="Dismiss"><X size={16} color={tone.fg} /></Pressable>
    </Animated.View>
  )
}

const styles = StyleSheet.create({
  host: { position: 'absolute', left: spacing.lg, right: spacing.lg, zIndex: 9999, elevation: 9999, gap: spacing.sm },
  card: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, elevation: 9999 },
})
