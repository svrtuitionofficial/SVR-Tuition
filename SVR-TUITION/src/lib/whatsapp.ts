/**
 * WhatsApp deep links (port of the Flutter app's lib/whatsapp.dart).
 */
import { isStagingWhatsAppBlocked } from '@/lib/staging-guard'

/** Normalise an Indian mobile number to E.164 digits (no plus). Returns null if unusable. */
export function toWhatsAppNumber(raw?: string | null): string | null {
  const digits = (raw ?? '').replace(/\D/g, '')
  if (digits.length === 10) return `91${digits}`
  if (digits.length === 12 && digits.startsWith('91')) return digits
  if (digits.length === 11 && digits.startsWith('0')) return `91${digits.slice(1)}`
  return digits.length >= 11 ? digits : null
}

/** `https://wa.me/<number>?text=...` for a phone number, or null when the number is unusable or blocked in staging. */
export function whatsAppUrl(phone: string | null | undefined, text: string): string | null {
  if (isStagingWhatsAppBlocked()) return null
  const num = toWhatsAppNumber(phone)
  if (!num) return null
  return `https://wa.me/${num}?text=${encodeURIComponent(text)}`
}

/** Open a WhatsApp chat with a prefilled message in a new tab. Returns false when unusable or blocked in staging. */
export function openWhatsApp(phone: string | null | undefined, text: string): boolean {
  if (isStagingWhatsAppBlocked()) {
    console.info('[STAGING SANDBOX] Blocked outbound WhatsApp handoff')
    return false
  }
  const url = whatsAppUrl(phone, text)
  if (!url) return false
  if (typeof window !== 'undefined') window.open(url, '_blank', 'noopener,noreferrer')
  return true
}
