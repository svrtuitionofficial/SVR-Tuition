/**
 * Turns loosely formatted MCQ text (pasted from ChatGPT, WhatsApp, a PDF, notes…) into quiz questions.
 * Handles: numbered or unnumbered questions, options as "A)", "a.", "(b)", "C -", "1.", inline "A) x B) y",
 * answers as "Ans: B" / "Answer - option text", "*" or "✓" marked options, and an "Answer key" block at the end.
 * Preamble text (anything before the first question that has options) is dropped.
 */
export type ParsedQuestion = { prompt: string; options: string[]; correctIndex: number; points: number; explanation?: string }

const OPT_RE = /^\s*[([]?([A-Ha-h]|[1-8])[)\].:\-–]\s*(.+?)\s*$/
const INLINE_SPLIT = /\s+(?=[([]?[A-Ha-h][)\].]\s*\S)/
const INLINE_AT = /(?:^|(?<=\s))[([]?[A-Ha-h][)\].]\s*\S/
const ANS_RE = /^\s*(?:ans(?:wer)?|correct(?:\s+(?:answer|option))?|key)\s*[:\-–=]\s*(.+?)\s*$/i
const EXPL_RE = /^\s*(?:explanation|reason|solution|hint)\s*[:\-–]\s*(.+?)\s*$/i
const KEY_HEAD_RE = /^\s*(?:answers?|answer\s*key|key)\s*[:\-–]?\s*$/i
const KEY_PREFIX_RE = /^\s*(?:answers?|answer\s*key|key)\s*[:\-–]/i
const KEY_PAIR_RE = /(\d{1,3})\s*[)\].:\-–=]?\s*[(]?([A-Ha-h])[)]?(?=[\s,;|]|$)/g
const NUM_RE = /^\s*(?:q(?:uestion)?\s*\.?\s*)?\d{1,3}\s*[)\].:\-–]\s*/i
const POINTS_RE = /[([]\s*(\d{1,2})\s*(?:marks?|pts?|points?)\s*[)\]]\s*$/i
const MARK_RE = /^[*✓✔]\s*|\s*[*✓✔]$|\s*\((?:correct|✓)\)$/i

const letterIndex = (s: string) => {
  const c = s.trim().toUpperCase()
  if (/^[A-H]$/.test(c)) return c.charCodeAt(0) - 65
  if (/^[1-8]$/.test(c)) return Number(c) - 1
  return -1
}

type Draft = { prompt: string[]; options: string[]; correct: number; explanation?: string }

export function parseQuizText(text: string): { questions: ParsedQuestion[]; skipped: number } {
  const lines = text.replace(/\r/g, '').split('\n')
  const questions: ParsedQuestion[] = []
  const key = new Map<number, number>()
  let skipped = 0
  let cur = null as Draft | null // closures reassign it; "as" stops TS narrowing it to never
  let inKeyBlock = false
  let blankBreak = false // blank line after a prompt with no options yet: next plain line is a new block, not a continuation

  const finish = () => {
    if (!cur) return
    const prompt = cur.prompt.join(' ').replace(/\s+/g, ' ').trim()
    if (cur.options.length >= 2 && prompt) {
      let points = 1
      const pm = prompt.match(POINTS_RE)
      if (pm) points = Math.max(1, Number(pm[1]))
      questions.push({ prompt: pm ? prompt.replace(POINTS_RE, '').trim() : prompt, options: cur.options, correctIndex: cur.correct, points, ...(cur.explanation ? { explanation: cur.explanation } : {}) })
    } else if (prompt || cur.options.length) skipped++
    cur = null
  }

  const addOption = (raw: string) => {
    if (!cur) return
    const marked = MARK_RE.test(raw)
    const clean = raw.replace(MARK_RE, '').trim()
    if (!clean) return
    if (marked) cur.correct = cur.options.length
    cur.options.push(clean)
  }

  const setAnswer = (val: string) => {
    if (!cur) return
    const v = val.replace(/^option\s*/i, '').replace(/[).]$/, '').trim()
    const li = letterIndex(v)
    if (li >= 0) { cur.correct = li; return }
    const byText = cur.options.findIndex((o) => o.toLowerCase() === v.toLowerCase())
    if (byText >= 0) cur.correct = byText
  }

  // Plain text: starts a new question if the current one already has options (or was cut off by a blank line), else extends the prompt.
  const pushText = (line: string) => {
    if (cur && (cur.options.length || blankBreak)) finish()
    blankBreak = false
    if (!cur) cur = { prompt: [], options: [], correct: -1 }
    cur.prompt.push(cur.prompt.length === 0 ? line.replace(NUM_RE, '') : line)
  }

  const nextLine = (from: number) => { for (let j = from + 1; j < lines.length; j++) { const t = lines[j].trim(); if (t) return t } return '' }

  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim()
    if (!line) { if (cur && cur.options.length === 0 && cur.prompt.length) blankBreak = true; continue }

    // Answer-key block: "Answers: 1-B 2-C 3-A" or a heading followed by "1. B" lines.
    const pairs = [...line.matchAll(KEY_PAIR_RE)]
    if (KEY_HEAD_RE.test(line)) { finish(); inKeyBlock = true; continue }
    if (inKeyBlock && pairs.length && line.replace(KEY_PAIR_RE, '').replace(/[\s,;|]/g, '') === '') { pairs.forEach((p) => key.set(Number(p[1]), letterIndex(p[2]))); continue }
    if (pairs.length && (pairs.length >= 3 || KEY_PREFIX_RE.test(line)) && line.replace(KEY_PAIR_RE, '').replace(/^\s*(?:answers?|answer\s*key|key)\s*[:\-–]?/i, '').replace(/[\s,;|]/g, '') === '') { finish(); pairs.forEach((p) => key.set(Number(p[1]), letterIndex(p[2]))); inKeyBlock = true; continue }
    inKeyBlock = false

    const ans = line.match(ANS_RE)
    if (ans && cur?.options.length) { setAnswer(ans[1]); continue }
    const expl = line.match(EXPL_RE)
    if (expl && cur?.options.length) { cur.explanation = expl[1]; continue }

    // "A) foo B) bar C) baz" on one line, optionally with the question text in front of it.
    const inlineAt = line.search(INLINE_AT)
    if (inlineAt >= 0) {
      const parts = line.slice(inlineAt).trim().split(INLINE_SPLIT).filter(Boolean)
      if (parts.length >= 2 && parts.every((p) => OPT_RE.test(p))) {
        const prefix = line.slice(0, inlineAt).trim()
        if (prefix) pushText(prefix)
        if (cur) { blankBreak = false; parts.forEach((p) => addOption(p.match(OPT_RE)![2])) }
        continue
      }
    }
    const opt = line.match(OPT_RE)
    // "1." can start a question or a numeric option. It is an option only when it continues the sequence
    // (1 → 2 → 3) and the line after it is not a lettered option.
    const numbered = !!opt && /^[1-8]$/.test(opt[1])
    const numericOption = numbered && !!cur && cur.prompt.length > 0 && Number(opt![1]) === cur.options.length + 1 && !/^\s*[([]?[A-Ha-h][)\].:\-–]\s*\S/.test(nextLine(i))
    if (opt && cur && (!numbered || numericOption)) { blankBreak = false; addOption(opt[2]); continue }

    pushText(line)
  }
  finish()

  if (key.size) questions.forEach((q, i) => { const k = key.get(i + 1); if (k !== undefined && k >= 0 && k < q.options.length && q.correctIndex < 0) q.correctIndex = k })
  return { questions, skipped }
}
