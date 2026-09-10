/**
 * Intelligent Gender Detection & Animated Character Avatar Generator
 * 
 * Provides:
 * 1. Intelligent name-based gender detection (Indian & International names, prefixes, suffixes, phonetics).
 * 2. High-resolution inline Animated SVG Character Avatars (Boy / Girl) with CSS animations.
 * 3. Seeded DiceBear avatar fallbacks with gender alignment.
 */

export type CharacterGender = 'male' | 'female'

// Common female prefixes
const FEMALE_PREFIXES = ['mrs', 'mrs.', 'miss', 'ms', 'ms.', 'smt', 'smt.', 'dr. (ms)', 'sister']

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
  'durga', 'parvathi', 'saraswathi', 'bhuvana', 'anu', 'rekha', 'kavitha', 'kalyani',
  'menaka', 'manju', 'manjula', 'mythili', 'nandita', 'poonam', 'pranavi', 'rachana',
  'rashmi', 'reshma', 'rupa', 'sakshi', 'shanti', 'shilpa', 'simran', 'smriti',
  'sonia', 'sonal', 'suman', 'sushma', 'tanya', 'trisha', 'usha', 'varsha',
  'alice', 'anna', 'emma', 'olivia', 'sophia', 'isabella', 'mia', 'charlotte', 'amelia',
  'harper', 'evelyn', 'abigail', 'emily', 'elizabeth', 'mila', 'ella', 'avery', 'sofia',
  'camila', 'aria', 'scarlett', 'victoria', 'madison', 'luna', 'grace', 'chloe', 'penelope',
  'layla', 'riley', 'zoey', 'nora', 'lily', 'eleanor', 'hannah', 'lillian', 'addison',
  'aubrey', 'ellie', 'stella', 'natalie', 'zoe', 'leah', 'hazel', 'violet', 'aurora',
  'savannah', 'audrey', 'brooklyn', 'bella', 'claire', 'skylar', 'lucy', 'paisley', 'everly',
  'mary', 'sarah', 'jessica', 'rachel', 'laura', 'julie', 'karen', 'lisa', 'helen', 'sandra'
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
  'thirumalai', 'vigneshwaran', 'vijaykumar', 'vinoth', 'yuvaraj',
  'james', 'john', 'robert', 'michael', 'william', 'david', 'richard', 'joseph', 'thomas',
  'charles', 'christopher', 'daniel', 'matthew', 'anthony', 'donald', 'mark', 'paul',
  'steven', 'andrew', 'kenneth', 'joshua', 'george', 'kevin', 'brian', 'edward', 'ronald',
  'timothy', 'jason', 'jeffrey', 'ryan', 'jacob', 'gary', 'nicholas', 'eric', 'jonathan',
  'stephen', 'larry', 'justin', 'scott', 'brandon', 'benjamin', 'samuel', 'gregory', 'alexander',
  'frank', 'patrick', 'raymond', 'jack', 'dennis', 'jerry', 'tyler', 'aaron', 'jose', 'adam'
])

// Suffix patterns strongly correlated with female names
const FEMALE_SUFFIXES = [
  'priya', 'devi', 'kumari', 'lakshmi', 'shree', 'sree', 'vathi', 'mathi', 'amman',
  'itha', 'iya', 'ini', 'ika', 'athi', 'akshi', 'deepa', 'pooja', 'swathi', 'sneha',
  'kavya', 'navya', 'bhavya', 'dhivya', 'thana', 'chana', 'rani', 'begum', 'nisa', 'khatun'
]

// Suffix patterns strongly correlated with male names
const MALE_SUFFIXES = [
  'kumar', 'rajan', 'raj', 'nath', 'esh', 'ish', 'deep', 'singh', 'prasad', 'mohan',
  'anand', 'babu', 'swamy', 'samy', 'vel', 'velu', 'dharan', 'nathan', 'kannan', 'krishnan',
  'murthy', 'moorthy', 'reddy', 'gowda', 'naidu', 'choudhury', 'sharma', 'varma', 'gupta'
]

/**
 * Accurately detects gender from full name or email handle.
 */
