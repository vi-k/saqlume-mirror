/// Code's tones: what Prism's token types come down to on the screen.
///
/// A few tones rather than a colour per type, so that code does not
/// glitter: `docs/records/2026-11-21-code-highlight-design.md`, «Тоны
/// и цвета».
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'own_grammars.dart';
import 'prism.dart';
import 'prism_grammars.dart';

/// A tone of code; [none] is the colour of the text around it, and
/// [plain] a Markdown block's code of a known language with no tone of its
/// own. [type] is a key's and an attribute's name too, [meta] an
/// annotation's and a `#!` line's.
abstract final class CodeTone {
  static const none = 0,
      comment = 1,
      keyword = 2,
      string = 3,
      number = 4,
      type = 5,
      function = 6,
      meta = 7,
      inserted = 8,
      deleted = 9,
      plain = 10;
}

/// Prism's types and aliases by tone. Punctuation and operators have none
/// of their own and take none from the token around: a quote of a string
/// is the string's, a bracket of a tag is not the tag's.
const _tones = <String, int>{
  'comment': CodeTone.comment,
  'cdata': CodeTone.comment,
  'prolog': CodeTone.meta,
  'doctype': CodeTone.meta,
  'important': CodeTone.meta,
  'keyword': CodeTone.keyword,
  'atrule': CodeTone.keyword,
  'boolean': CodeTone.keyword,
  'tag': CodeTone.keyword,
  'string': CodeTone.string,
  'char': CodeTone.string,
  'attr-value': CodeTone.string,
  'url': CodeTone.string,
  'regex': CodeTone.string,
  'number': CodeTone.number,
  'class-name': CodeTone.type,
  'builtin': CodeTone.type,
  'namespace': CodeTone.type,
  'attr-name': CodeTone.type,
  'property': CodeTone.type,
  'function': CodeTone.function,
  'function-name': CodeTone.function,
  'inserted': CodeTone.inserted,
  'deleted': CodeTone.deleted,
  'selector': CodeTone.none,
  'constant': CodeTone.none,
  'symbol': CodeTone.none,
  'punctuation': CodeTone.none,
  'operator': CodeTone.none,
};

/// Types read before their aliases, which give them another's tone: an
/// annotation, Dart's `@override` a function to Prism and Swift's `@State`
/// a keyword; a `#!` line, JavaScript's a comment; YAML's keys, keywords
/// to it, and its `true` and `null`, important; Swift's `nil`, a constant;
/// and Markdown's headings, important too.
const _ownTones = <String, int>{
  'metadata': CodeTone.meta,
  'annotation': CodeTone.meta,
  'attribute': CodeTone.meta,
  'shebang': CodeTone.meta,
  'hashbang': CodeTone.meta,
  'key': CodeTone.type,
  'boolean': CodeTone.keyword,
  'null': CodeTone.keyword,
  'nil': CodeTone.keyword,
  'title': CodeTone.none,
  'table-header': CodeTone.none,
};

/// The tone of text in [tokens], the outermost first: the innermost
/// token's that has one, an alias before its type, as Prism's themes
/// colour them. A decorator is one whole, whatever is in it: TypeScript's
/// holds a function. PHP's `null` and C's `NULL` are constants to Prism,
/// told by their text; Swift's label is important to it, PlusCal's a
/// function. A `#!` line Python's and Ruby's grammars call a comment. An
/// attribute, C#'s `[Obsolete("x")]` or PHP's `#[Route]`, is an annotation
/// but for its strings, numbers and comments, as Claude Code draws it.
int codeToneOf(List<PrismToken> tokens) {
  if (tokens.any((token) => token.type == 'decorator')) return CodeTone.meta;
  final tone = _innermostTone(tokens);
  if (tokens.any((token) => token.type == 'attribute') &&
      tone != CodeTone.string &&
      tone != CodeTone.number &&
      tone != CodeTone.comment) {
    return CodeTone.meta;
  }
  if (tone == CodeTone.comment &&
      tokens.last.type == 'comment' &&
      '${tokens.last.content}'.startsWith('#!')) {
    return CodeTone.meta;
  }
  return tone;
}

