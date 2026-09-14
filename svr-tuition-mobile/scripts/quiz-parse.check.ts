// Run: node scripts/quiz-parse.check.ts  (Node 22.6+ strips types natively)
import assert from 'node:assert/strict'
import { parseQuizText } from '../src/lib/quiz-parse.ts'

// 1. Preamble + unnumbered questions, blank-line separated, no answers.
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
let r = parseQuizText(chatgpt)
assert.equal(r.questions.length, 3)
assert.equal(r.skipped, 1) // the preamble line
assert.equal(r.questions[0].prompt, 'The value of 2 + 2 is:')
assert.deepEqual(r.questions[1].options, ['2', '3', '4', '5'])
assert.equal(r.questions[2].correctIndex, -1)

// 2. Numbered, lowercase options, "Ans:" lines, a starred option, points, explanation.
r = parseQuizText(`1. Capital of India? (2 marks)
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
assert.equal(r.questions.length, 3)
assert.equal(r.questions[0].prompt, 'Capital of India?')
assert.equal(r.questions[0].points, 2)
assert.equal(r.questions[0].correctIndex, 1)
assert.equal(r.questions[0].explanation, 'New Delhi is the capital.')
assert.equal(r.questions[1].correctIndex, 1)
assert.deepEqual(r.questions[1].options, ['Earth', 'Jupiter', 'Mars'])
assert.equal(r.questions[2].correctIndex, 1)

// 3. Inline options on one line + answer key block at the end + multi-line prompt.
r = parseQuizText(`1. Which gas do plants absorb
during photosynthesis? A) Oxygen B) Carbon dioxide C) Nitrogen D) Helium
2. Fastest land animal: A) Lion B) Cheetah C) Horse D) Deer
Answer key
1. B
2 - B`)
assert.equal(r.questions.length, 2)
assert.equal(r.questions[0].prompt, 'Which gas do plants absorb during photosynthesis?')
assert.deepEqual(r.questions[0].options, ['Oxygen', 'Carbon dioxide', 'Nitrogen', 'Helium'])
assert.equal(r.questions[0].correctIndex, 1)
assert.equal(r.questions[1].correctIndex, 1)

// 4. Inline key line, numeric options.
r = parseQuizText(`What is 3 x 3?
1. 6
2. 9
3. 12
How many days in a week?
1. 5
2. 7
Answers: 1-B, 2-B`)
assert.equal(r.questions.length, 2)
assert.deepEqual(r.questions[0].options, ['6', '9', '12'])
assert.equal(r.questions[0].correctIndex, 1)
assert.equal(r.questions[1].correctIndex, 1)

// 5. Garbage in → nothing out, no crash.
assert.deepEqual(parseQuizText('hello\nworld'), { questions: [], skipped: 1 })
assert.deepEqual(parseQuizText(''), { questions: [], skipped: 0 })

console.log('quiz-parse: all checks passed')
