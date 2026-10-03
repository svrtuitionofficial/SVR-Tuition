import type { ParsedQuestion } from '@/lib/quiz-parse'

/** ParsedQuestion + editor id (Flutter `_Q`, RN `Q`). `correctIndex` is -1 until an answer is picked. */
export type Q = ParsedQuestion & { id: string }

export type BatchLite = { id: string; name: string; subject: string }

export const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F']

export const newId = () => `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`

export const blankQ = (): Q => ({ id: newId(), prompt: '', options: ['', '', '', ''], correctIndex: -1, points: 1 })

export const fromParsed = (p: ParsedQuestion): Q => ({ ...p, options: [...p.options], id: newId() })

export const errMsg = (e: unknown, fallback = '') => (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string' ? (e as { message: string }).message : fallback)

/** Table/column/relationship not deployed yet → treat as empty, no error toast. */
export const SCHEMA_MISSING_CODES = new Set(['42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204', 'PGRST200'])
