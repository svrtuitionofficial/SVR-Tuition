/**
 * Tutor broadcast history (port of the Flutter app's screens/tutor/broadcasts_screen.dart grouping).
 * The batch route (`/api/tutor/batches/[batchId]/message`) inserts one `messages` row per student with the
 * text `'<title>\n\n<body>'`; this rebuilds each send from the tutor's sent rows.
 */

export interface BroadcastRecipient {
  id: string
  read: boolean
}

export interface Broadcast {
  text: string
  sentAt: string
  recipients: BroadcastRecipient[]
}

export interface SentMessageRow {
  receiver_id: string | null
  text: string | null
  is_read: boolean | null
  created_at: string | null
}

export function broadcastTitle(b: Pick<Broadcast, 'text'>): string {
  return b.text.split('\n')[0].trim()
}

export function broadcastBody(b: Pick<Broadcast, 'text'>): string {
  const i = b.text.indexOf('\n')
  return i >= 0 ? b.text.slice(i).trim() : ''
}

export function broadcastReadCount(b: Pick<Broadcast, 'recipients'>): number {
  return b.recipients.filter((r) => r.read).length
}

interface Group {
  text: string
  sentAt: string
  last: number
  to: Map<string, boolean>
}

/**
 * Rebuilds broadcasts from the tutor's sent `messages` rows: identical text sent within `windowMs` of the
 * previous copy is one send. Only groups reaching 2+ distinct students count (a 1:1 chat reply is not a
 * broadcast). Newest first; a student listed twice (same text to two of their batches) counts once.
 */
export function groupBroadcasts(rows: SentMessageRow[], windowMs = 2 * 60 * 1000): Broadcast[] {
  const parsed = rows
    .map((r) => {
      const at = Date.parse(String(r.created_at ?? ''))
      return { at, raw: String(r.created_at ?? ''), text: String(r.text ?? ''), to: String(r.receiver_id ?? ''), read: r.is_read === true }
    })
    .filter((p) => !Number.isNaN(p.at))
    .sort((a, b) => b.at - a.at)

  const groups: Group[] = []
  const open = new Map<string, Group>()
  for (const p of parsed) {
    if (!p.text.trim() || !p.to) continue
    let g = open.get(p.text)
    if (!g || g.last - p.at > windowMs) {
      g = { text: p.text, sentAt: p.raw, last: p.at, to: new Map() }
      open.set(p.text, g)
      groups.push(g)
    }
    g.last = p.at
    if (!g.to.has(p.to)) g.to.set(p.to, p.read)
  }
  return groups
    .filter((g) => g.to.size >= 2)
    .map((g) => ({ text: g.text, sentAt: g.sentAt, recipients: [...g.to.entries()].map(([id, read]) => ({ id, read })) }))
}
