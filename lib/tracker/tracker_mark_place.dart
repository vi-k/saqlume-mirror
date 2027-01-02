import 'package:flutter/foundation.dart';

import '../l10n/app_localizations.dart';
import '../marks/mark_place.dart';
import '../marks/marked_picture.dart';
import '../marks/marked_words.dart';
import 'tracker_book.dart';
import 'tracker_model.dart';

/// The comment of a task not sent yet as the place remarks go to from a
/// picture or a page opened in the task's tab (task 647): the draft of the
/// book, whether the task's tab is shown or not.
final class TrackerMarkPlace extends ChangeNotifier implements MarkPlace {
  /// The comment of [ref] of [project].
  TrackerMarkPlace(this._book, this.project, this.ref)
    : _tab = trackerTabPath(project, ref) {
    _book
      ..addListener(notifyListeners)
      ..listenDraft(_tab, _heard);
  }

  final TrackerBook _book;
  final String project;
  final TrackerRef ref;
  final String _tab;

  void _heard(Object? by) => notifyListeners();

  @override
  void dispose() {
    _book
      ..removeListener(notifyListeners)
      ..unlistenDraft(_tab, _heard);
    super.dispose();
  }

  @override
  String label(AppLocalizations words) => words.markToComment(switch (ref) {
    TrackerNumber(:final value) => '#$value',
    TrackerRoutineKey(:final value) => '@$value',
  });

  @override
  List<MarkedPicture> get marked {
    final draft = _book.draft(_tab);
    return [
      for (final picture in draft?.marked ?? const <MarkedPicture>[])
        picture.withMarks(picture.living(draft!.text)),
    ];
  }

  @override
  MarkRefusal? refusal({String? source}) {
    final item = _book.list(project)?.itemOf(ref);
    if (item == null || item.duplicate || item.headerBroken) {
      return MarkRefusal.gone;
    }
    if (_book.draft(_tab)?.edit != null) return MarkRefusal.editing;
    final full = _book.marks?.isFull(_tab, source: source) ?? false;
    return full ? MarkRefusal.pictures : null;
  }

  @override
  Future<MarkRefusal?> add(MarkRemark remark, AppLocalizations words) async {
    final source = remark.page ? null : remark.source;
    final marks = _book.marks;
    if (marks == null) return refusal(source: source) ?? MarkRefusal.unwritten;
    return marks.add(
      _tab,
      remark,
      markLineWords(words),
      refusal: () => refusal(source: source),
    );
  }
}
