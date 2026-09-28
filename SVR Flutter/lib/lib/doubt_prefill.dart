/// "Ask a doubt" from anywhere: the link other screens push and the prefill the Doubt Desk reads back.
///
/// `/student/doubts?compose=1&subject=<s>&chapter=<c>&question=<text>&ref=<short reference>` opens the normal
/// compose sheet prefilled. Everything is untrusted route text: control characters are stripped and each field
/// is capped (a deep link or a long quiz prompt cannot flood the form), and `Uri` does the encoding.
library;

const doubtSubjectMax = 60;
const doubtChapterMax = 80;
const doubtQuestionMax = 1000;
const doubtRefMax = 160;

final _control = RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]');

/// Trimmed, control characters removed, at most [max] characters (an ellipsis marks a cut). Null when empty.
String? cleanDoubtField(String? raw, int max) {
  final s = (raw ?? '').replaceAll(_control, '').trim();
  if (s.isEmpty) return null;
  if (s.length <= max) return s;
  return '${s.substring(0, max - 1).trimRight()}…';
}

class DoubtPrefill {
  final String? subject, chapter, question, ref;
  const DoubtPrefill({this.subject, this.chapter, this.question, this.ref});

  /// Null unless the query asks to compose (`compose=1`).
  static DoubtPrefill? fromQuery(Map<String, String> q) {
    if (q['compose'] != '1') return null;
    return DoubtPrefill(
      subject: cleanDoubtField(q['subject'], doubtSubjectMax),
      chapter: cleanDoubtField(q['chapter'], doubtChapterMax),
      question: cleanDoubtField(q['question'], doubtQuestionMax),
      ref: cleanDoubtField(q['ref'], doubtRefMax),
    );
  }

  /// The question box text: the student's words, then the reference ("About: Homework 'X' (due 30 Sep)").
  String get questionText {
    final about = ref == null ? null : 'About: $ref';
    return [?question, ?about].join('\n\n');
  }
}

/// The compose link, e.g. `doubtComposeUrl(ref: "Homework 'Algebra 3' (due 30 Sep)")`.
String doubtComposeUrl({String? subject, String? chapter, String? question, String? ref, String prefix = '/student'}) {
  final params = <String, String>{'compose': '1'};
  void put(String k, String? v, int max) {
    final s = cleanDoubtField(v, max);
    if (s != null) params[k] = s;
  }

  put('subject', subject, doubtSubjectMax);
  put('chapter', chapter, doubtChapterMax);
  put('question', question, doubtQuestionMax);
  put('ref', ref, doubtRefMax);
  return Uri(path: '$prefix/doubts', queryParameters: params).toString();
}
