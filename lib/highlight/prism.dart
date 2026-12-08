/// Prism's tokenizer, in Dart.
///
/// A port of `Prism.tokenize` and `matchGrammar` from prismjs 1.30.0
/// (`components/prism-core.js`, MIT, Copyright (c) 2012 Lea Verou), step for
/// step, so that Prism's grammars from `prism_grammars.dart` cut text where
/// Prism cuts it. Hooks are not part of it: the grammars run as they are.
library;

/// Prism's licence, as `prismjs/LICENSE` of 1.30.0 has it: the tokenizer
/// and the grammars are Prism's, so the app's licences list it.
const prismLicense = r'''
MIT LICENSE

Copyright (c) 2012 Lea Verou

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.''';

/// A grammar: rules tried in order on the text no earlier rule took.
final class PrismGrammar {
  /// Set once, by the generated code, after every grammar exists, since
  /// rules point at grammars, their own among them.
  late final List<PrismRule> rules;
}

/// A token type and the patterns that make it, tried in order.
final class PrismRule {
  const PrismRule(this.type, this.patterns);

  final String type;
  final List<PrismPattern> patterns;
}

/// One pattern of a rule, with Prism's options.
final class PrismPattern {
  PrismPattern(
    this.regExp, {
    this.lookbehind = false,
    this.greedy = false,
    this.alias = const [],
    this.inside,
  });

  final RegExp regExp;

  /// The pattern's first group is context, not part of the token.
  final bool lookbehind;

  /// The pattern is matched against the whole text, and a match swallows
  /// the tokens it overlaps.
  final bool greedy;

  final List<String> alias;

  /// The grammar the token's own text is cut by.
  final PrismGrammar? inside;

  /// What the pattern needs of the text before the place it starts from.
  late final _Start _start = _startOf(regExp);
}

/// A piece of text a rule took.
final class PrismToken {
  PrismToken(this.type, this.content, this.alias, this.length);

  final String type;

  /// A `String`, or a `List<Object>` of `String`s and [PrismToken]s.
  final Object content;
  final List<String> alias;

  /// The length of the text the token covers.
  final int length;
}

/// Cuts [text] by [grammar]: `String`s no rule took and [PrismToken]s, in
/// order, as `Prism.tokenize` gives them.
List<Object> prismTokenize(String text, PrismGrammar grammar) {
  final list = _List();
  list.addAfter(list.head, text);
  _matchGrammar(text, list, grammar, list.head, 0, null);
  return list.toList();
}

/// A stretch of text inside tokens: from [start] to [end], in [tokens],
/// the outermost first.
typedef PrismPiece = ({int start, int end, List<PrismToken> tokens});

/// The stretches of [stream], a result of [prismTokenize], that lie inside
/// a token, in order; text no rule took is left out.
List<PrismPiece> prismPieces(List<Object> stream) {
  final pieces = <PrismPiece>[];
  void walk(List<Object> stream, int start, List<PrismToken> path) {
    var at = start;
    for (final item in stream) {
      switch (item) {
        case final String text:
          if (path.isNotEmpty && text.isNotEmpty) {
            pieces.add((start: at, end: at + text.length, tokens: path));
          }
          at += text.length;
        case final PrismToken token:
          final inner = [...path, token];
          switch (token.content) {
            case final String text:
              if (text.isNotEmpty) {
                pieces.add((start: at, end: at + text.length, tokens: inner));
              }
            case final List<Object> content:
              walk(content, at, inner);
          }
          at += token.length;
      }
    }
  }

  walk(stream, 0, const []);
  return pieces;
}

/// What a pattern needs of the text before the place it is run from.
///
/// Prism runs a pattern on a string of its own: the text no rule has taken
/// yet, cut off where the last token ended. In V8 cutting is a slice; in
/// Dart it is a copy, and copying what is left after every token is
/// quadratic: a file of 350 KB cost 2.1 billion characters of copies. So the
/// rest of a string is kept as an offset into it, and a pattern is run from
/// that offset. It finds what it would find in a string of its own unless it
/// looks at what lies before its start: an anchor `^` without the `m` flag
/// never matches there, an assertion `(?<=` or `(?<!` sees the text, and
/// `^` with `m` or `\b` see the character before. Such a pattern gets its
/// own copy, unless that character is a line break, after which `^`, `\b`
/// and `\B` behave as they do at the start of a string.
enum _Start { free, afterLineBreak, copy }

_Start _startOf(RegExp regExp) {
  final source = regExp.pattern;
  var start = _Start.free;
  var inClass = false;
  for (var i = 0; i < source.length; i++) {
    final char = source[i];
    if (char == r'\') {
      if (!inClass && i + 1 < source.length) {
        final next = source[i + 1];
        if (next == 'b' || next == 'B') start = _Start.afterLineBreak;
      }
      i++;
    } else if (inClass) {
      if (char == ']') inClass = false;
    } else if (char == '[') {
      inClass = true;
    } else if (char == '^') {
      if (!regExp.isMultiLine) return _Start.copy;
      start = _Start.afterLineBreak;
    } else if (source.startsWith('(?<=', i) || source.startsWith('(?<!', i)) {
      return _Start.copy;
    }
  }
  return start;
}

bool _isLineBreak(int unit) =>
    unit == 0x0A || unit == 0x0D || unit == 0x2028 || unit == 0x2029;

final class _Node {
  _Node(this.value, [this.start = 0]);

  /// A `String` or a [PrismToken].
  Object value;

  /// Where in [value], a `String`, the node's text starts.
  int start;
  _Node? prev;
  _Node? next;

