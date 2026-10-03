import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/components/doubts/batch_faq.dart';

BatchFaq _faq(String id, String q, {String? chapter}) => BatchFaq(id: id, batchId: 'b', question: q, answer: 'a', chapter: chapter);

void main() {
  final faqs = [
    _faq('1', 'How do I find the roots of a quadratic equation?', chapter: 'Quadratic Equations'),
    _faq('2', 'Why is the derivative of sin x equal to cos x?'),
    _faq('3', 'Difference between speed and velocity'),
    _faq('4', 'Discriminant of a quadratic: what does a negative value mean?'),
  ];

  test('stopwords, punctuation, case and plurals are normalised', () {
    expect(faqTokens('What is the ROOT of Equations?!'), {'root', 'equation'});
    expect(faqTokens('class'), {'class'});
  });

  test('ranks by shared words, ties keep newest-first order, capped at limit', () {
    expect(matchFaqs('roots of quadratic equations', faqs).map((f) => f.id), ['1']);
    expect(matchFaqs('quadratic', faqs).map((f) => f.id), ['1', '4']);
    expect(matchFaqs('quadratic', faqs, limit: 1).map((f) => f.id), ['1']);
  });

  test('weak overlap and empty input return nothing', () {
    expect(matchFaqs('', faqs), isEmpty);
    expect(matchFaqs('what is this please', faqs), isEmpty);
    expect(matchFaqs('photosynthesis in plants needs sunlight and speed', faqs), isEmpty);
  });
}
