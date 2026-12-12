import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/highlight/code_tones.dart';
import 'package:saqlume/highlight/own_grammars.dart';
import 'package:saqlume/highlight/prism.dart';
import 'package:saqlume/highlight/prism_grammars.dart';

/// How long a case waits for [codeTonesAway]: the window's 2 s is for an
/// idle Mac, and a full check under its neighbours' load stretches the clock
/// past it (task 272). A cut that runs away takes minutes and still fails.
const _patient = Duration(seconds: 30);

/// The pieces of [text] in a token with a tone, and the tone.
List<(String, int)> _toned(String text, PrismGrammar grammar) => [
  for (final piece in prismPieces(prismTokenize(text, grammar)))
    if (codeToneOf(piece.tokens) case final tone when tone != CodeTone.none)
      (text.substring(piece.start, piece.end), tone),
];

void main() {
  final dafny = codeGrammar('dafny')!;

  test('own languages are not Prism\'s, and Dafny is found by its file', () {
    expect(
      ownLanguages.keys.where(prismLanguages.containsKey),
      isEmpty,
      reason: 'a grammar of Prism\'s would hide an own one',
    );
    expect(codeGrammar('Dafny'), same(dafny));
    expect(codeGrammar('dfy'), same(dafny));
    expect(codeLanguageOfPath('/src/Proof.DFY'), 'dafny');
    expect(codeGrammar(codeLanguageOfPath('a.dfy')!), same(dafny));
  });

  test('Dafny: keywords, types, declared names, calls and literals', () {
    const text = '''
class {:autocontracts} Counter extends Base {
  method Inc(n: nat) returns (r: int)
    requires n > 0x1F_FF
    ensures r == Twice(n) + 3.14
  function method Twice(n: nat): nat { if true then 2 * n else 0 }
  least predicate P(x: bv8, a: array2?<int>, m: map<int, seq<char>>)
}''';
    expect(_toned(text, dafny), [
      ('class', CodeTone.keyword),
      ('autocontracts', CodeTone.keyword),
      ('Counter', CodeTone.type),
      ('extends', CodeTone.keyword),
      ('Base', CodeTone.type),
      ('method', CodeTone.keyword),
      ('Inc', CodeTone.function),
      ('nat', CodeTone.type),
      ('returns', CodeTone.keyword),
      ('int', CodeTone.type),
      ('requires', CodeTone.keyword),
      ('0x1F_FF', CodeTone.number),
      ('ensures', CodeTone.keyword),
      ('Twice', CodeTone.function),
      ('3.14', CodeTone.number),
      ('function', CodeTone.keyword),
      ('method', CodeTone.keyword),
      ('Twice', CodeTone.function),
      ('nat', CodeTone.type),
      ('nat', CodeTone.type),
      ('if', CodeTone.keyword),
      ('true', CodeTone.number),
      ('then', CodeTone.keyword),
      ('2', CodeTone.number),
      ('else', CodeTone.keyword),
      ('0', CodeTone.number),
      ('least', CodeTone.keyword),
      ('predicate', CodeTone.keyword),
      ('P', CodeTone.function),
      ('bv8', CodeTone.type),
      ('array2?', CodeTone.type),
      ('int', CodeTone.type),
      ('map', CodeTone.type),
      ('int', CodeTone.type),
      ('seq', CodeTone.type),
      ('char', CodeTone.type),
    ]);
  });

  test('Dafny: a datatype\'s constructors are types, its fields not', () {
    const text = '''
datatype Tree<T> = Leaf | Node(left: Tree<T>, f: (int, int) -> bool)
codatatype Stream =
  | ghost Nil // no more
  | Cons(head: int, tail: Stream)
function Size(t: Tree<int>): nat {
  match t
  case Leaf => 0
  case Tree.Node(l, _, r) => Size(l) + 1
  case _ => 0
}''';
    expect(_toned(text, dafny), [
      ('datatype', CodeTone.keyword),
      ('Tree', CodeTone.type),
      ('Leaf', CodeTone.type),
      ('Node', CodeTone.type),
      ('int', CodeTone.type),
      ('int', CodeTone.type),
      ('bool', CodeTone.type),
      ('codatatype', CodeTone.keyword),
      ('Stream', CodeTone.type),
      ('ghost', CodeTone.keyword),
      ('Nil', CodeTone.type),
      ('// no more', CodeTone.comment),
      ('Cons', CodeTone.type),
      ('int', CodeTone.type),
      ('function', CodeTone.keyword),
      ('Size', CodeTone.function),
      ('int', CodeTone.type),
      ('nat', CodeTone.type),
      ('match', CodeTone.keyword),
      ('case', CodeTone.keyword),
      ('Leaf', CodeTone.type),
      ('0', CodeTone.number),
      ('case', CodeTone.keyword),
      ('Tree.Node', CodeTone.type),
      ('Size', CodeTone.function),
      ('1', CodeTone.number),
      ('case', CodeTone.keyword),
      ('0', CodeTone.number),
    ]);
  });

  test('Dafny: a prime ends a name, a char stands alone', () {
    const text = r"var x' := y'; var c := 'a'; var q := '\''; f('\n')";
    expect(_toned(text, dafny), [
      ('var', CodeTone.keyword),
      ('var', CodeTone.keyword),
      ("'a'", CodeTone.string),
      ('var', CodeTone.keyword),
      (r"'\''", CodeTone.string),
      ('f', CodeTone.function),
      (r"'\n'", CodeTone.string),
    ]);
  });

  test('Dafny: comments nest, strings hold what looks like a comment', () {
    const text = '''
/* outer /* inner */ still */ x
print "a // b", @"say ""hi"" /*
over lines"; // "not a string"''';
    expect(_toned(text, dafny), [
      ('/* outer /* inner */ still */', CodeTone.comment),
      ('print', CodeTone.keyword),
      ('"a // b"', CodeTone.string),
      ('@"say ""hi"" /*\nover lines"', CodeTone.string),
      ('// "not a string"', CodeTone.comment),
    ]);
  });

  test('Dafny: a declared name stands past an attribute\'s string, '
      'not past a line break', () {
    const text = '''
module {:options "-functionSyntax:4"} A.B {
  import opened Std.Wrappers
  // made new
  x := 1
}''';
    expect(_toned(text, dafny), [
      ('module', CodeTone.keyword),
      ('options', CodeTone.keyword),
      ('"-functionSyntax:4"', CodeTone.string),
      ('A.B', CodeTone.type),
      ('import', CodeTone.keyword),
      ('opened', CodeTone.keyword),
      ('Std.Wrappers', CodeTone.type),
      ('// made new', CodeTone.comment),
      ('1', CodeTone.number),
    ]);
  });

  final tla = codeGrammar('tla')!;

  test('TLA+ is found by its file and its fences, PlusCal by its own', () {
    expect(codeLanguageOfPath('/model/Spec.TLA'), 'tla');
    expect(codeGrammar(codeLanguageOfPath('a.tla')!), same(tla));
    expect(codeGrammar('TLA+'), same(tla));
    expect(codeGrammar('tlaplus'), same(tla));
    expect(codeGrammar('pcal'), same(codeGrammar('PlusCal')));
    expect(codeGrammar('pluscal'), isNot(same(tla)));
  });

  test('TLA+: a module, its words, definitions and literals', () {
    const text = r'''
---- MODULE Lease ----
EXTENDS Naturals,
        Sequences, TLC
CONSTANTS Devices, \* the keys
          None
VARIABLES lease
Max(a, b) == IF a > b THEN a ELSE b
f[n \in Nat] == n + 1
Init == lease = [d \in Devices |-> None]
Next == \E d \in Devices : lease' = [lease EXCEPT ![d] = "x"]
Spec == Init /\ [][Next]_lease /\ WF_lease(Next)
THEOREM Safe == Spec => []TRUE
M == INSTANCE Book WITH n <- 3
  LET g(x) == Len(x) IN \A y \in BOOLEAN : g(y) = \h1F
====''';
    expect(_toned(text, tla), [
      ('MODULE', CodeTone.keyword),
      ('Lease', CodeTone.type),
      ('EXTENDS', CodeTone.keyword),
      ('Naturals', CodeTone.type),
      ('Sequences', CodeTone.type),
      ('TLC', CodeTone.type),
      ('CONSTANTS', CodeTone.keyword),
      (r'\* the keys', CodeTone.comment),
      ('VARIABLES', CodeTone.keyword),
      ('Max', CodeTone.function),
      ('IF', CodeTone.keyword),
      ('THEN', CodeTone.keyword),
      ('ELSE', CodeTone.keyword),
      ('f', CodeTone.function),
      ('Nat', CodeTone.type),
      ('1', CodeTone.number),
      ('Init', CodeTone.function),
      ('Next', CodeTone.function),
      (r'\E', CodeTone.keyword),
      ('EXCEPT', CodeTone.keyword),
      ('"x"', CodeTone.string),
      ('Spec', CodeTone.function),
      ('WF_lease', CodeTone.keyword),
      ('THEOREM', CodeTone.keyword),
      ('Safe', CodeTone.function),
      ('TRUE', CodeTone.number),
      ('M', CodeTone.function),
      ('INSTANCE', CodeTone.keyword),
      ('Book', CodeTone.type),
      ('WITH', CodeTone.keyword),
      ('3', CodeTone.number),
      ('LET', CodeTone.keyword),
      ('g', CodeTone.function),
      ('Len', CodeTone.function),
      ('IN', CodeTone.keyword),
      (r'\A', CodeTone.keyword),
      ('BOOLEAN', CodeTone.type),
      ('g', CodeTone.function),
      (r'\h1F', CodeTone.number),
    ]);
  });

  test('TLA+: comments nest, a line comment opens nothing, '
      'strings hold what looks like a comment', () {
    const text = r'''
(* outer (* inner *) still *) x
\* a line (* opens nothing
y == "a \* b (* c \"q\"" \* "not a string"
(***************)
z''';
    expect(_toned(text, tla), [
      ('(* outer (* inner *) still *)', CodeTone.comment),
      (r'\* a line (* opens nothing', CodeTone.comment),
      ('y', CodeTone.function),
      (r'"a \* b (* c \"q\""', CodeTone.string),
      (r'\* "not a string"', CodeTone.comment),
      ('(***************)', CodeTone.comment),
    ]);
  });

  test('TLA+: steps of a proof, not a tuple', () {
    const text = r'''
<1>1. Init => Inv
  BY DEF Init, Inv
<1> QED OBVIOUS
x == <<1>> \o <<2>>''';
    expect(_toned(text, tla), [
      ('<1>1.', CodeTone.number),
      ('BY', CodeTone.keyword),
      ('DEF', CodeTone.keyword),
      ('<1>', CodeTone.number),
      ('QED', CodeTone.keyword),
      ('OBVIOUS', CodeTone.keyword),
      ('x', CodeTone.function),
      ('1', CodeTone.number),
      ('2', CodeTone.number),
    ]);
  });

  test('TLA+: an algorithm in a comment is PlusCal, not a comment', () {
    const text = r'''
(* --algorithm Counter
variables x = 0;
procedure Inc(n) begin
  Add: x := x + n;
  return;
end procedure;
fair process Worker \in 1..2
begin
  Loop: while x < 3 do
    call Inc(1); \* again (* still
  end while;
end process
end algorithm; *)
\* BEGIN TRANSLATION
Init == x = 0''';
    expect(_toned(text, tla), [
      ('(*', CodeTone.comment),
      ('algorithm', CodeTone.keyword),
      ('Counter', CodeTone.type),
      ('variables', CodeTone.keyword),
      ('0', CodeTone.number),
      ('procedure', CodeTone.keyword),
      ('Inc', CodeTone.function),
      ('begin', CodeTone.keyword),
      ('Add', CodeTone.function),
      ('return', CodeTone.keyword),
      ('end', CodeTone.keyword),
      ('procedure', CodeTone.keyword),
      ('fair', CodeTone.keyword),
      ('process', CodeTone.keyword),
      ('Worker', CodeTone.type),
      ('1', CodeTone.number),
      ('2', CodeTone.number),
      ('begin', CodeTone.keyword),
      ('Loop', CodeTone.function),
      ('while', CodeTone.keyword),
      ('3', CodeTone.number),
      ('do', CodeTone.keyword),
      ('call', CodeTone.keyword),
      ('Inc', CodeTone.function),
      ('1', CodeTone.number),
      (r'\* again (* still', CodeTone.comment),
      ('end', CodeTone.keyword),
      ('while', CodeTone.keyword),
      ('end', CodeTone.keyword),
      ('process', CodeTone.keyword),
      ('end', CodeTone.keyword),
      ('algorithm', CodeTone.keyword),
      ('*)', CodeTone.comment),
      (r'\* BEGIN TRANSLATION', CodeTone.comment),
      ('Init', CodeTone.function),
      ('0', CodeTone.number),
    ]);
  });

  test('TLA+: an algorithm not yet closed is cut at once', () async {
    final text =
        '(* --algorithm A\n${r'x := 1; \* c (* d'
                '\n' * 3000}y == 1\n';
    // A cut that never comes takes minutes and runs past the limit; alone
    // this takes a tenth of a second. Timed by the clock, it went red under
    // the load of a full check: 1.05 to 2.04 s against 1 s till 2026-12-05,
    // 9.6 s against 5 s on 2026-12-11 (task 272).
    final tones = await codeTonesAway(text, 'tla', limit: _patient);
    expect(tones, isNotNull);
    final tail = text.lastIndexOf('y == 1');
    expect(tones!.sublist(tail, tail + 6), [
      CodeTone.function,
      ...List.filled(4, CodeTone.none),
      CodeTone.number,
    ]);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('TLC: the words of the parts, the operators they name, '
      'the values of the constants', () {
    const text = r'''
\* Traces for the tests.
CONSTANTS
    A = A
    Procs <- TraceProcs
    MaxTerm = 240
    Name = "x"
    Waits = {0, 3}
    WritesMayFail = FALSE
(* the whole spec *)
SPECIFICATION TraceSpec
INVARIANTS
    TypeOK \* the types
    QueueDistinct
CHECK_DEADLOCK FALSE''';
    expect(_toned(text, codeGrammar('tlc')!), [
      (r'\* Traces for the tests.', CodeTone.comment),
      ('CONSTANTS', CodeTone.keyword),
      ('TraceProcs', CodeTone.function),
      ('240', CodeTone.number),
      ('"x"', CodeTone.string),
      ('0', CodeTone.number),
      ('3', CodeTone.number),
      ('FALSE', CodeTone.number),
      ('(* the whole spec *)', CodeTone.comment),
      ('SPECIFICATION', CodeTone.keyword),
      ('TraceSpec', CodeTone.function),
      ('INVARIANTS', CodeTone.keyword),
      ('TypeOK', CodeTone.function),
      (r'\* the types', CodeTone.comment),
      ('QueueDistinct', CodeTone.function),
      ('CHECK_DEADLOCK', CodeTone.keyword),
      ('FALSE', CodeTone.number),
    ]);
  });

  test('PlusCal in its own fence, in its C syntax', () {
    const text = r'''
algorithm Mutex {
  variables flag = [i \in 1..2 |-> FALSE];
  process (P \in 1..2) {
    enter: await \A j \in 1..2 : ~flag[j];
    flag[self] := TRUE
  }
}''';
    expect(_toned(text, codeGrammar('pluscal')!), [
      ('algorithm', CodeTone.keyword),
      ('Mutex', CodeTone.type),
      ('variables', CodeTone.keyword),
      ('1', CodeTone.number),
      ('2', CodeTone.number),
      ('FALSE', CodeTone.number),
      ('process', CodeTone.keyword),
      ('P', CodeTone.type),
      ('1', CodeTone.number),
      ('2', CodeTone.number),
      ('enter', CodeTone.function),
      ('await', CodeTone.keyword),
      (r'\A', CodeTone.keyword),
      ('1', CodeTone.number),
      ('2', CodeTone.number),
      ('self', CodeTone.keyword),
      ('TRUE', CodeTone.number),
    ]);
  });

  test(
    'TLA+: the lease model is cut in time, its line comments whole',
    () async {
      for (final name in ['LeaseBook', 'MC', 'Trace']) {
        final text = File('tool/lease_model/$name.tla').readAsStringSync();
        final tones = await codeTonesAway(text, 'tla', limit: _patient);
        expect(tones, isNotNull, reason: name);
        var at = 0;
        for (final line in text.split('\n')) {
          final start = line.indexOf(r'\*');
          if (line.trimLeft().startsWith(r'\*')) {
            expect(tones!.sublist(at + start, at + line.length).toSet(), {
              CodeTone.comment,
            }, reason: '$name: $line');
          }
          at += line.length + 1;
        }
      }
    },
    timeout: const Timeout(Duration(seconds: 120)),
  );
}