int _innermostTone(List<PrismToken> tokens) {
  for (final token in tokens.reversed) {
    if (_ownTones[token.type] case final tone?) return tone;
    if (token.type == 'label' && token.alias.contains('important')) {
      return CodeTone.none;
    }
    if (token.type == 'constant' &&
        '${token.content}'.toLowerCase() == 'null') {
      return CodeTone.keyword;
    }
    for (final name in token.alias) {
      if (_tones[name] case final tone?) return tone;
    }
    if (_tones[token.type] case final tone?) return tone;
  }
  return CodeTone.none;
}

/// Labels of fences Prism does not know by these names.
const _labels = {
  'zsh': 'bash',
  'console': 'shell-session',
  'terminal': 'shell-session',
  'plist': 'markup',
  'gradle': 'groovy',
  'h': 'c',
  'hpp': 'cpp',
  'cc': 'cpp',
  'cxx': 'cpp',
  'm': 'objectivec',
  'ps1': 'powershell',
  'bat': 'batch',
  'cmd': 'batch',
  'proto': 'protobuf',
  'gql': 'graphql',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'jsonc': 'json',
};

/// The grammar of a fence's [label], its info string's first word: a name
/// or an alias of Prism's or of [ownLanguages], in any case. None for one
/// neither knows.
PrismGrammar? codeGrammar(String label) {
  var name = label.toLowerCase();
  name = _labels[name] ?? name;
  return prismLanguages[name] ?? ownLanguages[name];
}

/// The tone of each UTF-16 unit of [code], cut by [grammar].
Uint8List codeTones(String code, PrismGrammar grammar) {
  final tones = Uint8List(code.length);
  for (final piece in prismPieces(prismTokenize(code, grammar))) {
    final tone = codeToneOf(piece.tokens);
    if (tone != CodeTone.none) tones.fillRange(piece.start, piece.end, tone);
  }
  return tones;
}

/// The languages of code files by their extension, in lowercase. Not a
/// page (`.html`, which the browser opens), a picture (`.svg`) or a
/// property list (`.plist`, often binary): those keep their ways.
const _extensions = {
  'dart': 'dart',
  'swift': 'swift',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'java': 'java',
  'groovy': 'groovy',
  'gradle': 'groovy',
  'm': 'objectivec',
  'mm': 'objectivec',
  'c': 'c',
  'h': 'c',
  'cpp': 'cpp',
  'cc': 'cpp',
  'cxx': 'cpp',
  'hpp': 'cpp',
  'hh': 'cpp',
  'cs': 'csharp',
  'go': 'go',
  'rs': 'rust',
  'py': 'python',
  'pyw': 'python',
  'rb': 'ruby',
  'podspec': 'ruby',
  'gemspec': 'ruby',
  'php': 'php',
  'js': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'ts': 'typescript',
  'mts': 'typescript',
  'cts': 'typescript',
  'jsx': 'jsx',
  'tsx': 'tsx',
  'json': 'json',
  'jsonc': 'json',
  'arb': 'json',
  'json5': 'json5',
  'yaml': 'yaml',
  'yml': 'yaml',
  'toml': 'toml',
  'ini': 'ini',
  'sh': 'bash',
  'bash': 'bash',
  'zsh': 'bash',
  'ps1': 'powershell',
  'psm1': 'powershell',
  'bat': 'batch',
  'cmd': 'batch',
  'sql': 'sql',
  'xml': 'markup',
  'css': 'css',
  'scss': 'scss',
  'diff': 'diff',
  'patch': 'diff',
  'mk': 'makefile',
  'lua': 'lua',
  'graphql': 'graphql',
  'gql': 'graphql',
  'proto': 'protobuf',
  'dfy': 'dafny',
  'tla': 'tla',
};

