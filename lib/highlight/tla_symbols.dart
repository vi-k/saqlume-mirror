import 'dart:typed_data';

import 'code_tones.dart';

/// TLA+'s operators drawn as the symbols they stand for, as the typeset
/// specification has them: `/\` as ∧, `\in` as ∈, `==` as ≜. The owner on
/// 2026-11-28: «можем заменять \/ и /\ unicode символом? может ещё
/// какие-то символы». Only the drawing changes: the text keeps its
/// operators, and so do a selection, a find and a copy.
const tlaSymbols = <String, String>{
  r'/\': '∧',
  r'\land': '∧',
  r'\/': '∨',
  r'\lor': '∨',
  '~': '¬',
  r'\lnot': '¬',
  r'\neg': '¬',
  '=>': '⇒',
  '<=>': '⇔',
  r'\equiv': '≡',
  '==': '≜',
  r'\A': '∀',
  r'\E': '∃',
  r'\AA': '∀∀',
  r'\EE': '∃∃',
  r'\in': '∈',
  r'\notin': '∉',
  '#': '≠',
  '/=': '≠',
  '<=': '≤',
  '=<': '≤',
  r'\leq': '≤',
  '>=': '≥',
  r'\geq': '≥',
  r'\cup': '∪',
  r'\union': '∪',
  r'\cap': '∩',
  r'\intersect': '∩',
  r'\subseteq': '⊆',
  r'\subset': '⊂',
  r'\supseteq': '⊇',
  r'\supset': '⊃',
  r'\X': '×',
  r'\times': '×',
  r'\o': '∘',
  r'\circ': '∘',
  r'\cdot': '⋅',
  r'\div': '÷',
  '[]': '□',
  '<>': '◇',
  '~>': '↝',
  '-+->': '⇸',
  '|->': '↦',
  '->': '→',
  '<-': '←',
  '<<': '⟨',
  '>>': '⟩',
  r'\prec': '≺',
  r'\preceq': '⪯',
  r'\succ': '≻',
  r'\succeq': '⪰',
  r'\sqsubset': '⊏',
  r'\sqsubseteq': '⊑',
  r'\sqsupset': '⊐',
  r'\sqsupseteq': '⊒',
  r'\sqcap': '⊓',
  r'\sqcup': '⊔',
  r'\oplus': '⊕',
  r'\ominus': '⊖',
  r'\otimes': '⊗',
  r'\oslash': '⊘',
  r'\odot': '⊙',
  r'\uplus': '⊎',
  r'\sim': '∼',
  r'\simeq': '≃',
  r'\approx': '≈',
  r'\cong': '≅',
  r'\doteq': '≐',
  r'\asymp': '≍',
  r'\propto': '∝',
  r'\ll': '≪',
  r'\gg': '≫',
  r'\star': '⋆',
  r'\bullet': '∙',
  r'\bigcirc': '◯',
  r'\wr': '≀',
};

/// Whether code in the language [label] names is drawn in [tlaSymbols]:
/// TLA+'s, PlusCal's and TLC's model configuration's, whose `x <- Def` is
/// TLA+'s ←: the owner on 2026-11-29, «символы ещё и в .cfg».
bool codeHasSymbols(String? label) {
  if (label == null) return false;
  final grammar = codeGrammar(label);
  return grammar != null &&
      (identical(grammar, codeGrammar('tla')) ||
          identical(grammar, codeGrammar('pluscal')) ||
          identical(grammar, codeGrammar('tlc')));
}

/// The operators of [tlaSymbols], the longest first, so that `<=>` is not
/// `<=` and `>`, and `[]<>` is □◇. A word ends where its letters do: `\in`
/// is not of `\intersect`, nor `\o` of `\o17`. A module's rule, `----` or
/// `====`, is taken first and drawn as written: it is no `==`.
final _operators = () {
  final words = <String>[], signs = <String>[];
  for (final operator in tlaSymbols.keys) {
    (RegExp(r'^\\[A-Za-z]+$').hasMatch(operator) ? words : signs).add(operator);
  }
  String any(List<String> operators) =>
      (operators..sort((a, b) => b.length.compareTo(a.length)))
          .map(RegExp.escape)
          .join('|');
  return RegExp(
    '(-{4,}|={4,})|(?:${any(words)})(?![A-Za-z0-9_])|(?:${any(signs)})',
  );
}();

/// Where [text] from [from] to [to] has an operator drawn as its symbol,
/// a mark a unit: 1 where one starts, 2 over its rest, 0 elsewhere. Only
/// the operators of code count: [toneOf] gives the tone of the unit at an
/// offset, and a comment's or a string's are left as written.
Uint8List tlaSymbolMarks(
  String text,
  int from,
  int to,
  int Function(int at) toneOf,
) {
  final marks = Uint8List(to - from);
  for (final match in _operators.allMatches(text.substring(from, to))) {
    if (match.group(1) != null) continue;
    final start = from + match.start, end = from + match.end;
    var code = true;
    for (var at = start; at < end && code; at++) {
      final tone = toneOf(at);
      code =
          tone == CodeTone.none ||
          tone == CodeTone.plain ||
          tone == CodeTone.keyword;
    }
    if (!code) continue;
    marks[match.start] = 1;
    for (var at = match.start + 1; at < match.end; at++) {
      marks[at] = 2;
    }
  }
  return marks;
}
