import { Linking } from 'react-native'

/** Normalise an Indian mobile number to E.164 digits (no plus). Returns null if unusable. */
export function toWhatsAppNumber(raw: string | null | undefined): string | null {
  const digits = (raw || '').replace(/\D/g, '')
  if (digits.length === 10) return `91${digits}`
  if (digits.length === 12 && digits.startsWith('91')) return digits
  if (digits.length === 11 && digits.startsWith('0')) return `91${digits.slice(1)}`
  return digits.length >= 11 ? digits : null
}

/** Open WhatsApp chat with a prefilled message. Falls back to wa.me in the browser. */
export async function openWhatsApp(phone: string | null | undefined, text: string): Promise<boolean> {
  const num = toWhatsAppNumber(phone)
  if (!num) return false
  const q = encodeURIComponent(text)
  try { await Linking.openURL(`whatsapp://send?phone=${num}&text=${q}`); return true } catch {}
  try { await Linking.openURL(`https://wa.me/${num}?text=${q}`); return true } catch { return false }
}
