import React, { useCallback, useEffect, useRef, useState } from 'react'
import { BackHandler, StyleSheet, View } from 'react-native'
import { WebView } from 'react-native-webview'
import type { NativeStackScreenProps } from '@react-navigation/native-stack'
import { ExternalLink } from 'lucide-react-native'
import { resolveFileUrl } from '../../lib/api'
import { openExternal } from '../../lib/files'
import { useTheme, spacing } from '../../theme'
import { Button, ErrorState, LoadingState, Text } from '../../components/ui'
import type { SharedStackParams } from '../../navigation/types'
import { safeWebUrl } from '../../lib/safe-url'

const INVALID_LINK = new Error('This link is invalid or unsupported.')

/** Replaces `<iframe>` previews (Drive preview pages, signed URLs). */
export default function WebViewerScreen({ route, navigation }: NativeStackScreenProps<SharedStackParams, 'WebViewer'>) {
  const { url, title, resolve = true } = route.params ?? ({} as Partial<SharedStackParams['WebViewer']>)
  const { colors } = useTheme()
  const webViewRef = useRef<WebView>(null)
  const [canGoBack, setCanGoBack] = useState(false)
  const [finalUrl, setFinalUrl] = useState<string | null>(null)
  const [error, setError] = useState<unknown>(null)
  const [loading, setLoading] = useState(true)

  useEffect(() => {
    if (title) navigation.setOptions({ title })
  }, [title, navigation])

  const load = useCallback(async () => {
    if (typeof url !== 'string' || !url.trim()) throw INVALID_LINK
    const safe = safeWebUrl(resolve ? await resolveFileUrl(url.trim()) : url)
    if (!safe) throw INVALID_LINK
    return safe
  }, [url, resolve])

  useEffect(() => {
    let active = true
    load()
      .then((u) => { if (active) setFinalUrl(u) })
      .catch((e) => { if (active) setError(e) })
      .finally(() => { if (active) setLoading(false) })
    return () => { active = false }
  }, [load])

  // Handle Android hardware back press to go back inside webview history if available
  useEffect(() => {
    const sub = BackHandler.addEventListener('hardwareBackPress', () => {
      if (canGoBack && webViewRef.current) {
        webViewRef.current.goBack()
        return true
      }
      return false
    })
    return () => sub.remove()
  }, [canGoBack])

  if (loading && !finalUrl) return <LoadingState label="Opening document…" />
  if (error || !finalUrl) return <View style={{ padding: spacing.lg, backgroundColor: colors.background, flex: 1 }}><ErrorState error={error} title="Unable to open document" onRetry={error === INVALID_LINK ? undefined : () => { setLoading(true); setError(null); load().then(setFinalUrl).catch(setError).finally(() => setLoading(false)) }} /></View>

  return (
    <View style={{ flex: 1, backgroundColor: colors.background }}>
      <View style={[styles.bar, { borderBottomColor: colors.border, backgroundColor: colors.card }]}>
        <Text variant="small" tone="muted" numberOfLines={1} style={{ flex: 1 }}>{finalUrl}</Text>
        <Button size="sm" variant="ghost" title="Open" icon={<ExternalLink size={14} color={colors.primary} />} onPress={() => openExternal(finalUrl)} />
      </View>
      <WebView
        ref={webViewRef}
        source={{ uri: finalUrl }}
        style={{ flex: 1 }}
        startInLoadingState
        renderLoading={() => <LoadingState />}
        allowsInlineMediaPlayback
        setSupportMultipleWindows={false}
        originWhitelist={['https://*', 'http://*']}
        onShouldStartLoadWithRequest={(req) => req.url === 'about:blank' || !!safeWebUrl(req.url)}
        onNavigationStateChange={(navState) => setCanGoBack(navState.canGoBack)}
        onError={() => setError(new Error('The document could not be loaded.'))}
      />
    </View>
  )
}

const styles = StyleSheet.create({ bar: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingLeft: spacing.md, borderBottomWidth: StyleSheet.hairlineWidth } })
