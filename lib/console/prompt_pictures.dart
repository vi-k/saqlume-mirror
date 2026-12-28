import 'dart:io';

import 'package:clock/clock.dart';

import '../core/model/window_values.dart';
import 'prompt_drafts.dart';

/// The copies of the pictures pasted into History's own prompts:
/// `<root>/prompt-paste/`, beside its drafts (task 282). Each picture a
/// copy of its own, the owner's file never touched.
///
/// A copy goes once no draft names it — in the window's [book] or on the
/// disk ([drafts]) — and it is a day old, or as old as the settings file has
/// it: a prompt sent hands codex the path alone, and codex reads the file as
/// it sends its turn, so a copy sent is kept that long from its sending
/// ([sent]). One let go by its × or
/// with the draft emptied ([letGo]) is made old at once. Swept on the
/// first paste of a run and as the window quits, after the drafts are
/// written ([sweep]).
final class PromptPictures {
  PromptPictures(this.folder);

  final String folder;

  var _swept = false;

  /// Sweeps the folder once a run, as the first picture is pasted.
  void sweepOnce(PromptDraftBook book, PromptDrafts? drafts) {
    if (_swept) return;
    sweep(book, drafts);
  }

  /// Deletes the copies no draft names that are older than they are kept:
  /// past codex reading what was sent with its turn.
  void sweep(PromptDraftBook book, PromptDrafts? drafts, {DateTime? now}) {
    _swept = true;
    final at = now ?? clock.now();
    final kept = (drafts?.values ?? WindowValues.defaults)().time(
      WindowNumber.picturesKept,
    );
    final named = {...book.images, ...?drafts?.images};
    try {
      for (final file in Directory(folder).listSync().whereType<File>()) {
        if (named.contains(file.path)) continue;
        try {
          if (at.difference(file.lastModifiedSync()) > kept) file.deleteSync();
        } on FileSystemException {
          // Gone already.
        }
      }
    } on FileSystemException {
      // No picture pasted yet.
    }
  }

  /// [paths] went with a prompt: kept a day from now, for codex to read.
  static void sent(Iterable<String> paths) {
    final now = clock.now();
    for (final path in paths) {
      try {
        File(path).setLastModifiedSync(now);
      } on FileSystemException {
        // Gone already: nothing to keep.
      }
    }
  }

  /// [paths] let go without going: the next sweep takes them, unless a
  /// draft still names them.
  static void letGo(Iterable<String> paths) {
    // Older than any copy may be kept.
    final old = clock.now().subtract(
      Duration(days: WindowNumber.picturesKept.most + 1),
    );
    for (final path in paths) {
      try {
        File(path).setLastModifiedSync(old);
      } on FileSystemException {
        // Gone already.
      }
    }
  }
}

/// Where History's own prompts keep their pictures: `prompt-paste/` beside
/// the drafts' folder of [drafts].
String promptPasteFolder(PromptDrafts drafts) {
  final directory = drafts.directory;
  final cut = directory.lastIndexOf('/');
  return '${cut < 0 ? '.' : directory.substring(0, cut)}/prompt-paste';
}

/// The one [PromptPictures] of each folder this run: swept once.
PromptPictures promptPicturesIn(String folder) =>
    _promptPictures.putIfAbsent(folder, () => PromptPictures(folder));

final _promptPictures = <String, PromptPictures>{};
