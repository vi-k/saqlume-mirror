import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../marks/mark_mode.dart';
import '../marks/mark_note.dart';
import '../marks/mark_painter.dart' show markColour;
import '../marks/mark_place.dart';
import '../marks/marked_picture.dart' show PlaceMark;
import '../marks/marked_words.dart';
import 'html_page_view.dart';
import 'page_marks_script.dart';
import 'page_pictures.dart';
import 'page_shot.dart';

/// The remarks on the places of an html page (the owner's task 647), over
/// [child], the page: with [mode] on, the element under the pointer is framed
/// and a press chooses it, a press held on frames any part of the page, both
/// done by the page's own script ([pageMarksScript]); the field for the words opens by it here. What is
/// sent is a shot of the place ([shootPage]).
class PageMarksLayer extends StatefulWidget {
  const PageMarksLayer({
    super.key,
    required this.path,
    required this.tab,
    required this.pages,
    required this.mode,
    required this.marks,
    required this.keys,
    required this.child,
  });

  /// The page's file, its whole path, and the key of its tab ([htmlTabKey]).
  final String path;
  final String tab;
  final HtmlPages pages;
  final MarkMode mode;
  final MarkPlace marks;

  /// The focus of the page under it.
  final FocusNode keys;
  final Widget child;

  @override
  State<PageMarksLayer> createState() => _PageMarksLayerState();
}

class _PageMarksLayerState extends State<PageMarksLayer> {
  StreamSubscription<PageMarksSaid>? _said;

  /// Where the chosen element is, as the page said last; null until it does.
  final _place = ValueNotifier<PagePlace?>(null);

  /// What the page was told last; null before, and once it is loaded anew.
  String? _told;

  /// What the pictures under the frames hold since the page was loaded, by
  /// their paths, and those being read.
  final _stamps = <String, String>{};
  final _reading = <String>{};

  /// How many times the page was loaded: an older answer is of no use.
  var _loads = 0;

  /// The pointer is over the remark's field, which a page of the Mac does
  /// not know: it hears it too.
  var _overNote = false;

  late var _wasOn = widget.mode.on;
  late var _spot = widget.mode.spot;

  @override
  void initState() {
    super.initState();
    _listen();
    _tell();
  }

  @override
  void didUpdateWidget(PageMarksLayer old) {
    super.didUpdateWidget(old);
    if (old.tab == widget.tab &&
        identical(old.pages, widget.pages) &&
        identical(old.mode, widget.mode) &&
        identical(old.marks, widget.marks)) {
      return;
    }
    _leave(old);
    _forget();
    _place.value = null;
    _wasOn = widget.mode.on;
    _spot = widget.mode.spot;
    _listen();
    _tell();
  }

  @override
  void dispose() {
    _leave(widget);
    _place.dispose();
    super.dispose();
  }

  void _listen() {
    _said = widget.pages.marksOf(widget.tab).listen(_heard);
    widget.mode.addListener(_modeChanged);
    widget.marks.addListener(_tell);
  }

  void _leave(PageMarksLayer of) {
    unawaited(_said?.cancel());
    of.mode.removeListener(_modeChanged);
    of.marks.removeListener(_tell);
  }

  void _modeChanged() {
    final MarkMode(:on, :spot) = widget.mode;
    // The keys are the page's as the mode is turned by its button, and once
    // the field that had them goes.
    if (on != _wasOn || spot == null && _spot != null) {
      widget.keys.requestFocus();
      widget.pages.takeKeys(widget.tab);
    }
    _wasOn = on;
    _spot = spot;
    if (spot == null) {
      _overNote = false;
      _place.value = null;
    }
    _tell();
    setState(() {});
  }

  /// The page, loaded anew or another, knows of nothing told before.
  void _forget() {
    _told = null;
    _loads++;
    _stamps.clear();
    _reading.clear();
  }

  /// Whether the pictures under the frame of [mark] are the ones it was drawn
  /// over, as far as known; those not read yet go into [unread].
  bool _sameUnder(PlaceMark mark, Set<String> unread) {
    var same = true;
    for (final MapEntry(key: name, value: stamp) in mark.pictures.entries) {
      final path = pagePicturePath(name, widget.path);
      final now = _stamps[path];
      if (now == null) unread.add(path);
      if (now != stamp) same = false;
    }
    return same;
  }

  Future<void> _read(List<String> paths) async {
    final loads = _loads;
    _reading.addAll(paths);
    final stamps = await widget.pages.stamps(paths);
    if (!mounted || loads != _loads) return;
    _reading.removeAll(paths);
    _stamps.addAll(stamps);
    _tell();
  }

