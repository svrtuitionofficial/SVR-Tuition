import { ImageSourcePropType } from 'react-native'

export type CharacterGender = 'male' | 'female'

export const BOY_AVATAR: ImageSourcePropType = require('../../assets/avatars/boy.profile.jpeg')
export const GIRL_AVATAR: ImageSourcePropType = require('../../assets/avatars/girl.profile.jpeg')

export function getDefaultAvatar(gender: CharacterGender): ImageSourcePropType {
  return gender === 'female' ? GIRL_AVATAR : BOY_AVATAR
}

// Common female prefixes
const FEMALE_PREFIXES = ['mrs', 'mrs.', 'miss', 'ms', 'ms.', 'smt', 'smt.', 'sister']

// Common male prefixes
const MALE_PREFIXES = ['mr', 'mr.', 'master', 'shri', 'sri', 'brother']

// Curated list of common Indian & Global female given names
const FEMALE_NAMES = new Set([
  'priya', 'anjali', 'kavitha', 'divya', 'sneha', 'swathi', 'meena', 'saranya', 'keerthi',
  'deepa', 'lakshmi', 'pooja', 'pavithra', 'gayathri', 'aarthi', 'shalini', 'nandhini',
  'bhavani', 'geetha', 'harini', 'karthika', 'lavanya', 'malathi', 'nithya', 'pradeepa',
  'radha', 'revathi', 'sandhya', 'uma', 'vaishnavi', 'yamuna', 'amala', 'sangeetha',
  'sujatha', 'kala', 'vani', 'shobana', 'indira', 'anitha', 'sunitha', 'vanitha',
  'seetha', 'reena', 'leena', 'shobha', 'rekha', 'neha', 'puja', 'priyanka', 'deepika',
  'anushka', 'ishita', 'tanvi', 'aditi', 'shruti', 'kavya', 'navya', 'bhavya', 'dhivya',
  'keerthana', 'archana', 'dharani', 'monika', 'monisha', 'janani', 'abinaya', 'soundarya',
  'ramya', 'swetha', 'hema', 'vidhya', 'roshini', 'sowmya', 'preethi', 'nisha', 'rithika',
  'subha', 'sudha', 'chithra', 'gowri', 'latha', 'sarala', 'kamala', 'vijaya', 'padma',
  'durga', 'parvathi', 'saraswathi', 'bhuvana', 'anu', 'kalyani', 'valli', 'madanthai',
  'aishwarya', 'jeni', 'liya', 'angelin', 'mahalakshmi', 'yasotha', 'menaka', 'manju',
  'manjula', 'mythili', 'nandita', 'poonam', 'pranavi', 'rachana', 'rashmi', 'reshma',
  'rupa', 'sakshi', 'shanti', 'shilpa', 'simran', 'smriti', 'sonia', 'sonal', 'suman',
  'sushma', 'tanya', 'trisha', 'usha', 'varsha', 'alice', 'anna', 'emma', 'olivia',
  'sophia', 'isabella', 'mia', 'charlotte', 'amelia', 'harper', 'evelyn', 'abigail',
  'emily', 'elizabeth', 'mila', 'ella', 'avery', 'sofia', 'camila', 'aria', 'scarlett',
  'victoria', 'madison', 'luna', 'grace', 'chloe', 'penelope', 'layla', 'riley', 'zoey',
  'nora', 'lily', 'eleanor', 'hannah', 'lillian', 'addison', 'aubrey', 'ellie', 'stella',
  'natalie', 'zoe', 'leah', 'hazel', 'violet', 'aurora', 'savannah', 'audrey', 'brooklyn',
  'bella', 'claire', 'skylar', 'lucy', 'paisley', 'everly', 'mary', 'sarah', 'jessica',
  'rachel', 'laura', 'julie', 'karen', 'lisa', 'helen', 'sandra'
])

