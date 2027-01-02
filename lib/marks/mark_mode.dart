import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show TextEditingValue;

import '../l10n/app_localizations.dart';
import 'mark_place.dart';
import 'marked_picture.dart';
import 'marked_words.dart';

/// The place chosen in a tab for the remark being written.
@immutable
sealed class MarkSpot {
  const MarkSpot();
}

/// A place of a picture: [part] of its sides, from 0 to 1, so that it stays
/// where it is on a picture written anew in another size.
final class PictureSpot extends MarkSpot {
  const PictureSpot(this.part);

  final Rect part;

  /// The place on the picture drawn at [size].
  Rect on(Size size) => Rect.fromLTRB(
    part.left * size.width,
    part.top * size.height,
    part.right * size.width,
    part.bottom * size.height,
  );

  @override
  bool operator ==(Object other) => other is PictureSpot && other.part == part;

  @override
  int get hashCode => part.hashCode;
}

/// An element of a page, or a [part] of one a frame was drawn around, as the
/// page named it when it was pressed: [id] tells this press from another of
/// the same element.
final class PageSpot extends MarkSpot {
  const PageSpot({
    required this.id,
    required this.selector,
    required this.trace,
    required this.element,
    required this.said,
    this.part,
    this.pictures = const [],
  });

  final String id;

  /// How the page finds it again ([PlaceMark.selector], [PlaceMark.trace]);
  /// null where it cannot.
  final String? selector;
  final String? trace;

  /// The part of it, as the page counts ([PlaceMark.part]); null for the
  /// whole of it.
  final Rect? part;

  /// The addresses of the pictures the element of a [part] shows.
  final List<String> pictures;

  /// Its short name, `button.save`, and the beginning of its text, or of
  /// the text in the [part].
  final String element;
  final String said;

  @override
  bool operator ==(Object other) => other is PageSpot && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Remarks on the places of a tab's file, turned on and off over the tab,
/// and the one being written there (task 647).
final class MarkMode extends ChangeNotifier {
  var _on = false;
  MarkSpot? _spot;
  var _words = TextEditingValue.empty;
  var _adding = false;
  MarkRefusal? _failed;

  /// Whether a press in the tab chooses a place.
  bool get on => _on;

  /// The place whose remark is being written; null with no field open.
  MarkSpot? get spot => _spot;

  /// What is written of it, kept with the field closed for the next place.
  TextEditingValue get words => _words;

  /// Whether the remark is on its way into its draft, its frame being drawn.
  bool get adding => _adding;

  /// Why it was not put there; null once it is changed or has another place.
  MarkRefusal? get failed => _failed;

  /// On or off; off closes the field, its words kept.
  void toggle() {
    _on = !_on;
    _spot = null;
    _failed = null;
    notifyListeners();
  }

  /// The field opens at [spot], with the words written for another place and
  /// not added. Not while a remark is being put in.
  void choose(MarkSpot spot) {
    if (!_on || _adding) return;
    _spot = spot;
    _failed = null;
    notifyListeners();
  }

  /// Closes the field, its words kept.
  void close() {
    if (_spot == null) return;
    _spot = null;
    _failed = null;
    notifyListeners();
  }

  /// What the field holds now.
  void write(TextEditingValue words) {
    if (words == _words) return;
    final changed = words.text != _words.text;
    _words = words;
    if (!changed || _failed == null) return;
    _failed = null;
    notifyListeners();
  }

  /// Puts what [remark] gives into [place]; once it is there, the field
  /// closes and its words go. Refused, both stay, and [failed] says why:
  /// [MarkRefusal.unshot] for a page no shot came out of, a null remark.
  Future<void> add(
    MarkPlace place,
    FutureOr<MarkRemark?> Function() remark,
    AppLocalizations words,
  ) async {
    if (_adding) return;
    _adding = true;
    _failed = null;
    notifyListeners();
    MarkRefusal? refused = MarkRefusal.unwritten;
    try {
      refused = switch (await remark()) {
        final remark? => await place.add(remark, words),
        null => MarkRefusal.unshot,
      };
    } finally {
      _adding = false;
      _failed = refused;
      if (refused == null) {
        _spot = null;
        _words = TextEditingValue.empty;
      }
      notifyListeners();
    }
  }
}

/// The modes of the window's tabs ([MarkMode]), by the row and the path of
/// each, while the window lives.
final class MarkModes {
  final _modes = <(String, String), MarkMode>{};

  /// The mode of the tab [path] of the row [key].
  MarkMode of(String key, String path) =>
      _modes.putIfAbsent((key, path), MarkMode.new);

  /// The tab [from] of the row [key] is at [to] now, the same file.
  void move(String key, String from, String to) {
    final mode = _modes.remove((key, from));
    if (mode != null) _modes[(key, to)] = mode;
  }

  /// Lets go of the tabs that are not [open].
  void keep(bool Function(String key, String path) open) =>
      _modes.removeWhere((at, _) => !open(at.$1, at.$2));
}
