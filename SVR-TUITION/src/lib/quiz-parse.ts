/**
 * Turns loosely formatted MCQ text (pasted from ChatGPT, WhatsApp, a PDF, notes…) into quiz questions.
 * Handles: numbered or unnumbered questions, options as "A)", "a.", "(b)", "C -", "1.", inline "A) x B) y",
 * answers as "Ans: B" / "Answer - option text" / "Ans: B) text" / trailing "Ans: B" on inline lines,
 * "*" or "✓" marked options, and an "Answer key" block at the end (with or without heading).
 * Preamble text (anything before the first question that has options) is dropped.
 *
 * Port of the Flutter app's `lib/lib/quiz_parse.dart` (itself a port of the RN `src/lib/quiz-parse.ts`).
 */
export type ParsedQuestion = { prompt: string; options: string[]; correctIndex: number; points: number; explanation?: string }

export type ParseQuizResult = { questions: ParsedQuestion[]; skipped: number }

const OPT_RE = /^\s*[*✓✔]?\s*[([]?([A-Ha-h]|[1-8])[)\].:\-–]\s*(.+?)\s*$/
const INLINE_SPLIT = /\s+(?=[([]?[A-Ha-h][)\].]\s*\S)/
const INLINE_AT = /(?:^|(?<=\s))[([]?[A-Ha-h][)\].]\s*\S/
const ANS_RE = /^\s*(?:(?:correct\s+)?(?:ans(?:wer)?|solution|key)|correct(?:\s+(?:answer|option|choice))?|right\s+answer|correct)\s*(?:[:\-–=.]|\s+is\s*[:\-–=.]?|\s+)\s*(.+?)\s*$/i
const OPT_CORRECT_RE = /^\s*option\s+[([]?([A-Ha-h]|[1-8])[)\]]?(?:\s+is\s+correct)?\s*$/i
const EXPL_RE = /^\s*(?:explanation|reason|solution|hint)\s*[:\-–.]\s*(.+?)\s*$/i
const KEY_HEAD_RE = /^\s*(?:answers?|answer\s*key|key|solutions?|keys)\s*[:\-–.]?\s*$/i
const KEY_PREFIX_RE = /^\s*(?:answers?|answer\s*key|key|solutions?|keys)\s*[:\-–.]/i
const KEY_LINE_RE = /^\s*(?:q(?:uestion)?\s*\.?\s*|ans(?:wer)?\s*[:\-–.]?\s*)?(\d{1,3})\s*[)\].:\-–=]\s*(.+)$/i
const KEY_PAIR_RE = /(?:q(?:uestion)?\s*\.?\s*)?(\d{1,3})\s*[)\].:\-–=]?\s*[([]?([A-Ha-h1-8])[)\]]?(?=[\s,;|]|$)/gi
const NUM_RE = /^\s*(?:q(?:uestion)?\s*\.?\s*)?\d{1,3}\s*[)\].:\-–]\s*/i
const POINTS_RE = /[([]\s*(\d{1,2})\s*(?:marks?|pts?|points?)\s*[)\]]\s*$/i
const MARK_RE = /^[*✓✔]\s*|\s*[*✓✔]$|^\s*[*✓✔]\s*|[([{\-–]\s*(?:correct(?:\s+answer)?|ans(?:wer)?|true|✓)\s*[)\]}]/i
const TRAILING_ANS_RE = /(?:[([{\s–\-,;|]+|^)(?:ans(?:wer)?|correct(?:\s+(?:answer|option|choice))?|key|solution)\s*(?:[:\-–=.]|\s+is\s*[:\-–=.]?|\s+)\s*([([]?[A-Ha-h1-8][)\]]?|\S+.*?)[)\]}]?\s*$/i
const PROMPT_ANS_RE = /(?:[([{\s–\-,;]+)(?:ans(?:wer)?|correct(?:\s+(?:answer|option|choice))?|key)\s*(?:[:\-–=.]|\s+is\s*[:\-–=.]?|\s+)\s*([([]?[A-Ha-h1-8][)\]]?|\S+.*?)[)\]}]?\s*$/i
const MARKED_START_RE = /^[*✓✔]/
const LETTER_OPT_START_RE = /^\s*[([]?[A-Ha-h][)\].:\-–]\s*\S/
const KEY_PREFIX_LOOSE_RE = /^\s*(?:answers?|answer\s*key|key|solutions?|keys)\s*[:\-–.]?/i
const SEP_RE = /[\s,;|–\-]/g

export function letterIndex(s: string | null | undefined): number {
  if (!s) return -1
  const c = s.trim().toUpperCase()
  if (/^[A-H]$/.test(c)) return c.charCodeAt(0) - 65
  if (/^[1-8]$/.test(c)) return Number(c) - 1
  return -1
}

