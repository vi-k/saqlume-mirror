/// Grammars Prism does not have, written here for its tokenizer.
///
/// They follow Prism's ways: rules tried in order, comments and strings
/// greedy, so that a `//` in a string is the string's, and token types
/// Prism's themes know, so that `code_tones.dart` gives them its tones.
library;

import 'prism.dart';

/// The grammars by their language names and aliases, as `prismLanguages`
/// holds Prism's.
final Map<String, PrismGrammar> ownLanguages = _languages();

Map<String, PrismGrammar> _languages() {
  final dafny = _dafny();
  final (tla, pluscal) = _tla();
  return {
    'dafny': dafny,
    'dfy': dafny,
    'tla': tla,
    'tlaplus': tla,
    'tla+': tla,
    'pluscal': pluscal,
    'pcal': pluscal,
    'tlc': _tlc(),
  };
}

/// Dafny, as its reference manual has it: «Lexical and Low Level Grammar»
/// and «Reserved Words» of Dafny 4.
PrismGrammar _dafny() {
  // A name: a letter or `_`, then letters, digits, `_`, `'` and `?`. A
  // prime ends many a name (`x'`), so a `'` is a char only where no name
  // stands before it.
  const name = r"[A-Za-z_][\w'?]*";
  // An attribute: `{:opaque}`, `{:extern "x"}`.
  const attribute = r'\{:[^{}]*\}';
  // A datatype's constructor, `Node(left: Tree<T>, f: (int, int))`, and
  // the list of them, `= Leaf | Node(…)`, over lines too, with comments
  // between them.
  const gap = r'(?:\s|//.*|/\*(?:[^*]|\*(?!/))*\*/)*';
  const constructor =
      '(?:ghost\\s+)?(?:$attribute\\s*)*$name'
      r'(?:\s*\((?:[^()]|\([^()]*\))*\))?';
  const constructorList =
      '(?:\\|$gap)?$constructor(?:$gap\\|$gap$constructor)*';

  // A block comment nests: three levels deep, as Prism's Rust has it.
  var block = r'/\*(?:[^*/]|\*(?!/)|/(?!\*)|<self>)*\*/';
  for (var i = 0; i < 2; i++) {
    block = block.replaceAll('<self>', block);
  }
  block = block.replaceAll('<self>', r'[^\s\S]');

  final attributeInside = PrismGrammar()
    ..rules = [
      PrismRule('punctuation', [PrismPattern(RegExp(r'^\{:'))]),
    ];

  final grammar = PrismGrammar();
  // A datatype's constructors: each name a type's, the rest as anywhere.
  final constructors = PrismGrammar();
  grammar.rules = [
    PrismRule('comment', [
      PrismPattern(RegExp(block), greedy: true),
      PrismPattern(RegExp(r'//.*'), greedy: true),
    ]),
    PrismRule('string', [
      // A verbatim string runs over lines; `""` is a quote in it.
      PrismPattern(RegExp(r'@"(?:[^"]|"")*"'), greedy: true),
      PrismPattern(RegExp(r'"(?:[^"\\\r\n]|\\.)*"'), greedy: true),
    ]),
    PrismRule('char', [
      PrismPattern(
        RegExp(
          r"(^|[^\w'?])'(?:[^'\\\r\n]|\\(?:u[\da-fA-F]{4}|"
          r"U\{[\da-fA-F_]{1,8}\}|.))'",
        ),
        lookbehind: true,
        greedy: true,
      ),
    ]),
    // Greedy, for the comments and strings among the constructors.
    PrismRule('constructors', [
      PrismPattern(
        RegExp(
          '(\\b(?:co)?datatype\\s+(?:$attribute\\s*)*$name'
          '(?:\\s*<[^<>]*>)?\\s*=\\s*)$constructorList',
        ),
        lookbehind: true,
        greedy: true,
        inside: constructors,
      ),
    ]),
    PrismRule('attribute', [
      PrismPattern(
        RegExp(r'\{:\s*' + name),
        alias: const ['atrule'],
        inside: attributeInside,
      ),
    ]),
    // A declared name's context is the keyword before it, and maybe an
    // attribute with a string in it: greedy, the pattern sees it in the
    // whole text, though tokens have cut it. Two rules of one type would
    // share a key in the tokenizer, so a declared function is a
    // `function-name`. The name stands on the keyword's line: a comment
    // ending in `new` is no context for the next line.
    PrismRule('class-name', [
      PrismPattern(
        RegExp(
          r'(\b(?:class|trait|datatype|codatatype|newtype|type|iterator|'
          r'module|import|extends|refines|new)[ \t]+'
          '(?:$attribute[ \\t]*)*(?:opened[ \\t]+)?)$name(?:\\.$name)*',
        ),
        lookbehind: true,
        greedy: true,
      ),
      // A constructor a `case` of a `match` takes apart; not `_`.
      PrismPattern(
        RegExp('(\\bcase\\s+)(?!_(?![\\w\'?]))$name(?:\\.$name)*'),
        lookbehind: true,
      ),
    ]),
    PrismRule('function-name', [
      PrismPattern(
        RegExp(
          r'(\b(?:method|function|lemma|predicate|constructor)[ \t]+'
          '(?:method[ \\t]+)?(?:$attribute[ \\t]*)*)$name',
        ),
        lookbehind: true,
        greedy: true,
      ),
    ]),
    PrismRule('keyword', [
      PrismPattern(
        RegExp(
          r"\b(?:abstract|allocated|as|assert|assume|break|by|calc|case|"
          r'class|codatatype|const|constructor|continue|datatype|'
          r'decreases|downto|else|ensures|exists|expect|export|extends|'
          r'for|forall|fresh|function|ghost|greatest|hide|if|import|'
          r'imports|in|include|invariant|is|iterator|label|least|lemma|'
          r'match|method|modifies|modify|module|nameonly|new|newtype|'
          r'null|old|older|opaque|opened|predicate|print|provides|reads|'
          r'refines|requires|return|returns|reveal|reveals|static|then|'
          r'this|to|trait|twostate|type|unchanged|var|while|witness|'
          r"yield|yields)(?![\w'?])",
        ),
      ),
    ]),
    PrismRule('builtin', [
      PrismPattern(
        RegExp(
          r'\b(?:array(?:[1-9]\d*)?\??|object\??|bool|char|int|nat|real|'
          r"string|ORDINAL|bv\d+|seq|set|iset|multiset|map|imap)(?![\w'?])",
        ),
      ),
    ]),
    PrismRule('boolean', [PrismPattern(RegExp(r"\b(?:false|true)(?![\w'?])"))]),
    PrismRule('function', [PrismPattern(RegExp('\\b$name(?=\\()'))]),
    PrismRule('number', [
      PrismPattern(
        RegExp(
          r'\b(?:0x[\da-fA-F](?:_?[\da-fA-F])*|'
          r"\d(?:_?\d)*(?:\.\d(?:_?\d)*)?(?:e[+-]?\d(?:_?\d)*)?)(?![\w'?])",
        ),
      ),
    ]),
    PrismRule('operator', [
      PrismPattern(
        RegExp(
          r'<==>|==>|<==|:=|:-|:\||::|\.\.|&&|\|\||!!|[=!<>]=?|[-+*/%&|^#]',
        ),
      ),
    ]),
    PrismRule('punctuation', [PrismPattern(RegExp(r'[{}[\];(),.:`]'))]),
  ];
  constructors.rules = [
    PrismRule('constructor', [
      PrismPattern(
        RegExp('((?:^|\\|)$gap(?:ghost\\s+)?(?:$attribute\\s*)*)$name'),
        lookbehind: true,
        alias: const ['class-name'],
      ),
    ]),
    ...grammar.rules,
  ];
  return grammar;
}

