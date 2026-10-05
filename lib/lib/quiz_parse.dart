/// Turns loosely formatted MCQ text (pasted from ChatGPT, WhatsApp, a PDF, notes…) into quiz questions.
/// Handles: numbered or unnumbered questions, options as "A)", "a.", "(b)", "C -", "1.", inline "A) x B) y",
/// answers as "Ans: B" / "Answer - option text" / "Ans: B) text" / trailing "Ans: B" on inline lines,
/// "*" or "✓" marked options, and an "Answer key" block at the end (with or without heading).
/// Preamble text (anything before the first question that has options) is dropped.
library;

class ParsedQuestion {
  final String prompt;
  final List<String> options;
  int correctIndex;
  final int points;
  final String? explanation;
  ParsedQuestion({required this.prompt, required this.options, required this.correctIndex, required this.points, this.explanation});

  Map<String, dynamic> toJson() => {
        'prompt': prompt,
        'options': options,
        'correctIndex': correctIndex,
        'points': points,
        if (explanation != null) 'explanation': explanation,
      };
}

/// Max options per question. Server grading compares indexes (any count works), but every student renderer —
/// Flutter `quiz_attempt_screen.dart` and the PWA `student/quizzes/[id]` — labels options 'ABCDEF', so a 7th
/// option would crash/hide on the student side. Raise this only after both student screens handle A–H.
const kMaxQuizOptions = 6;

/// Editor-safe option list: at most [kMaxQuizOptions], at least 2 (blank-padded).
List<String> capQuizOptions(List<String> options) {
  final opts = options.length > kMaxQuizOptions ? options.sublist(0, kMaxQuizOptions) : List.of(options);
  while (opts.length < 2) {
    opts.add('');
  }
  return opts;
}

/// Option letter for [i] ('A'…), '?' when out of range — never throws on a malformed index.
String optionLetter(int i) => i >= 0 && i < 26 ? String.fromCharCode(65 + i) : '?';

class ParseQuizResult {
  final List<ParsedQuestion> questions;
  final int skipped;
  /// Questions that had more than [kMaxQuizOptions] options; the extras were dropped.
  final int trimmed;
  const ParseQuizResult(this.questions, this.skipped, [this.trimmed = 0]);
}

final _optRe = RegExp(r'^\s*[*✓✔]?\s*[([]?([A-Ha-h]|[1-8])[)\].:\-–]\s*(.+?)\s*$');
final _inlineSplit = RegExp(r'\s+(?=[([]?[A-Ha-h][)\].]\s*\S)');
final _inlineAt = RegExp(r'(?:^|(?<=\s))[([]?[A-Ha-h][)\].]\s*\S');
final _ansRe = RegExp(r'^\s*(?:(?:correct\s+)?(?:ans(?:wer)?|solution|key)|correct(?:\s+(?:answer|option|choice))?|right\s+answer|correct)\s*(?:[:\-–=.]|\s+is\s*[:\-–=.]?|\s+)\s*(.+?)\s*$', caseSensitive: false);
final _optCorrectRe = RegExp(r'^\s*option\s+[([]?([A-Ha-h]|[1-8])[)\]]?(?:\s+is\s+correct)?\s*$', caseSensitive: false);
final _explRe = RegExp(r'^\s*(?:explanation|reason|solution|hint)\s*[:\-–.]\s*(.+?)\s*$', caseSensitive: false);
final _keyHeadRe = RegExp(r'^\s*(?:answers?|answer\s*key|key|solutions?|keys)\s*[:\-–.]?\s*$', caseSensitive: false);
final _keyPrefixRe = RegExp(r'^\s*(?:answers?|answer\s*key|key|solutions?|keys)\s*[:\-–.]', caseSensitive: false);
final _keyLineRe = RegExp(r'^\s*(?:q(?:uestion)?\s*\.?\s*|ans(?:wer)?\s*[:\-–.]?\s*)?(\d{1,3})\s*[)\].:\-–=]\s*(.+)$', caseSensitive: false);
final _keyPairRe = RegExp(r'(?:q(?:uestion)?\s*\.?\s*)?(\d{1,3})\s*[)\].:\-–=]?\s*[([]?([A-Ha-h1-8])[)\]]?(?=[\s,;|]|$)', caseSensitive: false);
final _numRe = RegExp(r'^\s*(?:q(?:uestion)?\s*\.?\s*)?\d{1,3}\s*[)\].:\-–]\s*', caseSensitive: false);
final _pointsRe = RegExp(r'[([]\s*(\d{1,2})\s*(?:marks?|pts?|points?)\s*[)\]]\s*$', caseSensitive: false);
final _markRe = RegExp(r'^[*✓✔]\s*|\s*[*✓✔]$|^\s*[*✓✔]\s*|[([{\-–]\s*(?:correct(?:\s+answer)?|ans(?:wer)?|true|✓)\s*[)\]}]', caseSensitive: false);
final _trailingAnsRe = RegExp(r'(?:[([{\s–\-,;|]+|^)(?:ans(?:wer)?|correct(?:\s+(?:answer|option|choice))?|key|solution)\s*(?:[:\-–=.]|\s+is\s*[:\-–=.]?|\s+)\s*([([]?[A-Ha-h1-8][)\]]?|\S+.*?)[)\]}]?\s*$', caseSensitive: false);
final _promptAnsRe = RegExp(r'(?:[([{\s–\-,;]+)(?:ans(?:wer)?|correct(?:\s+(?:answer|option|choice))?|key)\s*(?:[:\-–=.]|\s+is\s*[:\-–=.]?|\s+)\s*([([]?[A-Ha-h1-8][)\]]?|\S+.*?)[)\]}]?\s*$', caseSensitive: false);