export function resolveAnswer(val: string | null | undefined, options: string[] = []): number {
  if (!val) return -1
  let s = val.trim().replace(/^(?:option|choice|opt)\s*[:\-–.]?\s*/i, '').trim()
  s = s.replace(/\s+is\s+correct\s*$/i, '').trim()

  // 1. Check for leading letter e.g. "B) 4", "(B) Photosynthesis", "B. text", "B - text", "B"
  const m = s.match(/^[([]?\s*([A-Ha-h]|[1-8])\s*[)\]]?\s*(?:[.:\-–=]|\s+is\s*|\s+|$)\s*(.*)$/i)
  if (m) {
    const li = letterIndex(m[1])
    if (li >= 0 && (options.length === 0 || li < options.length)) return li
  }

  // 2. Direct clean single character e.g. "(B)", "B", "b"
  const single = s.replace(/^[([{\s"']+|[)\]}\s"']+$/g, '')
  const li2 = letterIndex(single)
  if (li2 >= 0 && (options.length === 0 || li2 < options.length)) return li2

  // 3. Match against option text if options are provided
  if (options.length > 0) {
    const withoutPrefix = s.replace(/^[([]?[A-Ha-h1-8][)\]}\s.:\-–=]+/, '').trim()
    const candidates = [s, withoutPrefix].filter(Boolean)
    for (const cand of candidates) {
      const exact = options.findIndex((o) => o.trim().toLowerCase() === cand.toLowerCase())
      if (exact >= 0) return exact
    }
    const norm = (str: string) => str.toLowerCase().replace(/[^a-z0-9]/g, '')
    const ns = norm(withoutPrefix || s)
    if (ns.length >= 2) {
      const byNorm = options.findIndex((o) => {
        const no = norm(o)
        return no === ns || (no.length >= 3 && ns.length >= 3 && (no.includes(ns) || ns.includes(no)))
      })
      if (byNorm >= 0) return byNorm
    }
  }

  // 4. Numeric option e.g. "2" for 2nd option
  const n = single === '' ? 0 : Number(single)
  if (!Number.isNaN(n) && n >= 1 && options.length >= n && Number.isInteger(n)) return n - 1

  return -1
}

type Draft = { prompt: string[]; options: string[]; correct: number; explanation?: string }

export function parseQuizText(text: string): ParseQuizResult {
  const lines = text.replace(/\r/g, '').split('\n')
  const questions: ParsedQuestion[] = []
  const key = new Map<number, number>()
  let skipped = 0
  let cur = null as Draft | null
  let inKeyBlock = false
  let blankBreak = false

  const finish = () => {
    const c = cur
    if (!c) return
    const prompt = c.prompt.join(' ').replace(/\s+/g, ' ').trim()
    if (c.options.length >= 2 && prompt) {
      let points = 1
      const pm = prompt.match(POINTS_RE)
      if (pm) points = Math.max(1, Number(pm[1]))
      questions.push({
        prompt: pm ? prompt.replace(POINTS_RE, '').trim() : prompt,
        options: c.options,
        correctIndex: c.correct,
        points,
        ...(c.explanation ? { explanation: c.explanation } : {}),
      })
    } else if (prompt || c.options.length) {
      skipped++
    }
    cur = null
  }

  const addOption = (raw: string) => {
    const c = cur
    if (!c) return
    const marked = MARK_RE.test(raw)
    const clean = raw.replace(MARK_RE, '').trim()
    if (!clean) return
    if (marked) c.correct = c.options.length
    c.options.push(clean)
  }

  const setAnswer = (val: string) => {
    const c = cur
    if (!c) return
    const ans = resolveAnswer(val, c.options)
    if (ans >= 0) c.correct = ans
  }

  const pushText = (rawLine: string) => {
    if (cur && (cur.options.length || blankBreak)) finish()
    blankBreak = false
    if (!cur) cur = { prompt: [], options: [], correct: -1 }
    const c: Draft = cur

    let line = rawLine
    if (c.prompt.length === 0) {
      line = line.replace(NUM_RE, '')
      // Check if the prompt line has an embedded answer e.g. "(Ans: B)"
      const pm = line.match(PROMPT_ANS_RE)
      if (pm) {
        const ans = resolveAnswer(pm[1], c.options)
        if (ans >= 0) c.correct = ans
        line = line.replace(PROMPT_ANS_RE, '').trim()
      }
    }
    if (line) c.prompt.push(line)
  }

  const nextLine = (from: number) => {
    for (let j = from + 1; j < lines.length; j++) {
      const t = lines[j].trim()
      if (t) return t
    }
    return ''
  }

  for (let i = 0; i < lines.length; i++) {
    let line = lines[i].trim()
    if (!line) {
      if (cur && cur.options.length === 0 && cur.prompt.length) blankBreak = true
      continue
    }

    // 1. Heading indicating start of answer key block
    if (KEY_HEAD_RE.test(line)) {
      finish()
      inKeyBlock = true
      continue
    }

    // 2. Answer key lines e.g. "1. B) Photosynthesis", "1. B", "1. Photosynthesis", "Q1: B"
    const keyLine = line.match(KEY_LINE_RE)
    const maxQ = questions.length + (cur && cur.options.length >= 2 ? 1 : 0)
    if (keyLine && (inKeyBlock || (Number(keyLine[1]) <= maxQ && maxQ > 0))) {
      const qNum = Number(keyLine[1])
      const targetOpts = qNum <= questions.length ? questions[qNum - 1].options : (cur?.options ?? [])
      const resolved = resolveAnswer(keyLine[2], targetOpts)
      if (resolved >= 0 || inKeyBlock) {
        finish()
        if (resolved >= 0) key.set(qNum, resolved)
        inKeyBlock = true
        continue
      }
    }

    // 3. Answer key pairs: "Answers: 1-B, 2-B, 3-C..." or "1.B 2.B 3.C"
    const pairs = [...line.matchAll(KEY_PAIR_RE)]
    if (inKeyBlock && pairs.length && line.replace(KEY_PAIR_RE, '').replace(SEP_RE, '') === '') {
      for (const p of pairs) key.set(Number(p[1]), letterIndex(p[2]))
      continue
    }
    if (
      pairs.length &&
      (pairs.length >= 3 || KEY_PREFIX_RE.test(line)) &&
      line.replace(KEY_PAIR_RE, '').replace(KEY_PREFIX_LOOSE_RE, '').replace(SEP_RE, '') === ''
    ) {
      finish()
      for (const p of pairs) key.set(Number(p[1]), letterIndex(p[2]))
      inKeyBlock = true
      continue
    }
    inKeyBlock = false

    // 4. Dedicated Answer line e.g. "Ans: B", "Answer: (B) Photosynthesis", "Ans. B", "Correct: B"
    const ans = line.match(ANS_RE)
    if (ans && cur && cur.options.length) {
      setAnswer(ans[1])
      continue
    }

    const optCorrect = line.match(OPT_CORRECT_RE)
    if (optCorrect && cur && cur.options.length) {
      setAnswer(optCorrect[1])
      continue
    }

    // 5. Explanation line
    const expl = line.match(EXPL_RE)
    if (expl && cur && cur.options.length) {
      cur.explanation = expl[1]
      continue
    }

    // 6. Check for trailing answer at the end of the line (e.g. "... D) 6 Ans: B")
    let trailingAns = ''
    const tm = line.match(TRAILING_ANS_RE)
    if (tm) {
      trailingAns = tm[1]
      line = line.slice(0, tm.index).trim()
    }

    // 7. Inline options: "A) foo B) bar C) baz", optionally preceded by prompt
    const inlineAt = line.search(INLINE_AT)
    if (inlineAt >= 0) {
      const parts = line.slice(inlineAt).trim().split(INLINE_SPLIT).filter(Boolean)
      if (parts.length >= 2 && parts.every((p) => OPT_RE.test(p))) {
        const prefix = line.slice(0, inlineAt).trim()
        if (prefix) pushText(prefix)
        if (cur) {
          blankBreak = false
          for (const p of parts) {
            const m = p.match(OPT_RE)!
            const isMarked = MARKED_START_RE.test(p.trim())
            addOption(m[2])
            if (isMarked && cur) cur.correct = cur.options.length - 1
          }
          if (trailingAns) setAnswer(trailingAns)
        }
        continue
      }
    }

    // 8. Single option line: "A) foo" or "1. foo"
    const opt = line.match(OPT_RE)
    const numbered = !!opt && /^[1-8]$/.test(opt[1])
    const numericOption =
      numbered && !!cur && cur.prompt.length > 0 && Number(opt![1]) === cur.options.length + 1 && !LETTER_OPT_START_RE.test(nextLine(i))
    if (opt && cur && (!numbered || numericOption)) {
      blankBreak = false
      const isMarked = MARKED_START_RE.test(line.trim())
      addOption(opt[2])
      if (isMarked) cur.correct = cur.options.length - 1
      if (trailingAns) setAnswer(trailingAns)
      continue
    }

    // 9. Plain text line (question prompt or continuation)
    pushText(line)
    if (trailingAns && cur) setAnswer(trailingAns)
  }
  finish()

  // Apply answer key mappings
  if (key.size) {
    questions.forEach((q, i) => {
      const k = key.get(i + 1)
      if (k !== undefined && k >= 0 && k < q.options.length && q.correctIndex < 0) q.correctIndex = k
    })
  }

  return { questions, skipped }
}