  int get length => switch (value) {
    final String text => text.length - start,
    final PrismToken token => token.length,
    _ => 0,
  };

  Object get text => switch (value) {
    final String text when start > 0 => text.substring(start),
    final other => other,
  };
}

final class _List {
  _List() {
    head.next = tail;
    tail.prev = head;
  }

  final head = _Node('');
  final tail = _Node('');
  int length = 0;

  _Node addAfter(_Node node, Object value, [int start = 0]) {
    final next = node.next!;
    final added = _Node(value, start)
      ..prev = node
      ..next = next;
    node.next = added;
    next.prev = added;
    length++;
    return added;
  }

  void removeRange(_Node node, int count) {
    var next = node.next!;
    var removed = 0;
    for (; removed < count && next != tail; removed++) {
      next = next.next!;
    }
    node.next = next;
    next.prev = node;
    length -= removed;
  }

  List<Object> toList() => [
    for (var node = head.next!; node != tail; node = node.next!) node.text,
  ];
}

final class _Rematch {
  _Rematch(this.cause, this.reach);

  final String cause;
  int reach;
}

/// A match, moved past its lookbehind group.
typedef _Match = ({int index, String text});

_Match? _matchPattern(RegExp pattern, int pos, String text, bool lookbehind) {
  if (pos > text.length) return null;
  final found = pattern.allMatches(text, pos).firstOrNull;
  if (found == null) return null;
  var index = found.start;
  var matched = found[0]!;
  if (lookbehind && found.groupCount >= 1) {
    final context = found[1];
    if (context != null && context.isNotEmpty) {
      index += context.length;
      matched = matched.substring(context.length);
    }
  }
  return (index: index, text: matched);
}

void _matchGrammar(
  String text,
  _List list,
  PrismGrammar grammar,
  _Node startNode,
  int startPos,
  _Rematch? rematch,
) {
  for (final rule in grammar.rules) {
    final token = rule.type;
    for (var j = 0; j < rule.patterns.length; ++j) {
      if (rematch != null && rematch.cause == '$token,$j') return;

      final pattern = rule.patterns[j];
      final greedy = pattern.greedy;

      var currentNode = startNode.next!;
      var pos = startPos;
      for (
        ;
        currentNode != list.tail;
        pos += currentNode.length, currentNode = currentNode.next!
      ) {
        if (rematch != null && pos >= rematch.reach) break;

        // Something went terribly wrong, as Prism says: give up.
        if (list.length > text.length) return;

        if (currentNode.value is! String) continue;

        // The string the match is cut from, `str` in Prism: [source] from
        // [offset] to its end.
        String source;
        var offset = 0;
        var removeCount = 1;
        _Match? match;

        if (greedy) {
          match = _matchPattern(pattern.regExp, pos, text, pattern.lookbehind);
          if (match == null || match.index >= text.length) break;

          final from = match.index;
          final to = match.index + match.text.length;
          var p = pos;

          // The node that holds the match's start.
          p += currentNode.length;
          while (from >= p) {
            currentNode = currentNode.next!;
            p += currentNode.length;
          }
          p -= currentNode.length;
          pos = p;

          // A match starting inside a token is no match.
          if (currentNode.value is PrismToken) continue;

          // The last node the match reaches.
          for (
            var k = currentNode;
            k != list.tail && (p < to || k.value is String);
            k = k.next!
          ) {
            removeCount++;
            p += k.length;
          }
          removeCount--;

          // Up to the end of the text, the text itself is the string.
          if (p == text.length) {
            source = text;
            offset = pos;
          } else {
            source = text.substring(pos, p);
          }
          match = (index: match.index - pos, text: match.text);
        } else {
          source = currentNode.value as String;
          offset = currentNode.start;
          if (offset > 0) {
            final free = switch (pattern._start) {
              _Start.free => true,
              _Start.afterLineBreak => _isLineBreak(
                source.codeUnitAt(offset - 1),
              ),
              _Start.copy => false,
            };
            if (!free) {
              source = source.substring(offset);
              offset = 0;
              currentNode
                ..value = source
                ..start = 0;
            }
          }
          final found = _matchPattern(
            pattern.regExp,
            offset,
            source,
            pattern.lookbehind,
          );
          if (found == null) continue;
          match = (index: found.index - offset, text: found.text);
        }

        final from = match.index;
        final matchStr = match.text;
        final before = source.substring(offset, offset + from);
        final afterStart = offset + from + matchStr.length;

        final reach = pos + source.length - offset;
        if (rematch != null && reach > rematch.reach) rematch.reach = reach;

        var removeFrom = currentNode.prev!;

        if (before.isNotEmpty) {
          removeFrom = list.addAfter(removeFrom, before);
          pos += before.length;
        }

        list.removeRange(removeFrom, removeCount);

        final inside = pattern.inside;
        final wrapped = PrismToken(
          token,
          inside == null ? matchStr : prismTokenize(matchStr, inside),
          pattern.alias,
          matchStr.length,
        );
        currentNode = list.addAfter(removeFrom, wrapped);

        if (afterStart < source.length) {
          list.addAfter(currentNode, source, afterStart);
        }

        if (removeCount > 1) {
          // A greedy match swallowed tokens: what they held is matched again
          // by the rules before this one.
          final nested = _Rematch('$token,$j', reach);
          _matchGrammar(text, list, grammar, currentNode.prev!, pos, nested);
          if (rematch != null && nested.reach > rematch.reach) {
            rematch.reach = nested.reach;
          }
        }
      }
    }
  }
}
