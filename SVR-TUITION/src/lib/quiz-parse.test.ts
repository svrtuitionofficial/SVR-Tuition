// Mirrors /home/user/SVR-Flutter-/test/quiz_parse_test.dart (itself a port of the RN scripts/quiz-parse.check.ts).
import { describe, expect, it } from 'vitest'
import { parseQuizText, resolveAnswer } from './quiz-parse'

describe('parseQuizText', () => {
  it('1. preamble + unnumbered questions, blank-line separated, no answers', () => {
    const chatgpt = `Assuming you mean Class 8 Maths – Unit 2, here are 3 MCQs.

The value of 2 + 2 is:
A) 3
B) 4
C) 5
D) 6

A triangle has how many sides?
A) 2
B) 3
C) 4
D) 5

The square root of 81 is:
A) 7
B) 8
C) 9
D) 10`
    const r = parseQuizText(chatgpt)
    expect(r.questions.length).toBe(3)
    expect(r.skipped).toBe(1) // the preamble line
    expect(r.questions[0].prompt).toBe('The value of 2 + 2 is:')
    expect(r.questions[1].options).toEqual(['2', '3', '4', '5'])
    expect(r.questions[2].correctIndex).toBe(-1)
  })

  it('2. numbered, lowercase options, "Ans:" lines, a starred option, points, explanation', () => {
    const r = parseQuizText(`1. Capital of India? (2 marks)
a) Mumbai
b) Delhi
c) Chennai
Ans: b
Explanation: New Delhi is the capital.
2) Largest planet
(a) Earth
(b) Jupiter *
(c) Mars
Q3. Water boils at
A. 90°C
B. 100°C
C. 110°C
Answer - 100°C`)
    expect(r.questions.length).toBe(3)
    expect(r.questions[0].prompt).toBe('Capital of India?')
    expect(r.questions[0].points).toBe(2)
    expect(r.questions[0].correctIndex).toBe(1)
    expect(r.questions[0].explanation).toBe('New Delhi is the capital.')
    expect(r.questions[1].correctIndex).toBe(1)
    expect(r.questions[1].options).toEqual(['Earth', 'Jupiter', 'Mars'])
    expect(r.questions[2].correctIndex).toBe(1)
  })

  it('3. inline options on one line + answer key block at the end + multi-line prompt', () => {
    const r = parseQuizText(`1. Which gas do plants absorb
during photosynthesis? A) Oxygen B) Carbon dioxide C) Nitrogen D) Helium
2. Fastest land animal: A) Lion B) Cheetah C) Horse D) Deer
Answer key
1. B
2 - B`)
    expect(r.questions.length).toBe(2)
    expect(r.questions[0].prompt).toBe('Which gas do plants absorb during photosynthesis?')
    expect(r.questions[0].options).toEqual(['Oxygen', 'Carbon dioxide', 'Nitrogen', 'Helium'])
    expect(r.questions[0].correctIndex).toBe(1)
    expect(r.questions[1].correctIndex).toBe(1)
  })

  it('4. inline key line, numeric options', () => {
    const r = parseQuizText(`What is 3 x 3?
1. 6
2. 9
3. 12
How many days in a week?
1. 5
2. 7
Answers: 1-B, 2-B`)
    expect(r.questions.length).toBe(2)
    expect(r.questions[0].options).toEqual(['6', '9', '12'])
    expect(r.questions[0].correctIndex).toBe(1)
    expect(r.questions[1].correctIndex).toBe(1)
  })

  it('5. inline options with the key appended as "n. X) text" lines, no heading, extra blank lines', () => {
    const r = parseQuizText(`1. The process by which green plants prepare food is called: A) Respiration B) Photosynthesis C) Transpiration D) Digestion


2. The green pigment present in leaves is: A) Haemoglobin B) Chlorophyll C) Carotene D) Xanthophyll


3. Which tissue transports water and minerals in plants? A) Phloem B) Xylem C) Cambium D) Cortex
1. B) Photosynthesis


2. B) Chlorophyll


3. B) Xylem
`)
    expect(r.questions.length).toBe(3)
    expect(r.skipped).toBe(0)
    expect(r.questions[0].prompt).toBe('The process by which green plants prepare food is called:')
    expect(r.questions[2].options).toEqual(['Phloem', 'Xylem', 'Cambium', 'Cortex'])
    expect(r.questions.map((q) => q.correctIndex)).toEqual([1, 1, 1])
  })

  it('5b. key lines without option text; capital-letter word must not be mistaken for an option', () => {
    const r = parseQuizText(`1. A triangle has how many sides?
A) 2
B) 3
2. B is the second letter. True?
A) Yes
B) No
1. B
2. A`)
    expect(r.questions.length).toBe(2)
    expect(r.questions.map((q) => q.correctIndex)).toEqual([1, 0])
  })

  it('5c. full 10 questions with answer key at the bottom', () => {
    const r = parseQuizText(`1. The process by which green plants prepare food is called: A) Respiration B) Photosynthesis C) Transpiration D) Digestion


2. The green pigment present in leaves is: A) Haemoglobin B) Chlorophyll C) Carotene D) Xanthophyll


3. The site of photosynthesis in a plant cell is: A) Nucleus B) Mitochondria C) Chloroplast D) Ribosome


4. The raw materials required for photosynthesis are: A) Oxygen and glucose B) Carbon dioxide and water C) Nitrogen and oxygen D) Glucose and oxygen


5. The gas released during photosynthesis is: A) Carbon dioxide B) Nitrogen C) Oxygen D) Hydrogen


6. The opening through which gaseous exchange occurs in leaves is called: A) Stomata B) Xylem C) Phloem D) Epidermis


7. Which tissue transports water and minerals in plants? A) Phloem B) Xylem C) Cambium D) Cortex


8. Which tissue transports prepared food in plants? A) Xylem B) Phloem C) Epidermis D) Meristem


9. The loss of water in the form of water vapour from plants is called: A) Respiration B) Transpiration C) Excretion D) Absorption


10. Which hormone promotes the growth of shoots in plants? A) Auxin B) Insulin C) Adrenaline D) Thyroxine
1. B) Photosynthesis


2. B) Chlorophyll


3. C) Chloroplast


4. B) Carbon dioxide and water


5. C) Oxygen


6. A) Stomata


7. B) Xylem


8. B) Phloem


9. B) Transpiration


10. A) Auxin`)
    expect(r.questions.length).toBe(10)
    expect(r.skipped).toBe(0)
    expect(r.questions.map((q) => q.correctIndex)).toEqual([1, 1, 2, 1, 2, 0, 1, 1, 1, 0])
    expect(r.questions[9].prompt).toBe('Which hormone promotes the growth of shoots in plants?')
    expect(r.questions[9].options).toEqual(['Auxin', 'Insulin', 'Adrenaline', 'Thyroxine'])
  })

  it('6. garbage in → nothing out, no crash', () => {
    const a = parseQuizText('hello\nworld')
    expect(a.questions).toEqual([])
    expect(a.skipped).toBe(1)
    const b = parseQuizText('')
    expect(b.questions).toEqual([])
    expect(b.skipped).toBe(0)
  })
})

describe('resolveAnswer', () => {
  it('resolves letters, option text and 1-based numbers', () => {
    const opts = ['Earth', 'Jupiter', 'Mars']
    expect(resolveAnswer('B', opts)).toBe(1)
    expect(resolveAnswer('(c)', opts)).toBe(2)
    expect(resolveAnswer('Option B is correct', opts)).toBe(1)
    expect(resolveAnswer('Jupiter', opts)).toBe(1)
    expect(resolveAnswer('3', opts)).toBe(2)
    expect(resolveAnswer('10', opts)).toBe(-1)
    expect(resolveAnswer('', opts)).toBe(-1)
  })
})
