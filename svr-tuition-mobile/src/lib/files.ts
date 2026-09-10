/**
 * Opening / downloading files that the backend serves through 302 redirect chains
 * (Drive preview, signed Supabase URLs, token-gated /api/files routes).
 * Replaces `<iframe>`, `target="_blank"` and `<a download>` on the web.
 * Downloads go through the persistent cache in ./downloads — cached files open offline.
 */
import * as WebBrowser from 'expo-web-browser'
import * as Sharing from 'expo-sharing'
import type { File } from 'expo-file-system'
import { Linking } from 'react-native'
import { resolveFileUrl } from './api'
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
  const url = await resolveFileUrl(pathOrUrl)
  if (/^https?:\/\//i.test(url)) {
    await WebBrowser.openBrowserAsync(url, { presentationStyle: WebBrowser.WebBrowserPresentationStyle.FULL_SCREEN, showTitle: true })
  } else {
    await Linking.openURL(url)
  }
}

/** Open an external website link (Google Calendar, Drive webViewLink, etc.). */
export async function openExternal(url: string): Promise<void> {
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