// Curated list of common Indian & Global male given names
const MALE_NAMES = new Set([
  'ajith', 'vijay', 'arun', 'karthik', 'rahul', 'sanjay', 'rohit', 'varun', 'surya',
  'naveen', 'praveen', 'manoj', 'ganesh', 'dinesh', 'balaji', 'vignesh', 'ashok', 'harish',
  'senthil', 'suresh', 'ramesh', 'kumar', 'raj', 'rajan', 'murugan', 'prasad', 'mohan',
  'deepak', 'anand', 'santhosh', 'mani', 'ravi', 'venkatesh', 'saravanan', 'shankar',
  'gokul', 'prakash', 'sudhakar', 'govind', 'madhav', 'keshav', 'bharath', 'vikram',
  'kiran', 'sai', 'siddharth', 'aditya', 'abhishek', 'vishal', 'vivek', 'amit', 'sumit',
  'roshan', 'akash', 'pranav', 'mithun', 'raghav', 'kailash', 'girish', 'naresh',
  'mukesh', 'rakesh', 'baskar', 'selvam', 'velu', 'chandran', 'sakthi', 'vimal', 'kamal',
  'aravind', 'ashwin', 'barath', 'dharun', 'hari', 'harikrishnan', 'hemanth', 'jagadeesh',
  'karan', 'kesav', 'kishore', 'loganathan', 'madhan', 'mithilesh', 'nagarajan', 'natarajan',
  'naveenraj', 'palani', 'parthiban', 'prabhu', 'raghu', 'rajesh', 'ramkumar', 'sabari',
  'sakthivel', 'saravankumar', 'sathish', 'siva', 'sivakumar', 'srihari', 'subash', 'sundar',
  'thirumalai', 'vigneshwaran', 'vijaykumar', 'vinoth', 'yuvaraj', 'dharshan', 'chandrasekar',
  'james', 'john', 'robert', 'michael', 'william', 'david', 'richard', 'joseph', 'thomas',
  'charles', 'christopher', 'daniel', 'matthew', 'anthony', 'donald', 'mark', 'paul',
  'steven', 'andrew', 'kenneth', 'joshua', 'george', 'kevin', 'brian', 'edward', 'ronald',
  'timothy', 'jason', 'jeffrey', 'ryan', 'jacob', 'gary', 'nicholas', 'eric', 'jonathan',
  'stephen', 'larry', 'justin', 'scott', 'brandon', 'benjamin', 'samuel', 'gregory',
  'alexander', 'frank', 'patrick', 'raymond', 'jack', 'dennis', 'jerry', 'tyler', 'aaron',
  'jose', 'adam', 'sam'
])

// Suffix patterns strongly correlated with female names
const FEMALE_SUFFIXES = [
  'priya', 'devi', 'kumari', 'lakshmi', 'shree', 'sree', 'vathi', 'mathi', 'amman',
  'itha', 'iya', 'ini', 'ika', 'athi', 'akshi', 'deepa', 'pooja', 'swathi', 'sneha',
  'kavya', 'navya', 'bhavya', 'dhivya', 'thana', 'chana', 'rani', 'begum', 'nisa', 'khatun',
  'valli', 'mathi', 'ammal', 'amma', 'line', 'lina', 'elle', 'ella'
]

// Suffix patterns strongly correlated with male names
const MALE_SUFFIXES = [
  'kumar', 'rajan', 'raj', 'nath', 'esh', 'ish', 'deep', 'singh', 'prasad', 'mohan',
  'anand', 'babu', 'swamy', 'samy', 'vel', 'velu', 'dharan', 'nathan', 'kannan', 'krishnan',
  'murthy', 'moorthy', 'reddy', 'gowda', 'naidu', 'choudhury', 'sharma', 'varma', 'gupta',
  'kar', 'sekar', 'shekar', 'das', 'dass'
]

export function detectGenderFromName(nameOrEmail?: string | null): CharacterGender {
  if (!nameOrEmail || typeof nameOrEmail !== 'string') {
    return 'male'
  }

  const cleanInput = nameOrEmail.trim().toLowerCase()
  const tokens = cleanInput
    .replace(/[^a-z]/g, ' ')
    .split(/\s+/)
    .filter(Boolean)

  if (tokens.length === 0) {
    return 'male'
  }

  // Check prefix first
  for (const t of tokens) {
    if (FEMALE_PREFIXES.includes(t)) return 'female'
    if (MALE_PREFIXES.includes(t)) return 'male'
  }

  // 1. Direct dictionary match
  for (const t of tokens) {
    if (FEMALE_NAMES.has(t)) return 'female'
    if (MALE_NAMES.has(t)) return 'male'
  }

  // 2. Suffix analysis
  for (const t of tokens) {
    for (const suffix of FEMALE_SUFFIXES) {
      if (t.endsWith(suffix)) return 'female'
    }
    for (const suffix of MALE_SUFFIXES) {
      if (t.endsWith(suffix)) return 'male'
    }
  }

  // 3. Phonetics: feminine endings with >= 4 characters
  const mainToken = tokens.find((t) => t.length >= 3) || tokens[0]
  if (mainToken.length >= 4) {
    if (
      mainToken.endsWith('ee') ||
      mainToken.endsWith('ya') ||
      mainToken.endsWith('tha') ||
      mainToken.endsWith('na') ||
      mainToken.endsWith('la') ||
      mainToken.endsWith('ka') ||
      mainToken.endsWith('in') ||
      mainToken.endsWith('ie')
    ) {
      return 'female'
    }
  }

  return 'male'
}

export function resolveAvatarGender(
  name?: string | null,
  email?: string | null,
  explicitGender?: string | null
): CharacterGender {
  if (explicitGender) {
    const g = explicitGender.trim().toLowerCase()
    if (g === 'female' || g === 'f' || g === 'girl' || g === 'woman') return 'female'
    if (g === 'male' || g === 'm' || g === 'boy' || g === 'man') return 'male'
  }
  return detectGenderFromName(name || email)
}
