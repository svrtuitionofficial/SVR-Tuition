/**
 * Parses SVR Tuition student ID card QR payloads (`svr:student:<uuid>`) and
 * short printed student codes (`SVR-<8hex>`).
 */
const UUID_RE = /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/
const QR_PREFIX_RE = /^svr:student:([0-9a-fA-F-]+)$/i
const CODE_RE = /^SVR-([0-9a-fA-F]{8})$/i

export type ParsedStudentScan =
  | { studentId: string; codePrefix: null }
  | { studentId: null; codePrefix: string }

export function parseStudentQrOrCode(raw: string): ParsedStudentScan | null {
  const trimmed = raw.trim()
  if (!trimmed) return null

  const qrMatch = QR_PREFIX_RE.exec(trimmed)
  if (qrMatch) {
    const id = qrMatch[1].toLowerCase()
    return UUID_RE.test(id) ? { studentId: id, codePrefix: null } : null
  }

  if (UUID_RE.test(trimmed)) {
    return { studentId: trimmed.toLowerCase(), codePrefix: null }
  }

  const codeMatch = CODE_RE.exec(trimmed)
  if (codeMatch) {
    return { studentId: null, codePrefix: codeMatch[1].toUpperCase() }
  }

  return null
}

export function matchStudentIdFromScan(raw: string, studentIds: Iterable<string>): string | null {
  const parsed = parseStudentQrOrCode(raw)
  if (!parsed) return null

  if (parsed.studentId !== null) {
    for (const id of studentIds) {
      if (id.toLowerCase() === parsed.studentId) return id
    }
    return null
  }

  const prefix = parsed.codePrefix
  if (prefix === null) return null
  let found: string | null = null
  for (const id of studentIds) {
    const hex = id.replace(/-/g, '').toUpperCase()
    if (hex.startsWith(prefix)) {
      if (found && found !== id) return null
      found = id
    }
  }
  return found
}