/// A name of TLA+: letters, digits and `_`. TLA+ allows one that starts
/// with a digit, `1a`; so rare a name is left to the number it looks like.
const _tlaName = r'[A-Za-z_]\w*';

/// A comment of TLA+, which nests, `(* (* *) *)`: [depth] levels deep, as
/// Prism's Rust has it. A `(` or a `*` stands alone in it unless it makes
/// `(*` or `*)`.
String _tlaComment(int depth) {
  var text = r'[^\s\S]';
  for (var i = 0; i < depth; i++) {
    text = '\\(\\*(?:[^*(]|\\*(?!\\))|\\((?!\\*)|$text)*\\*\\)';
  }
  return text;
}

/// TLA+ and PlusCal: TLA+ 2 as «TLA+ Version 2: A Preliminary Guide» has
/// it, with the proof language's reserved words, and PlusCal as «A PlusCal
/// User's Manual» does, in both its syntaxes.
///
/// A PlusCal algorithm lives in a comment of a TLA+ module,
/// `(* --algorithm … *)`: there it is cut by PlusCal's grammar, not drawn as
/// a comment. The second grammar is PlusCal's, for a fence of its own.
(PrismGrammar, PrismGrammar) _tla() {
  const name = _tlaName;
  const comment = _tlaComment;

  // The names of a module's `EXTENDS`, a comma between them, over lines.
  final commas = PrismGrammar()
    ..rules = [
      PrismRule('punctuation', [PrismPattern(RegExp(r'\s*,\s*'))]),
    ];

  const tlaWords =
      r'ACTION|ASSUME|ASSUMPTION|AXIOM|BY|CASE|CHOOSE|CONSTANTS?|COROLLARY|'
      r'DEFINE|DEFS?|DOMAIN|ELSE|ENABLED|EXCEPT|EXTENDS|HAVE|HIDE|IF|IN|'
      r'INSTANCE|LAMBDA|LEMMA|LET|LOCAL|MODULE|NEW|OBVIOUS|OMITTED|ONLY|'
      r'OTHER|PICK|PROOF|PROPOSITION|PROVE|QED|RECURSIVE|STATE|SUBSET|'
      r'SUFFICES|TAKE|TEMPORAL|THEN|THEOREM|UNCHANGED|UNION|USE|VARIABLES?|'
      r'WITH|WITNESS';
  const pluscalWords =
      r'algorithm|assert|await|begin|call|define|do|either|else|elsif|end|'
      r'fair|goto|if|macro|or|print|procedure|process|return|self|skip|then|'
      r'variables?|when|while|with';

  // The rules both grammars share; PlusCal adds its names and words.
  List<PrismRule> rules({
    List<PrismPattern> classNames = const [],
    List<PrismPattern> functionNames = const [],
    List<PrismRule> beforeKeywords = const [],
    String words = tlaWords,
  }) => [
    PrismRule('comment', [
      PrismPattern(RegExp(comment(3)), greedy: true),
      // A line comment: a `(*` in it opens nothing.
      PrismPattern(RegExp(r'\\\*.*'), greedy: true),
    ]),
    PrismRule('string', [
      PrismPattern(RegExp(r'"(?:[^"\\\r\n]|\\.)*"'), greedy: true),
    ]),
    PrismRule('class-name', [
      PrismPattern(
        RegExp('(\\b(?:MODULE|INSTANCE)[ \\t]+)$name'),
        lookbehind: true,
      ),
      PrismPattern(
        RegExp('(\\bEXTENDS\\s+)$name(?:\\s*,\\s*$name)*'),
        lookbehind: true,
        inside: commas,
      ),
      ...classNames,
    ]),
    // A definition: a name, maybe with its parameters, `F(x, G(_))`, or
    // a function's, `f[x \in S]`, and `==`, at the start of a line or after
    // a word that may stand before one.
    PrismRule('function-name', [
      PrismPattern(
        RegExp(
          r'(^[ \t]*(?:(?:LOCAL|LET|define|THEOREM|LEMMA|COROLLARY|'
          r'PROPOSITION|AXIOM|ASSUME|ASSUMPTION)[ \t]+)?)'
          '$name'
          r'(?=\s*(?:\((?:[^()]|\([^()]*\))*\)|\[[^\[\]]*\])?\s*==(?!=))',
          multiLine: true,
        ),
        lookbehind: true,
      ),
      ...functionNames,
    ]),
    // A step of a proof, `<1>`, `<2>3.`; not a tuple's `<<1>>`.
    PrismRule('step', [
      PrismPattern(RegExp(r'<\d+>(?!>)\w*\.?'), alias: const ['symbol']),
    ]),
    ...beforeKeywords,
    PrismRule('keyword', [
      PrismPattern(RegExp('\\b(?:$words)\\b')),
      // Fairness with its subscript, `WF_vars`; `SF_` before a tuple.
      PrismPattern(RegExp(r'\b[WS]F_\w*')),
      // The quantifiers, as Dafny's `forall` and `exists` are words.
      PrismPattern(RegExp(r'\\(?:AA|EE|A|E)\b')),
    ]),
    PrismRule('builtin', [
      PrismPattern(RegExp(r'\b(?:BOOLEAN|STRING|Nat|Int|Real)\b')),
    ]),
    PrismRule('boolean', [PrismPattern(RegExp(r'\b(?:TRUE|FALSE)\b'))]),
    PrismRule('function', [PrismPattern(RegExp('\\b$name(?=\\()'))]),
    PrismRule('number', [
      PrismPattern(
        RegExp(
          r'\\[bB][01]+\b|\\[oO][0-7]+\b|\\[hH][\da-fA-F]+\b|'
          r'\b\d+(?:\.\d+)?\b',
        ),
      ),
    ]),
    // A module's rules, `----` and `====`, first; then `\in`, `\cup` and
    // the other operators with a name.
    PrismRule('operator', [
      PrismPattern(
        RegExp(
          r'-{4,}|={4,}|\\[A-Za-z]+|<=>|=>|==|\|->|->|<-|:>|@@|~>|-\+->|'
          r'\[\]|<>|<<|>>|\.\.\.?|::=|:=|\|\||/\\|\\/|/=|=<|<=|>=|'
          r"[#'~!@^+\-*/%=<>|&$?]",
        ),
      ),
    ]),
    PrismRule('punctuation', [PrismPattern(RegExp(r'[()[\]{},.:;]'))]),
  ];

  final pluscal = PrismGrammar()
    ..rules = [
      // The comment the algorithm is in opens and closes it.
      PrismRule('delimiter', [
        PrismPattern(RegExp(r'^\(\*|\*\)$'), alias: const ['comment']),
      ]),
      ...rules(
        classNames: [
          // `process Worker`, `process (Worker \in S)`; not the word after
          // an `end process`.
          PrismPattern(
            RegExp(
              '(\\b(?:algorithm|process)[ \\t]*(?:\\([ \\t]*)?)'
              '(?!(?:$pluscalWords)\\b)$name',
            ),
            lookbehind: true,
          ),
        ],
        functionNames: [
          PrismPattern(
            RegExp('(\\b(?:procedure|macro|call)\\s+)$name'),
            lookbehind: true,
          ),
        ],
        // A label, `Loop:`, where a statement starts: not `:=`, `::` or
        // `:>`. It names a step, as a definition names an operator.
        beforeKeywords: [
          PrismRule('label', [
            PrismPattern(
              RegExp(
                r'(^[ \t]*|\b(?:begin|do|then|else|or|either)[ \t]+|'
                r'[{;][ \t]*)'
                '$name'
                r'(?=[ \t]*:(?![=:>]))',
                multiLine: true,
              ),
              lookbehind: true,
              alias: const ['function-name'],
            ),
          ]),
        ],
        words: '$tlaWords|$pluscalWords',
      ),
    ];

  final tla = PrismGrammar()
    ..rules = [
      // A line comment in the algorithm, `\* (* not here`, opens nothing:
      // taken whole, by a lookahead and its group, so that a failed match
      // does not try every other way to cut it.
      PrismRule('pluscal', [
        PrismPattern(
          RegExp(
            r'\(\*\s*--(?:fair\s+)?algorithm\b'
            r'(?:(?=(\\\*(?:[^*\n]|\*(?!\)))*))\1|\\(?!\*)|[^*(\\]|'
            '\\*(?!\\))|\\((?!\\*)|${comment(2)})*'
            r'\*\)',
          ),
          greedy: true,
          inside: pluscal,
        ),
      ]),
      ...rules(),
    ];
  return (tla, pluscal);
}

