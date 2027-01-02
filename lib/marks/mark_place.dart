import 'package:flutter/foundation.dart';

import '../l10n/app_localizations.dart';
import 'marked_picture.dart';
import 'marked_words.dart';

/// Where the remarks made in a tab go: the prompt of a Conversation or the
/// comment of a task. It rings when what it says may have changed.
abstract interface class MarkPlace implements Listenable {
  /// Said under the remark's field, «To the prompt».
  String label(AppLocalizations words);

  /// The pictures of its draft remarks were made on, with the frames whose
  /// lines are there: a tab shows those of its file.
  List<MarkedPicture> get marked;

  /// Why it takes no remark on the file [source] now, on a shot of a page
  /// with none; null where it does.
  MarkRefusal? refusal({String? source});

  /// It is asked no more: its listeners hear nothing after. A remark being
  /// put in goes on.
  void dispose();

  /// Puts [remark] in; null once it is there, else why not.
  Future<MarkRefusal?> add(MarkRemark remark, AppLocalizations words);
}

/// How [words] writes a remark's line.
MarkLineWords markLineWords(AppLocalizations words) => (
  label: (number) => words.markLabel(number),
  quoted: (said) => words.markSaid(said),
  partOf: (element) => words.markPartOf(element),
);