  /// Tells the page of the remarks, when it was not told the same.
  void _tell() {
    final MarkMode(:on, :spot) = widget.mode;
    final unread = <String>{};
    final marks = [
      for (final marked in widget.marks.marked)
        if (marked.source == widget.path)
          for (final mark in marked.marks)
            if (mark.selector case final selector?
                when _sameUnder(mark, unread))
              (
                number: mark.number,
                selector: selector,
                trace: mark.trace,
                part: mark.part,
              ),
    ];
    final read = [...unread.where((path) => !_reading.contains(path))];
    if (read.isNotEmpty) unawaited(_read(read));
    // The frames a page has from before stay on it till it is known whether
    // they still do.
    if (_told == null && !on && unread.isNotEmpty) return;
    final shows = on || marks.isNotEmpty;
    // A page with none is left alone.
    if (_told == null && !shows && !widget.pages.marked.contains(widget.tab)) {
      return;
    }
    final script = widget.pages.marksScript((
      on: on,
      hover: !_overNote,
      marks: marks,
      chosen: switch (spot) {
        PageSpot(:final id, :final selector, :final trace, :final part) => (
          id: id,
          selector: selector,
          trace: trace,
          part: part,
        ),
        _ => null,
      },
    ));
    if (script == _told) return;
    _told = script;
    shows
        ? widget.pages.marked.add(widget.tab)
        : widget.pages.marked.remove(widget.tab);
    widget.pages.run(widget.tab, script);
  }

  void _heard(PageMarksSaid said) {
    final mode = widget.mode;
    switch (said) {
      case PageMarksReady():
        _forget();
        widget.pages.marked.remove(widget.tab);
        _tell();
      case PageMarksEsc():
        pageMarksEsc(mode);
      case PageMarksChosen(:final spot, :final place):
        if (!mode.on || mode.adding) return;
        _place.value = place;
        mode.choose(spot);
      case PageMarksPlace(:final id, :final place):
        if (mode.spot case PageSpot(id: final chosen) when chosen == id) {
          // No more in the page: the words wait for another place.
          if (place == null && !mode.adding) return mode.close();
          if (place != null) setState(() => _place.value = place);
        }
      case PageMarksStamped() || PageMarksHidden():
    }
  }

  void _add(PageSpot spot, String words) {
    act(Act(OwnerAction.markAdd, file: widget.path));
    final PageMarksLayer(:path, :tab, :pages) = widget;
    unawaited(
      widget.mode.add(widget.marks, () async {
        final shot = await pages.shootMarked(tab);
        if (shot == null) return null;
        final names = {
          for (final address in spot.pictures) ?pagePictureName(address, path),
        };
        final loads = _loads;
        final stamps = names.isEmpty
            ? const <String, String>{}
            : await pages.stamps([
                for (final name in names) pagePicturePath(name, path),
              ]);
        // Known already: the frame is there as the remark is.
        if (mounted && loads == _loads) _stamps.addAll(stamps);
        return MarkRemark(
          source: path,
          bytes: shot.png,
          kind: 'png',
          rect: shot.place,
          words: words,
          page: true,
          selector: spot.selector,
          trace: spot.trace,
          part: spot.part,
          pictures: {
            for (final name in names)
              name: stamps[pagePicturePath(name, path)] ?? '',
          },
          element: spot.element,
          said: spot.said,
        );
      }, AppLocalizations.of(context)!),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spot = widget.mode.spot;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (spot is PageSpot && _place.value != null)
            CustomSingleChildLayout(
              delegate: MarkNotePlace(
                () => _inView(constraints.biggest),
                relayout: _place,
              ),
              child: MouseRegion(
                onEnter: (_) => _over(true),
                onExit: (_) => _over(false),
                child: MarkNote(
                  mode: widget.mode,
                  place: widget.marks,
                  source: null,
                  onAdd: (words) => _add(spot, words),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _over(bool over) {
    _overNote = over;
    if (mounted) _tell();
  }

  /// The place in the points of the view, [size] large, which a page zoomed
  /// by itself does not count in.
  Rect _inView(Size size) {
    final place = _place.value;
    if (place == null) return Rect.zero;
    final PagePlace(:rect, :view) = place;
    final x = size.width / view.width, y = size.height / view.height;
    final shown = Rect.fromLTRB(
      rect.left * x,
      rect.top * y,
      rect.right * x,
      rect.bottom * y,
    );
    // What is seen of one larger than the view: the field stands by that.
    final seen = shown.intersect(Offset.zero & size);
    return seen.width > 0 && seen.height > 0 ? seen : shown;
  }
}

/// Escape with the remarks on: the field goes first, then the mode.
void pageMarksEsc(MarkMode mode) {
  if (!mode.on) return;
  mode.spot != null ? mode.close() : mode.toggle();
}

/// What a key that came to the window from a page or the field over it does
/// to the remarks of [path]: the one that turns them, and Escape while they
/// are on. Null for any other.
KeyEventResult? pageMarksKey(KeyEvent event, MarkMode? mode, String path) {
  if (mode == null || event is KeyUpEvent) return null;
  if (isQuoteKey(event)) {
    if (event is KeyDownEvent) {
      act(Act(OwnerAction.tabMarks, by: ActBy.key, on: !mode.on, file: path));
      mode.toggle();
    }
    return KeyEventResult.handled;
  }
  final keys = HardwareKeyboard.instance;
  if (event.logicalKey != LogicalKeyboardKey.escape ||
      !mode.on ||
      keys.isMetaPressed ||
      keys.isControlPressed ||
      keys.isAltPressed ||
      keys.isShiftPressed) {
    return null;
  }
  if (event is KeyDownEvent) pageMarksEsc(mode);
  return KeyEventResult.handled;
}

/// [markColour] as a page's styles write it.
final pageMarkColour =
    '#${(markColour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
