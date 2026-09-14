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

// 5. Inline options with the key appended as "n. X) text" lines, no heading, extra blank lines.
r = parseQuizText(`1. The process by which green plants prepare food is called: A) Respiration B) Photosynthesis C) Transpiration D) Digestion


2. The green pigment present in leaves is: A) Haemoglobin B) Chlorophyll C) Carotene D) Xanthophyll


3. Which tissue transports water and minerals in plants? A) Phloem B) Xylem C) Cambium D) Cortex
1. B) Photosynthesis


2. B) Chlorophyll


3. B) Xylem
`)
assert.equal(r.questions.length, 3)
assert.equal(r.skipped, 0)
assert.equal(r.questions[0].prompt, 'The process by which green plants prepare food is called:')
assert.deepEqual(r.questions[2].options, ['Phloem', 'Xylem', 'Cambium', 'Cortex'])
assert.deepEqual(r.questions.map((q) => q.correctIndex), [1, 1, 1])

// 5b. Key lines without option text; a question starting with a capital letter word must not be mistaken for one.
r = parseQuizText(`1. A triangle has how many sides?
A) 2
B) 3
2. B is the second letter. True?
A) Yes
B) No
1. B
2. A`)
assert.equal(r.questions.length, 2)
assert.deepEqual(r.questions.map((q) => q.correctIndex), [1, 0])

// 5c. Full 10 questions with answer key at the bottom as provided in user request
r = parseQuizText(`1. The process by which green plants prepare food is called: A) Respiration B) Photosynthesis C) Transpiration D) Digestion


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
assert.equal(r.questions.length, 10)
assert.equal(r.skipped, 0)
assert.deepEqual(r.questions.map((q) => q.correctIndex), [1, 1, 2, 1, 2, 0, 1, 1, 1, 0])
assert.equal(r.questions[9].prompt, 'Which hormone promotes the growth of shoots in plants?')
assert.deepEqual(r.questions[9].options, ['Auxin', 'Insulin', 'Adrenaline', 'Thyroxine'])

// 6. Garbage in → nothing out, no crash.
assert.deepEqual(parseQuizText('hello\nworld'), { questions: [], skipped: 1 })
assert.deepEqual(parseQuizText(''), { questions: [], skipped: 0 })

console.log('quiz-parse: all checks passed')
