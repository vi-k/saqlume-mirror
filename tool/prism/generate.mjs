// Turns Prism's grammars into Dart.
//
//   npm install --prefix tool/prism
//   node tool/prism/generate.mjs <prism checkout at v1.30.0>
//
// Writes lib/highlight/prism_grammars.dart: every grammar of the languages in
// languages.json, as Prism holds them once all of them are loaded — extend and
// insertBefore have already run, `rest` is merged the way Prism.tokenize
// merges it. Writes test/highlight/prism_cases.json.gz too: the code of
// Prism's own language tests and the token stream Prism itself gives it with
// this set of languages, so the Dart engine is checked against Prism, not
// against a copy of its expectations made with other languages loaded. Each
// language also gets all its tests as one text, where tokens follow tokens
// as in a file, and that text once more without spaces. A few grammars are
// fixed first, below; the code in fixes/ is their case.

import { execFileSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { gzipSync } from 'node:zlib';
import { readFileSync, readdirSync, writeFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');
const require = createRequire(join(here, 'package.json'));
const Prism = require('prismjs');
const loadLanguages = require('prismjs/components/');

const checkout = process.argv[2];
if (!checkout || !existsSync(join(checkout, 'tests', 'languages'))) {
  console.error('usage: node tool/prism/generate.mjs <prism checkout at v1.30.0>');
  process.exit(64);
}
const version = require('prismjs/package.json').version;

const wanted = JSON.parse(readFileSync(join(here, 'languages.json'), 'utf8'));
loadLanguages.silent = true;
loadLanguages(wanted);
for (const name of wanted) {
  if (!Prism.languages[name]) throw new Error(`Prism has no language ${name}`);
}

// Fixes of Prism's grammars, made before anything is written, so that the
// cases below are what Prism gives with them and the Dart engine is checked
// against that.
//
// Bash: a string in double quotes lets `$(...)` in only up to the first `)`
// and a `"` in it ends the string. `"$(dirname "$0")"` then ends at the
// second quote, the third one opens a string, and every string after it in
// the file is turned inside out. Here a string takes in a `$(...)` or a
// `${...}` with strings of its own in it, three levels deep: the depth of
// `"$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"`. A `${...}` takes in
// `${...}` five levels deep, `"${lang:-${LC_ALL:-${LANG:-}}}"`, and plain
// strings in them. Each alternative starts with a character the others do
// not, so a string that finds no closing quote fails in one pass instead of
// trying every way to cut what it took in.
{
  const tick = '`';
  const plain = String.raw`"(?:\\[\s\S]|[^"\\])*"`;
  let inner = String.raw`\$\{(?:\\[\s\S]|${plain}|[^{}"\\$]|\$(?!\{))*\}`;
  for (let depth = 1; depth < 4; depth++) {
    inner = String.raw`\$\{(?:\\[\s\S]|${plain}|${inner}|[^{}"\\$]|\$(?!\{))*\}`;
  }
  // Parentheses in a `$(...)`, three levels deep: `$(( (1 + 2) * 3 ))`.
  let parens = String.raw`\([^()]*\)`;
  for (let depth = 1; depth < 3; depth++) parens = String.raw`\((?:[^()]|${parens})*\)`;
  let string = plain;
  for (let depth = 0; depth < 3; depth++) {
    const command = String.raw`\$\((?:\\[\s\S]|${string}|'[^']*'|${parens}|[^()"'\\])*\)`;
    const braces = String.raw`\$\{(?:\\[\s\S]|${string}|${inner}|[^{}"\\$]|\$(?!\{))*\}`;
    string = String.raw`"(?:\\[\s\S]|${command}|${braces}|\$(?![({])|` +
      String.raw`${tick}[^${tick}]+${tick}|[^"\\${tick}$])*"`;
  }
  const quoted = Prism.languages.bash.string[2];
  const before = String.raw`(^|[^\\](?:\\\\)*)"(?:\\[\s\S]|\$\([^)]+\)|\$(?!\()|` +
    String.raw`${tick}[^${tick}]+${tick}|[^"\\${tick}$])*"`;
  if (quoted.pattern.source !== before) {
    throw new Error(`bash's string is not ${before} any more: ${quoted.pattern.source}`);
  }
  quoted.pattern = new RegExp(String.raw`(^|[^\\](?:\\\\)*)` + string);
}

// Prism.tokenize merges a grammar's `rest` into it on first use: a key the
// grammar has keeps its place and takes the new value, a new key goes last.
// Doing it here, once, for every grammar gives the same order.
function merged(grammar) {
  const rest = grammar.rest;
  if (!rest) return grammar;
  for (const token in rest) grammar[token] = rest[token];
  delete grammar.rest;
  return grammar;
}

const grammars = new Map(); // grammar object -> index
const order = [];
function grammarIndex(grammar) {
  let index = grammars.get(grammar);
  if (index === undefined) {
    index = order.length;
    grammars.set(grammar, index);
    order.push(grammar);
  }
  return index;
}

const languages = {};
for (const name of Object.keys(Prism.languages)) {
  const grammar = Prism.languages[name];
  if (grammar && typeof grammar === 'object') languages[name] = grammarIndex(grammar);
}
for (let index = 0; index < order.length; index++) {
  const grammar = merged(order[index]);
  for (const token in grammar) {
    if (!Object.prototype.hasOwnProperty.call(grammar, token) || !grammar[token]) continue;
    const patterns = Array.isArray(grammar[token]) ? grammar[token] : [grammar[token]];
    for (const pattern of patterns) {
      if (pattern.inside) grammarIndex(pattern.inside);
    }
  }
}

function dartString(text) {
  if (!text.includes("'") && !text.includes('\n')) return `r'${text}'`;
  if (!text.includes('"') && !text.includes('\n')) return `r"${text}"`;
  if (!text.includes("'''") && !text.endsWith("'")) return `r'''${text}'''`;
  const escaped = text
    .replace(/\\/g, '\\\\')
    .replace(/'/g, "\\'")
    .replace(/\$/g, '\\$')
    .replace(/\n/g, '\\n')
    .replace(/\r/g, '\\r');
  return `'${escaped}'`;
}

function dartRegExp(regExp) {
  const options = [];
  for (const flag of regExp.flags) {
    if (flag === 'i') options.push('caseSensitive: false');
    else if (flag === 'm') options.push('multiLine: true');
    else if (flag === 's') options.push('dotAll: true');
    else if (flag === 'u') options.push('unicode: true');
    else if (flag !== 'g') throw new Error(`flag ${flag} in /${regExp.source}/`);
  }
  return `RegExp(${[dartString(regExp.source), ...options].join(', ')})`;
}

function dartPattern(pattern) {
  const regExp = pattern instanceof RegExp ? pattern : pattern.pattern;
  if (!(regExp instanceof RegExp)) throw new Error(`no pattern in ${JSON.stringify(pattern)}`);
  const parts = [dartRegExp(regExp)];
  if (!(pattern instanceof RegExp)) {
    if (pattern.lookbehind) parts.push('lookbehind: true');
    if (pattern.greedy) parts.push('greedy: true');
    if (pattern.alias) {
      const alias = Array.isArray(pattern.alias) ? pattern.alias : [pattern.alias];
      parts.push(`alias: [${alias.map((each) => `'${each}'`).join(', ')}]`);
    }
    if (pattern.inside) parts.push(`inside: g[${grammars.get(pattern.inside)}]`);
  }
  return `PrismPattern(${parts.join(', ')})`;
}

const chunk = 40;
const builders = [];
for (let start = 0; start < order.length; start += chunk) {
  const lines = [`void _build${builders.length}(List<PrismGrammar> g) {`];
  for (let index = start; index < Math.min(start + chunk, order.length); index++) {
    const grammar = order[index];
    lines.push(`  g[${index}].rules = [`);
    for (const token in grammar) {
      if (!Object.prototype.hasOwnProperty.call(grammar, token) || !grammar[token]) continue;
      const patterns = Array.isArray(grammar[token]) ? grammar[token] : [grammar[token]];
      lines.push(`    PrismRule('${token}', [`);
      for (const pattern of patterns) lines.push(`      ${dartPattern(pattern)},`);
      lines.push('    ]),');
    }
    lines.push('  ];');
  }
  lines.push('}');
  builders.push(lines.join('\n'));
}

const names = Object.keys(languages).sort();
const dart = `// GENERATED by tool/prism/generate.mjs from prismjs ${version}. Do not edit.
// The generator fixes a few of Prism's grammars first: see it.
//
// Prism: Copyright (c) 2012 Lea Verou, MIT License.

// ignore_for_file: prefer_single_quotes, lines_longer_than_80_chars

import 'prism.dart';

/// Prism's grammars by its language names and aliases.
final Map<String, PrismGrammar> prismLanguages = _languages();

Map<String, PrismGrammar> _languages() {
  final g = List<PrismGrammar>.generate(${order.length}, (_) => PrismGrammar());
${builders.map((_, index) => `  _build${index}(g);`).join('\n')}
  return {
${names.map((name) => `    '${name}': g[${languages[name]}],`).join('\n')}
  };
}

${builders.join('\n\n')}
`;
const grammarsFile = join(root, 'lib', 'highlight', 'prism_grammars.dart');
writeFileSync(grammarsFile, dart);
execFileSync('dart', ['format', grammarsFile], { stdio: 'ignore' });

// A token stream as plain data: a string, or [type, [alias...], content].
function plain(stream) {
  return stream.map((item) => {
    if (typeof item === 'string') return item;
    const alias = item.alias ? (Array.isArray(item.alias) ? item.alias : [item.alias]) : [];
    const content = Array.isArray(item.content) ? plain(item.content) : item.content;
    return [item.type, alias, content];
  });
}

// What Prism's tests compare: blank strings dropped, aliases left out.
function simplified(stream) {
  return stream
    .map((item) => typeof item === 'string'
      ? item
      : [item.type, Array.isArray(item.content) ? simplified(item.content) : item.content])
    .filter((item) => !(typeof item === 'string' && /^\s*$/.test(item)));
}

const cases = [];
let sameAsPrismsTests = 0;
for (const name of wanted) {
  const folder = join(checkout, 'tests', 'languages', name);
  if (!existsSync(folder)) continue;
  const codes = [];
  for (const file of readdirSync(folder).sort()) {
    if (!file.endsWith('.test') || file.endsWith('.html.test')) continue;
    const content = readFileSync(join(folder, file), 'utf8').replace(/\r\n?|\n/g, '\r\n');
    const [code = '', expected = ''] = content.split(/^-{10,}[ \t]*$/m, 3);
    const tokens = Prism.tokenize(code.trim(), Prism.languages[name]);
    if (expected.trim() && JSON.stringify(simplified(tokens)) === JSON.stringify(JSON.parse(expected.trim()))) {
      sameAsPrismsTests++;
    }
    cases.push({ language: name, name: file, code: code.trim(), tokens: plain(tokens) });
    codes.push(code.trim());
  }
  const all = codes.join('\r\n\r\n');
  cases.push({ language: name, name: 'all tests in one', code: all,
    tokens: plain(Prism.tokenize(all, Prism.languages[name])) });
  // Without spaces tokens touch, a word right after a word: the place where
  // a pattern with \b or ^ sees what lies before it.
  const glued = all.replace(/[ \t]+/g, '');
  cases.push({ language: name, name: 'all tests in one, spaces dropped', code: glued,
    tokens: plain(Prism.tokenize(glued, Prism.languages[name])) });
}
// Prism's tests know nothing of the fixes above: their own code, in fixes/,
// named by the language.
for (const file of readdirSync(join(here, 'fixes')).sort()) {
  const name = file.slice(0, file.lastIndexOf('.'));
  const code = readFileSync(join(here, 'fixes', file), 'utf8');
  cases.push({ language: name, name: `fixes/${file}`, code,
    tokens: plain(Prism.tokenize(code, Prism.languages[name])) });
}
writeFileSync(
  join(root, 'test', 'highlight', 'prism_cases.json.gz'),
  gzipSync(JSON.stringify({ prism: version, cases }) + '\n', { level: 9 }),
);
console.log(`${order.length} grammars, ${names.length} names, ${cases.length} cases; ` +
  `${sameAsPrismsTests} of them as Prism's own tests expect`);