export function detectGenderFromName(nameOrEmail?: string | null): CharacterGender {
  if (!nameOrEmail || typeof nameOrEmail !== 'string') {
    return 'male' // Default fallback
  }

  // Clean and extract primary token
  const cleanInput = nameOrEmail.trim().toLowerCase()
  const tokens = cleanInput
    .replace(/[._\-+@0-9]/g, ' ')
    .split(/\s+/)
    .filter(Boolean)

  if (tokens.length === 0) {
    return 'male'
  }

  // Check prefix first
  const firstToken = tokens[0]
  if (FEMALE_PREFIXES.includes(firstToken)) return 'female'
  if (MALE_PREFIXES.includes(firstToken)) return 'male'

  // Pick the most likely given name token (usually token 0 or token 1 if token 0 was initial/prefix)
  const candidateToken = tokens.length > 1 && tokens[0].length === 1 ? tokens[1] : tokens[0]

  // 1. Direct dictionary match
  if (FEMALE_NAMES.has(candidateToken)) return 'female'
  if (MALE_NAMES.has(candidateToken)) return 'male'

  // Check any token in the full name
  for (const token of tokens) {
    if (FEMALE_NAMES.has(token)) return 'female'
    if (MALE_NAMES.has(token)) return 'male'
  }

  // 2. Suffix analysis
  for (const suffix of FEMALE_SUFFIXES) {
    if (candidateToken.endsWith(suffix)) return 'female'
  }
  for (const suffix of MALE_SUFFIXES) {
    if (candidateToken.endsWith(suffix)) return 'male'
  }

  // 3. Phonetic ending rules (standard Indian/Indo-European phonetics)
  // Names ending in 'a', 'i', 'ee' with length >= 4 are predominantly female in South Asian contexts
  if (candidateToken.length >= 4) {
    if (candidateToken.endsWith('ee') || candidateToken.endsWith('ya') || candidateToken.endsWith('tha') || candidateToken.endsWith('na')) {
      return 'female'
    }
  }

  // Default to male character for standard general names
  return 'male'
}

/**
 * Returns a high-definition DiceBear character SVG URL styled specifically for students & tutors.
 */
export function getDiceBearAvatarUrl(name: string, gender: CharacterGender, style: 'adventurer' | 'lorelei' | 'micah' | 'avataaars' = 'adventurer'): string {
  const seed = encodeURIComponent((name || 'Student').trim().toLowerCase())
  
  if (gender === 'female') {
    // For females, 'lorelei' or 'adventurer' with feminine traits provides gorgeous cartoon illustrations
    return `https://api.dicebear.com/7.x/lorelei/svg?seed=${seed}&backgroundColor=b6e3f4,c0aede,d1d4f9,ffd5dc,ffdfbf`
  }

  // For males, 'adventurer' with handsome cartoon traits
  return `https://api.dicebear.com/7.x/adventurer/svg?seed=${seed}&backgroundColor=b6e3f4,c0aede,d1d4f9,ffd5dc,ffdfbf`
}

/**
 * Generate a standalone, animated inline SVG Character Avatar (100% offline & self-contained).
 * Includes smooth floating, blinking eyes, and gender-specific hair/apparel.
 */
