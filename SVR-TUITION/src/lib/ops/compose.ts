/** Validation of a composer request (send now / schedule). Pure: unit tested. */
import { cleanText, sanitizeUUID } from '@/lib/sanitize'
import { parseAudience, type Audience } from './audience'
import { CHANNELS, REPEATS, SEND_TO, TEMPLATE_CATEGORIES, type Channel, type Repeat, type SendTo } from './template'

export type ComposeRequest = {
  title: string
  body: string
  templateId: string | null
  category: string
  audience: Audience
  audienceLabel: string | null
  sendTo: SendTo
  channels: Channel[]
  /** null = send now. */
  sendAt: Date | null
  repeat: Repeat
}

/** Furthest a message may be scheduled ahead. */
const MAX_AHEAD_MS = 180 * 86_400_000

export function parseCompose(raw: unknown, now: Date = new Date()): ComposeRequest | { error: string } {
  const b = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>
  const title = cleanText(b.title, 100)
  const body = cleanText(b.body, 1000, true)
  if (!title) return { error: 'Add a title' }
  if (!body) return { error: 'Write the message' }
  const channels = [...new Set(Array.isArray(b.channels) ? b.channels : [])].filter((c): c is Channel => (CHANNELS as readonly unknown[]).includes(c))
  if (!channels.length) return { error: 'Choose at least one channel' }
  const sendTo = (SEND_TO as readonly unknown[]).includes(b.sendTo) ? (b.sendTo as SendTo) : 'parents'
  const repeat = (REPEATS as readonly unknown[]).includes(b.repeat) ? (b.repeat as Repeat) : 'none'
  const category = (TEMPLATE_CATEGORIES as readonly unknown[]).includes(b.category) ? String(b.category) : 'general'

  let sendAt: Date | null = null
  if (b.sendAt !== undefined && b.sendAt !== null && b.sendAt !== '') {
    const t = typeof b.sendAt === 'string' ? Date.parse(b.sendAt) : NaN
    if (!Number.isFinite(t)) return { error: 'Invalid schedule time' }
    // A minute of slack: "now" picked on the phone a moment ago is still a send-now.
    if (t < now.getTime() - 60_000) return { error: 'The scheduled time is in the past' }
    if (t > now.getTime() + MAX_AHEAD_MS) return { error: 'Schedule at most 180 days ahead' }
    sendAt = t <= now.getTime() + 60_000 ? null : new Date(t)
  }
  if (repeat !== 'none' && !sendAt) return { error: 'Pick the first send time for a repeating message' }

  const audience = parseAudience(b.audience)
  if (!audience.all && !audience.batchIds?.length && !audience.studentIds?.length) return { error: 'Choose who should receive this message' }

  return {
    title,
    body,
    templateId: typeof b.templateId === 'string' ? sanitizeUUID(b.templateId) : null,
    category,
    audience,
    audienceLabel: cleanText(b.audienceLabel, 200) || null,
    sendTo,
    channels,
    sendAt,
    repeat,
  }
}
