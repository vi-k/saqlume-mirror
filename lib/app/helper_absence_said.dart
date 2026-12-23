import '../core/ipc/helper_client.dart';
import '../l10n/app_localizations.dart';

/// What the owner is told when a command found no helper, by why (task 429).
///
/// One sentence for every place a command can fail this way — the window's
/// notice, the tracker's refusals, its analytics — so that a helper the owner
/// took off is never called a connection that will be back in a few seconds.
String helperAbsenceSaid(AppLocalizations words, HelperAbsence why) =>
    switch (why) {
      HelperAbsence.lost => words.failureHelperDisconnected,
      HelperAbsence.withdrawn => words.failureHelperWithdrawn,
      HelperAbsence.awaitsApproval => words.failureHelperAwaitsApproval,
      HelperAbsence.missing => words.failureHelperMissing,
      HelperAbsence.unreadable => words.failureHelperUnreadable,
    };
