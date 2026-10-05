/** Validation of the public enquiry form (pure, unit tested). */
import { cleanText } from '@/lib/sanitize'
import { normalizeIndianMobile } from './template'

export type Enquiry = {
  name: string
  standard: string
  parentName: string | null
  phone: string
  area: string | null
  board: string | null
  subjects: string[]
  notes: string | null
  referralCode: string | null
}

export function parseEnquiry(raw: unknown): Enquiry | { error: string } {
  const b = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>
  const name = cleanText(b.name, 80)
  if (name.length < 2) return { error: 'Enter the student name' }
  const standard = cleanText(b.standard, 40)
  if (!standard) return { error: 'Choose the class / standard' }
  const phone = normalizeIndianMobile(b.phone)
  if (!phone) return { error: 'Enter a valid 10-digit mobile number' }
  if (b.consent !== true) return { error: 'Please allow us to contact you about admission' }
  const list = Array.isArray(b.subjects) ? b.subjects : typeof b.subjects === 'string' ? b.subjects.split(',') : []
  const subjects = [...new Set(list.map((s) => cleanText(s, 40)).filter(Boolean))].slice(0, 10)
  const code = cleanText(b.referralCode, 40).toUpperCase().replace(/[^A-Z0-9-]/g, '')
  return {
    name,
    standard,
    parentName: cleanText(b.parentName, 80) || null,
    phone,
    area: cleanText(b.area, 120) || null,
    board: cleanText(b.board, 40) || null,
    subjects,
    notes: cleanText(b.message, 500, true) || null,
    referralCode: code || null,
  }
}