final _markedStartRe = RegExp(r'^[*✓✔]');
final _letterOptStartRe = RegExp(r'^\s*[([]?[A-Ha-h][)\].:\-–]\s*\S');
final _keyPrefixLooseRe = RegExp(r'^\s*(?:answers?|answer\s*key|key|solutions?|keys)\s*[:\-–.]?', caseSensitive: false);
final _sepRe = RegExp(r'[\s,;|–\-]');

int letterIndex(String? s) {
  if (s == null || s.isEmpty) return -1;
  final c = s.trim().toUpperCase();
  if (RegExp(r'^[A-H]$').hasMatch(c)) return c.codeUnitAt(0) - 65;
  if (RegExp(r'^[1-8]$').hasMatch(c)) return int.parse(c) - 1;
  return -1;
}

int resolveAnswer(String? val, [List<String> options = const []]) {
  if (val == null || val.isEmpty) return -1;
  var s = val.trim().replaceFirst(RegExp(r'^(?:option|choice|opt)\s*[:\-–.]?\s*', caseSensitive: false), '').trim();
  s = s.replaceFirst(RegExp(r'\s+is\s+correct\s*$', caseSensitive: false), '').trim();

  // 1. Check for leading letter e.g. "B) 4", "(B) Photosynthesis", "B. text", "B - text", "B"
  final m = RegExp(r'^[([]?\s*([A-Ha-h]|[1-8])\s*[)\]]?\s*(?:[.:\-–=]|\s+is\s*|\s+|$)\s*(.*)$', caseSensitive: false).firstMatch(s);
  if (m != null) {
    final li = letterIndex(m[1]);
    if (li >= 0 && (options.isEmpty || li < options.length)) return li;
  }

  // 2. Direct clean single character e.g. "(B)", "B", "b"
  final single = s.replaceAll(RegExp(r'''^[([{\s"']+|[)\]}\s"']+$'''), '');
  final li2 = letterIndex(single);
  if (li2 >= 0 && (options.isEmpty || li2 < options.length)) return li2;

  // 3. Match against option text if options are provided
  if (options.isNotEmpty) {
    final withoutPrefix = s.replaceFirst(RegExp(r'^[([]?[A-Ha-h1-8][)\]}\s.:\-–=]+'), '').trim();
    final candidates = [s, withoutPrefix].where((c) => c.isNotEmpty);
    for (final cand in candidates) {
      final exact = options.indexWhere((o) => o.trim().toLowerCase() == cand.toLowerCase());
      if (exact >= 0) return exact;
    }
    String norm(String str) => str.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final ns = norm(withoutPrefix.isNotEmpty ? withoutPrefix : s);
    if (ns.length >= 2) {
      final byNorm = options.indexWhere((o) {
        final no = norm(o);
        return no == ns || (no.length >= 3 && ns.length >= 3 && (no.contains(ns) || ns.contains(no)));
      });
      if (byNorm >= 0) return byNorm;
    }
  }

  // 4. Numeric option e.g. "2" for 2nd option
  final n = single.isEmpty ? 0 : num.tryParse(single);
  if (n != null && n >= 1 && options.length >= n && n == n.truncate()) return n.toInt() - 1;

  return -1;
}

