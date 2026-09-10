/**
 * Share text content as a file (CSV exports, ICS calendars, receipts).
 * Replaces Blob + `<a download>` on the web.
 */
import * as Sharing from 'expo-sharing'
import { Directory, File, Paths } from 'expo-file-system'
import { Share } from 'react-native'

export async function shareTextFile(content: string, fileName: string, mimeType: string): Promise<string> {
  const dir = new Directory(Paths.cache, 'exports')
  if (!dir.exists) dir.create({ intermediates: true, idempotent: true })
  const file = new File(dir, fileName)
  if (file.exists) file.delete()
  file.create()
  file.write(content)
  if (await Sharing.isAvailableAsync()) {
    await Sharing.shareAsync(file.uri, { mimeType, dialogTitle: fileName })
  } else {
    await Share.share({ message: content, title: fileName })
  }
  return file.uri
}

export async function shareText(message: string, title?: string): Promise<void> {
  await Share.share({ message, title })
}

/** CSV cell quoting identical to web csv-export.ts */
export function csvCell(value: unknown): string {
  if (value === null || value === undefined) return ''
  const s = String(value)
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
}

export function toCsv(headers: string[], rows: unknown[][]): string {
  return [headers.map(csvCell).join(','), ...rows.map((r) => r.map(csvCell).join(','))].join('\n')
}
