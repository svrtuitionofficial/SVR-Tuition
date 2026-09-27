import 'package:flutter/widgets.dart';

enum CharacterGender { male, female }

const boyAvatar = AssetImage('assets/avatars/boy.profile.jpeg');
const girlAvatar = AssetImage('assets/avatars/girl.profile.jpeg');

/// AsyncStorage key for the user's explicit avatar gender choice (ProfileScreen). Must stay `user_gender_<id>`.
String userGenderKey(String userId) => 'user_gender_$userId';

/// ResizeImage: the sources are 1254 px (6.3 MB decoded each); the largest render is 96 dp. One 256 px entry
/// serves every avatar size instead of two full bitmaps that alone fill half the lite image cache.
ImageProvider getDefaultAvatar(CharacterGender gender) => ResizeImage(gender == CharacterGender.female ? girlAvatar : boyAvatar, width: 256);

// Common female prefixes
const _femalePrefixes = ['mrs', 'mrs.', 'miss', 'ms', 'ms.', 'smt', 'smt.', 'sister'];

// Common male prefixes
const _malePrefixes = ['mr', 'mr.', 'master', 'shri', 'sri', 'brother'];

// Curated list of common Indian & Global female given names
const _femaleNames = {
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
  'rachel', 'laura', 'julie', 'karen', 'lisa', 'helen', 'sandra',
};

// Curated list of common Indian & Global male given names
const _maleNames = {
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
  'jose', 'adam', 'sam',
};

// Suffix patterns strongly correlated with female names
const _femaleSuffixes = [
  'priya', 'devi', 'kumari', 'lakshmi', 'shree', 'sree', 'vathi', 'mathi', 'amman',
  'itha', 'iya', 'ini', 'ika', 'athi', 'akshi', 'deepa', 'pooja', 'swathi', 'sneha',
  'kavya', 'navya', 'bhavya', 'dhivya', 'thana', 'chana', 'rani', 'begum', 'nisa', 'khatun',
  'valli', 'mathi', 'ammal', 'amma', 'line', 'lina', 'elle', 'ella',
];

// Suffix patterns strongly correlated with male names
const _maleSuffixes = [
  'kumar', 'rajan', 'raj', 'nath', 'esh', 'ish', 'deep', 'singh', 'prasad', 'mohan',
  'anand', 'babu', 'swamy', 'samy', 'vel', 'velu', 'dharan', 'nathan', 'kannan', 'krishnan',
  'murthy', 'moorthy', 'reddy', 'gowda', 'naidu', 'choudhury', 'sharma', 'varma', 'gupta',
  'kar', 'sekar', 'shekar', 'das', 'dass',
];

const _femininePhoneticEndings = ['ee', 'ya', 'tha', 'na', 'la', 'ka', 'in', 'ie'];

final _nonLetters = RegExp('[^a-z]');
final _spaces = RegExp(r'\s+');

// Every Avatar build resolves its gender (100-row rosters, every incoming chat bubble): memoise per name.
final _genderMemo = <String, CharacterGender>{};

CharacterGender detectGenderFromName(String? nameOrEmail) {
  if (nameOrEmail == null || nameOrEmail.isEmpty) return CharacterGender.male;
  final hit = _genderMemo[nameOrEmail];
  if (hit != null) return hit;
  // ponytail: cleared wholesale at 512 names; an LRU only matters past a few thousand distinct users.
  if (_genderMemo.length >= 512) _genderMemo.clear();
  return _genderMemo[nameOrEmail] = _detect(nameOrEmail);
}

CharacterGender _detect(String nameOrEmail) {
  final tokens = nameOrEmail.trim().toLowerCase().replaceAll(_nonLetters, ' ').split(_spaces).where((t) => t.isNotEmpty).toList();
  if (tokens.isEmpty) return CharacterGender.male;

  // Check prefix first
  for (final t in tokens) {
    if (_femalePrefixes.contains(t)) return CharacterGender.female;
    if (_malePrefixes.contains(t)) return CharacterGender.male;
  }

  // 1. Direct dictionary match
  for (final t in tokens) {
    if (_femaleNames.contains(t)) return CharacterGender.female;
    if (_maleNames.contains(t)) return CharacterGender.male;
  }

  // 2. Suffix analysis
  for (final t in tokens) {
    for (final s in _femaleSuffixes) {
      if (t.endsWith(s)) return CharacterGender.female;
    }
    for (final s in _maleSuffixes) {
      if (t.endsWith(s)) return CharacterGender.male;
    }
  }

  // 3. Phonetics: feminine endings with >= 4 characters
  final mainToken = tokens.firstWhere((t) => t.length >= 3, orElse: () => tokens.first);
  if (mainToken.length >= 4 && _femininePhoneticEndings.any(mainToken.endsWith)) return CharacterGender.female;

  return CharacterGender.male;
}

CharacterGender resolveAvatarGender(String? name, String? email, [String? explicitGender]) {
  if (explicitGender != null && explicitGender.isNotEmpty) {
    final g = explicitGender.trim().toLowerCase();
    if (g == 'female' || g == 'f' || g == 'girl' || g == 'woman') return CharacterGender.female;
    if (g == 'male' || g == 'm' || g == 'boy' || g == 'man') return CharacterGender.male;
  }
  return detectGenderFromName((name != null && name.isNotEmpty) ? name : email);
}