class _Draft {
  final prompt = <String>[];
  final options = <String>[];
  int correct = -1;
  String? explanation;
}

ParseQuizResult parseQuizText(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  final questions = <ParsedQuestion>[];
  final key = <int, int>{};
  var skipped = 0;
  var trimmed = 0;
  _Draft? cur;
  var inKeyBlock = false;
  var blankBreak = false;

  void finish() {
    final c = cur;
    if (c == null) return;
    final prompt = c.prompt.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (c.options.length >= 2 && prompt.isNotEmpty) {
      var points = 1;
      final pm = _pointsRe.firstMatch(prompt);
      if (pm != null) {
        final p = int.parse(pm[1]!);
        points = p < 1 ? 1 : p;
      }
      var options = c.options;
      var correct = c.correct;
      if (options.length > kMaxQuizOptions) {
        trimmed++;
        options = options.sublist(0, kMaxQuizOptions);
        if (correct >= kMaxQuizOptions) correct = -1;
      }
      questions.add(ParsedQuestion(
        prompt: pm != null ? prompt.replaceFirst(_pointsRe, '').trim() : prompt,
        options: options,
        correctIndex: correct,
        points: points,
        explanation: (c.explanation ?? '').isNotEmpty ? c.explanation : null,
      ));
    } else if (prompt.isNotEmpty || c.options.isNotEmpty) {
      skipped++;
    }
    cur = null;
  }

  void addOption(String raw) {
    final c = cur;
    if (c == null) return;
    final marked = _markRe.hasMatch(raw);
    final clean = raw.replaceFirst(_markRe, '').trim();
    if (clean.isEmpty) return;
    if (marked) c.correct = c.options.length;
    c.options.add(clean);
  }

  void setAnswer(String val) {
    final c = cur;
    if (c == null) return;
    final ans = resolveAnswer(val, c.options);
    if (ans >= 0) c.correct = ans;
  }

  void pushText(String rawLine) {
    if (cur != null && (cur!.options.isNotEmpty || blankBreak)) finish();
    blankBreak = false;
    final c = cur ??= _Draft();

    var line = rawLine;
    if (c.prompt.isEmpty) {
      line = line.replaceFirst(_numRe, '');
      // Check if the prompt line has an embedded answer e.g. "(Ans: B)"
      final pm = _promptAnsRe.firstMatch(line);
      if (pm != null) {
        final ans = resolveAnswer(pm[1], c.options);
        if (ans >= 0) c.correct = ans;
        line = line.replaceFirst(_promptAnsRe, '').trim();
      }
    }
    if (line.isNotEmpty) c.prompt.add(line);
  }

  String nextLine(int from) {
    for (var j = from + 1; j < lines.length; j++) {
      final t = lines[j].trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim();
    if (line.isEmpty) {
      if (cur != null && cur!.options.isEmpty && cur!.prompt.isNotEmpty) blankBreak = true;
      continue;
    }

    // 1. Heading indicating start of answer key block
    if (_keyHeadRe.hasMatch(line)) {
      finish();
      inKeyBlock = true;
      continue;
    }

    // 2. Answer key lines e.g. "1. B) Photosynthesis", "1. B", "1. Photosynthesis", "Q1: B"
    final keyLine = _keyLineRe.firstMatch(line);
    final maxQ = questions.length + (cur != null && cur!.options.length >= 2 ? 1 : 0);
    if (keyLine != null && (inKeyBlock || (int.parse(keyLine[1]!) <= maxQ && maxQ > 0))) {
      final qNum = int.parse(keyLine[1]!);
      final targetOpts = qNum <= questions.length ? questions[qNum - 1].options : (cur?.options ?? const <String>[]);
      final resolved = resolveAnswer(keyLine[2], targetOpts);
      if (resolved >= 0 || inKeyBlock) {
        finish();
        if (resolved >= 0) key[qNum] = resolved;
        inKeyBlock = true;
        continue;
      }
    }

    // 3. Answer key pairs: "Answers: 1-B, 2-B, 3-C..." or "1.B 2.B 3.C"
    final pairs = _keyPairRe.allMatches(line).toList();
    if (inKeyBlock && pairs.isNotEmpty && line.replaceAll(_keyPairRe, '').replaceAll(_sepRe, '').isEmpty) {
      for (final p in pairs) {
        key[int.parse(p[1]!)] = letterIndex(p[2]);
      }
      continue;
    }
    if (pairs.isNotEmpty && (pairs.length >= 3 || _keyPrefixRe.hasMatch(line)) && line.replaceAll(_keyPairRe, '').replaceFirst(_keyPrefixLooseRe, '').replaceAll(_sepRe, '').isEmpty) {
      finish();
      for (final p in pairs) {
        key[int.parse(p[1]!)] = letterIndex(p[2]);
      }
      inKeyBlock = true;
      continue;
    }
    inKeyBlock = false;

    // 4. Dedicated Answer line e.g. "Ans: B", "Answer: (B) Photosynthesis", "Ans. B", "Correct: B"
    final ans = _ansRe.firstMatch(line);
    if (ans != null && cur != null && cur!.options.isNotEmpty) {
      setAnswer(ans[1]!);
      continue;
    }

    final optCorrect = _optCorrectRe.firstMatch(line);
    if (optCorrect != null && cur != null && cur!.options.isNotEmpty) {
      setAnswer(optCorrect[1]!);
      continue;
    }

    // 5. Explanation line
    final expl = _explRe.firstMatch(line);
    if (expl != null && cur != null && cur!.options.isNotEmpty) {
      cur!.explanation = expl[1];
      continue;
    }

    // 6. Check for trailing answer at the end of the line (e.g. "... D) 6 Ans: B")
    var trailingAns = '';
    final tm = _trailingAnsRe.firstMatch(line);
    if (tm != null) {
      trailingAns = tm[1]!;
      line = line.substring(0, tm.start).trim();
    }

    // 7. Inline options: "A) foo B) bar C) baz", optionally preceded by prompt
    final inlineAt = _inlineAt.firstMatch(line)?.start ?? -1;
    if (inlineAt >= 0) {
      final parts = line.substring(inlineAt).trim().split(_inlineSplit).where((p) => p.isNotEmpty).toList();
      if (parts.length >= 2 && parts.every(_optRe.hasMatch)) {
        final prefix = line.substring(0, inlineAt).trim();
        if (prefix.isNotEmpty) pushText(prefix);
        if (cur != null) {
          blankBreak = false;
          for (final p in parts) {
            final m = _optRe.firstMatch(p)!;
            final isMarked = _markedStartRe.hasMatch(p.trim());
            addOption(m[2]!);
            if (isMarked && cur != null) cur!.correct = cur!.options.length - 1;
          }
          if (trailingAns.isNotEmpty) setAnswer(trailingAns);
        }
        continue;
      }
    }

    // 8. Single option line: "A) foo" or "1. foo"
    final opt = _optRe.firstMatch(line);
    final numbered = opt != null && RegExp(r'^[1-8]$').hasMatch(opt[1]!);
    final numericOption = numbered && cur != null && cur!.prompt.isNotEmpty && int.parse(opt[1]!) == cur!.options.length + 1 && !_letterOptStartRe.hasMatch(nextLine(i));
    if (opt != null && cur != null && (!numbered || numericOption)) {
      blankBreak = false;
      final isMarked = _markedStartRe.hasMatch(line.trim());
      addOption(opt[2]!);
      if (isMarked) cur!.correct = cur!.options.length - 1;
      if (trailingAns.isNotEmpty) setAnswer(trailingAns);
      continue;
    }

    // 9. Plain text line (question prompt or continuation)
    pushText(line);
    if (trailingAns.isNotEmpty && cur != null) setAnswer(trailingAns);
  }
  finish();

  // Apply answer key mappings
  if (key.isNotEmpty) {
    for (var i = 0; i < questions.length; i++) {
      final q = questions[i];
      final k = key[i + 1];
      if (k != null && k >= 0 && k < q.options.length && q.correctIndex < 0) q.correctIndex = k;
    }
  }

  return ParseQuizResult(questions, skipped, trimmed);
}