/// Code files known by their whole name.
const _names = {
  'dockerfile': 'docker',
  'makefile': 'makefile',
  'gnumakefile': 'makefile',
  'gemfile': 'ruby',
  'podfile': 'ruby',
  'rakefile': 'ruby',
  'fastfile': 'ruby',
  'appfile': 'ruby',
};

/// The language of the code file at [path], by its name: a Prism name, or
/// none for a file that is not code. A `.cfg` is TLC's model configuration
/// where its folder holds a TLA+ module, `.tla`, whatever their names
/// (`coverage.cfg` beside `MC.tla`), and not code elsewhere: the name is
/// many tools', `setup.cfg` is INI. The owner on 2026-11-28: «.cfg тоже
/// подсвечивай по соседнему .tla».
String? codeLanguageOfPath(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1).toLowerCase();
  if (_names[name] case final language?) return language;
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return null;
  final extension = name.substring(dot + 1);
  if (extension == 'cfg') return _holdsTla(path) ? 'tlc' : null;
  return _extensions[extension];
}

/// Folders by whether they hold a `.tla`, and when that was read. A tab's
/// file is asked of in every build of the tabs, and a folder is read again
/// only once [_tlaFolderFresh] is past.
final _tlaFolders = <String, ({DateTime at, bool holds})>{};

const _tlaFolderFresh = Duration(seconds: 2);

bool _holdsTla(String path) {
  final slash = path.lastIndexOf('/');
  final folder = slash < 0
      ? '.'
      : (slash == 0 ? '/' : path.substring(0, slash));
  final now = DateTime.now();
  if (_tlaFolders[folder] case final known?
      when now.difference(known.at) < _tlaFolderFresh) {
    return known.holds;
  }
  var holds = false;
  try {
    holds = Directory(folder)
        .listSync(followLinks: false)
        .any((entry) => entry.path.toLowerCase().endsWith('.tla'));
  } on FileSystemException {
    holds = false;
  }
  if (_tlaFolders.length >= 64) _tlaFolders.clear();
  _tlaFolders[folder] = (at: now, holds: holds);
  return holds;
}

/// The longest code file given tones; a longer one is drawn in one colour.
const codeLongestToned = 1024 * 1024;

/// The language a text file is drawn in by what it holds, when its name
/// tells none: `json` for JSON Lines, one object a line, as the helper
/// writes its journal `saqlume.log` (the owner, 2026-11-30: «сделай и
/// подсветку json для saqlume.log»). Its first [lines] lines are read, all
/// of them objects; the last, a line still being written with no break
/// after it, only when it is the first.
String? codeLanguageOfText(String text, {int lines = 8}) {
  var at = 0, read = 0;
  while (read < lines && at < text.length) {
    var end = text.indexOf('\n', at);
    if (end < 0) {
      if (read > 0) break;
      end = text.length;
    }
    final line = text.substring(at, end).trim();
    at = end + 1;
    if (line.isEmpty) continue;
    if (!line.startsWith('{') || !line.endsWith('}')) return null;
    try {
      if (jsonDecode(line) is! Map) return null;
    } on FormatException {
      return null;
    }
    read++;
  }
  return read > 0 ? 'json' : null;
}

/// The tones of [code] in [language] ([codeTones]), cut in an isolate of
/// their own so that the window does not wait: none when it is longer than
/// [codeLongestToned], the language is not known, or the cut takes longer
/// than [limit], when the isolate is killed. A pattern of Prism's can run
/// away on a text it was not written for, and this is what stops it.
Future<Uint8List?> codeTonesAway(
  String code,
  String language, {
  Duration limit = const Duration(seconds: 2),
}) async {
  if (code.length > codeLongestToned || codeGrammar(language) == null) {
    return null;
  }
  final port = ReceivePort();
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _tonesIn,
      (port.sendPort, code, language),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    final answer = await port.first.timeout(limit, onTimeout: () => null);
    return answer is Uint8List ? answer : null;
  } on Object {
    return null;
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _tonesIn((SendPort, String, String) message) {
  final (port, code, language) = message;
  Isolate.exit(port, codeTones(code, codeGrammar(language)!));
}
