import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';

/// Lets the real file system finish what [runs] started, a start or a
/// denial: each of its answers lands in the case's own zone, a pump after
/// it. [runs] keeps its journal in [folder].
///
/// Until the book is still: no run on its way to its process (the cases
/// start nothing, so a run told as running is one whose start still waits
/// on the disk), and the journal on disk is the one in memory. A busy
/// machine takes longer than any fixed wait over the folder, the log and
/// the journal a start goes through: ten rounds of 10 ms lost a start in a
/// full run (2026-10-29). With no [runs], one round.
Future<void> settleRunBook(
  WidgetTester tester,
  RunBook? runs,
  Directory folder,
) async {
  Future<bool> still() async {
    if (runs == null) return true;
    if (runs.records.any((r) => r.status == RunStatus.running)) return false;
    final file = File('${folder.path}/runs.json');
    final kept = await file.exists() ? await file.readAsString() : null;
    if (kept == null) return runs.records.isEmpty;
    return kept ==
        jsonEncode({
          'records': [for (final r in runs.records) r.toJson()],
        });
  }

  for (var i = 0; ; i++) {
    expect(i, lessThan(500), reason: 'the run book never settled');
    final done = (await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return still();
    }))!;
    await tester.pumpAndSettle();
    if (done) return;
  }
}
