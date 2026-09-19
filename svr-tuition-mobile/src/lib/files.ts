/**
 * Opening / downloading files that the backend serves through 302 redirect chains
 * (Drive preview, signed Supabase URLs, token-gated /api/files routes).
 * Replaces `<iframe>`, `target="_blank"` and `<a download>` on the web.
 * Downloads go through the persistent cache in ./downloads — cached files open offline.
 */
import * as WebBrowser from 'expo-web-browser'
import * as Sharing from 'expo-sharing'
import type { File } from 'expo-file-system'
import { Alert, Linking } from 'react-native'
import { resolveFileUrl } from './api'
import { safeWebUrl } from './safe-url'
import { getFileExtension, getMimeType } from './file-validation'
import { cachedFile, downloadToCache } from './downloads'
import { isOnlineNow } from '../hooks/useOnline'

async function shareLocal(file: File, name = file.name): Promise<void> {
  if (await Sharing.isAvailableAsync()) {
    await Sharing.shareAsync(file.uri, { mimeType: getMimeType(getFileExtension(name)), dialogTitle: name })
  }
}

/** Resolve a backend/API/Drive URL and open it in the in-app browser; offline, hand over the cached copy instead. */
export async function openFile(pathOrUrl: string): Promise<void> {
  const local = cachedFile(pathOrUrl)
  if (local && !(await isOnlineNow())) return shareLocal(local)
  // Stored URLs come from chat/homework rows: never hand intent:/file:/javascript: links to the OS.
  const url = safeWebUrl(await resolveFileUrl(pathOrUrl))
  if (!url) throw new Error('This link is invalid or unsupported.')
  await WebBrowser.openBrowserAsync(url, { presentationStyle: WebBrowser.WebBrowserPresentationStyle.FULL_SCREEN, showTitle: true })
}

/** Open an external website link (Google Calendar, Drive webViewLink, etc.). */
export async function openExternal(raw: string | null | undefined): Promise<void> {
  const url = safeWebUrl(raw)
  // Callers fire this from onPress without a catch: tell the user instead of rejecting.
  if (!url) return Alert.alert('Cannot open link', 'This link is invalid or unsupported.')
  try {
    await WebBrowser.openBrowserAsync(url)
  } catch {
    await Linking.openURL(url)
  }
}

/**
 * Download a file (cache-first, Bearer auth on our backend) and hand it to the system share sheet
 * ("Save to Files" / open with viewer). Returns the local file URI.
 */
export async function downloadAndShare(pathOrUrl: string, fileName: string, opts: { resolveRedirect?: boolean } = {}): Promise<string> {
  const file = await downloadToCache({ url: pathOrUrl, name: fileName, resolveRedirect: opts.resolveRedirect })
  await shareLocal(file, fileName)
  return file.uri
}