/// A model's configuration for TLC, the `.cfg` beside a module, as the
/// chapter on TLC of «Specifying Systems» and the TLA+ Tools' later words
/// have it:
/// the words that open each part, the operators a part names, the values
/// its constants take, and TLA+'s comments.
PrismGrammar _tlc() {
  const name = _tlaName;
  const parts =
      r'INIT|NEXT|SPECIFICATION|INVARIANTS?|PROPERT(?:Y|IES)|CONSTRAINTS?|'
      r'ACTION_CONSTRAINTS?|SYMMETRY|VIEW|ALIAS|POSTCONDITION';
  const words = '$parts|CONSTANTS?|CHECK_DEADLOCK';
  final comment = PrismRule('comment', [
    PrismPattern(RegExp(_tlaComment(3)), greedy: true),
    PrismPattern(RegExp(r'\\\*.*'), greedy: true),
  ]);
  // Between a part's names: spaces, lines and comments.
  final gap = '(?:\\s|\\\\\\*.*|${_tlaComment(3)})+';
  final names = PrismGrammar()
    ..rules = [
      comment,
      PrismRule('function-name', [PrismPattern(RegExp(name))]),
    ];
  return PrismGrammar()
    ..rules = [
      comment,
      PrismRule('string', [
        PrismPattern(RegExp(r'"(?:[^"\\\r\n]|\\.)*"'), greedy: true),
      ]),
      // The operators a part names, `INVARIANTS TypeOK Safe`, over lines and
      // comments up to the next part: greedy, past the comments' tokens.
      PrismRule('operators', [
        PrismPattern(
          RegExp('(\\b(?:$parts)\\b)(?:$gap(?!(?:$words)\\b)$name\\b)+'),
          lookbehind: true,
          greedy: true,
          inside: names,
        ),
      ]),
      // An operator of the module in a constant's place,
      // `Procs <- TraceProcs`.
      PrismRule('function-name', [
        PrismPattern(RegExp('(<-[ \\t]*)$name'), lookbehind: true),
      ]),
      PrismRule('keyword', [PrismPattern(RegExp('\\b(?:$words)\\b'))]),
      PrismRule('boolean', [PrismPattern(RegExp(r'\b(?:TRUE|FALSE)\b'))]),
      PrismRule('number', [PrismPattern(RegExp(r'\b\d+\b'))]),
      PrismRule('operator', [PrismPattern(RegExp(r'<-|\\[A-Za-z]+|\.\.|='))]),
      PrismRule('punctuation', [PrismPattern(RegExp(r'[{}()<>\[\],]'))]),
    ];
}