export function getInlineAnimatedCharacterSvg(name: string, gender: CharacterGender): string {
  const safeName = (name || 'User').replace(/[^a-zA-Z0-9]/g, '')
  const idPrefix = `char_${safeName}_${gender}`

  const isFemale = gender === 'female'

  // Colors
  const bgGradStart = isFemale ? '#EC4899' : '#3B82F6'
  const bgGradEnd = isFemale ? '#8B5CF6' : '#06B6D4'
  const skinTone = isFemale ? '#FDE2D4' : '#FCD5B5'
  const hairColor = isFemale ? '#2A1810' : '#1A1A1A'
  const clothColor = isFemale ? '#7C3AED' : '#2563EB'
  const clothAccent = isFemale ? '#F472B6' : '#60A5FA'

  return `
    <svg viewBox="0 0 120 120" width="100%" height="100%" xmlns="http://www.w3.org/2000/svg" style="display:block;width:100%;height:100%;">
      <defs>
        <linearGradient id="${idPrefix}_bg" x1="0%" y1="0%" x2="100%" y2="100%">
          <stop offset="0%" stop-color="${bgGradStart}" />
          <stop offset="100%" stop-color="${bgGradEnd}" />
        </linearGradient>
        <linearGradient id="${idPrefix}_hair" x1="0%" y1="0%" x2="0%" y2="100%">
          <stop offset="0%" stop-color="${hairColor}" />
          <stop offset="100%" stop-color="#111111" />
        </linearGradient>
        <filter id="${idPrefix}_shadow" x="-10%" y="-10%" width="120%" height="120%">
          <feDropShadow dx="0" dy="2" stdDeviation="2" flood-opacity="0.25" />
        </filter>
        <style>
          @keyframes ${idPrefix}_blink {
            0%, 90%, 100% { transform: scaleY(1); }
            95% { transform: scaleY(0.1); }
          }
          @keyframes ${idPrefix}_float {
            0%, 100% { transform: translateY(0); }
            50% { transform: translateY(-2px); }
          }
          @keyframes ${idPrefix}_sparkle {
            0%, 100% { opacity: 0.6; transform: scale(1); }
            50% { opacity: 1; transform: scale(1.2); }
          }
          .${idPrefix}_eyes {
            transform-origin: center;
            animation: ${idPrefix}_blink 4s infinite ease-in-out;
          }
          .${idPrefix}_character {
            animation: ${idPrefix}_float 3s infinite ease-in-out;
          }
          .${idPrefix}_spark {
            animation: ${idPrefix}_sparkle 2.5s infinite ease-in-out;
          }
        </style>
      </defs>

      <!-- Background Disc with ambient border -->
      <rect width="120" height="120" rx="36" fill="url(#${idPrefix}_bg)" />
      <circle cx="20" cy="20" r="1.5" fill="#ffffff" class="${idPrefix}_spark" opacity="0.8" />
      <circle cx="100" cy="25" r="2" fill="#ffffff" class="${idPrefix}_spark" opacity="0.7" />

      <!-- Animated Character Container -->
      <g class="${idPrefix}_character">
        <!-- Female Back Hair -->
        ${isFemale ? `
          <path d="M 30 50 Q 20 85 30 105 Q 60 115 90 105 Q 100 85 90 50 Z" fill="url(#${idPrefix}_hair)" />
        ` : ''}

        <!-- Torso / Clothes -->
        <path d="M 32 120 C 32 94, 88 94, 88 120 Z" fill="${clothColor}" filter="url(#${idPrefix}_shadow)" />
        <path d="M 50 96 L 60 108 L 70 96 Z" fill="${skinTone}" />
        <path d="M 46 96 Q 60 112 74 96 L 70 120 L 50 120 Z" fill="${clothAccent}" opacity="0.9" />

        <!-- Neck -->
        <rect x="52" y="78" width="16" height="20" rx="4" fill="${skinTone}" />

        <!-- Head Base -->
        <ellipse cx="60" cy="62" rx="24" ry="26" fill="${skinTone}" filter="url(#${idPrefix}_shadow)" />

        <!-- Cheeks Blush -->
        <ellipse cx="44" cy="68" rx="4" ry="2.5" fill="#FF8A8A" opacity="0.45" />
        <ellipse cx="76" cy="68" rx="4" ry="2.5" fill="#FF8A8A" opacity="0.45" />

        <!-- Animated Eyes -->
        <g class="${idPrefix}_eyes">
          <ellipse cx="48" cy="60" rx="3.5" ry="4.5" fill="#1E293B" />
          <ellipse cx="72" cy="60" rx="3.5" ry="4.5" fill="#1E293B" />
          <circle cx="46.5" cy="58.5" r="1.2" fill="#FFFFFF" />
          <circle cx="70.5" cy="58.5" r="1.2" fill="#FFFFFF" />
          ${isFemale ? `
            <!-- Eyelashes -->
            <path d="M 44 56 Q 48 53 52 56" stroke="#1E293B" stroke-width="1.8" stroke-linecap="round" fill="none" />
            <path d="M 68 56 Q 72 53 76 56" stroke="#1E293B" stroke-width="1.8" stroke-linecap="round" fill="none" />
            <path d="M 52 54 L 54 52" stroke="#1E293B" stroke-width="1.5" stroke-linecap="round" />
            <path d="M 76 54 L 78 52" stroke="#1E293B" stroke-width="1.5" stroke-linecap="round" />
          ` : `
            <!-- Eyebrows -->
            <path d="M 43 54 Q 48 51 53 53" stroke="#1E293B" stroke-width="2" stroke-linecap="round" fill="none" />
            <path d="M 67 53 Q 72 51 77 54" stroke="#1E293B" stroke-width="2" stroke-linecap="round" fill="none" />
          `}
        </g>

        <!-- Cute Smile -->
        <path d="M 54 71 Q 60 76 66 71" stroke="#8A4A4A" stroke-width="2" stroke-linecap="round" fill="none" />

        <!-- Front Hair -->
        ${isFemale ? `
          <!-- Female Stylish Front Hair with bangs -->
          <path d="M 36 60 Q 32 36 60 36 Q 88 36 84 60 Q 76 46 60 48 Q 44 46 36 60 Z" fill="url(#${idPrefix}_hair)" />
          <path d="M 33 54 Q 38 68 40 76 Q 43 62 44 52 Z" fill="url(#${idPrefix}_hair)" />
          <path d="M 87 54 Q 82 68 80 76 Q 77 62 76 52 Z" fill="url(#${idPrefix}_hair)" />
          <!-- Hair clip -->
          <circle cx="41" cy="48" r="3.5" fill="#FBBF24" />
          <circle cx="41" cy="48" r="1.5" fill="#FFFFFF" />
        ` : `
          <!-- Male Cool Modern Hair -->
          <path d="M 34 54 Q 32 32 60 32 Q 88 32 86 54 Q 78 40 60 42 Q 42 40 34 54 Z" fill="url(#${idPrefix}_hair)" />
          <path d="M 44 34 Q 52 24 64 28 Q 62 36 50 36 Z" fill="url(#${idPrefix}_hair)" />
          <path d="M 60 28 Q 72 24 76 34 Q 68 36 58 35 Z" fill="url(#${idPrefix}_hair)" />
        `}
      </g>
    </svg>
  `
}
