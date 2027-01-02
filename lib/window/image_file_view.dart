import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../console/console_link.dart';
import '../console/console_palette.dart';
import '../console/terminal_row.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../marks/mark_mode.dart';
import '../marks/mark_note.dart';
import '../marks/mark_place.dart';
import '../marks/marked_words.dart';
import '../marks/picture_marks.dart';
import '../project/folder_watcher.dart';

/// A picture in a tab of the window's centre, beside a session's console.
///
/// The owner on 2026-11-18: «как предлагаешь показывать картинки внутри
/// saqlume?», then «Делай: Cmd-клик открывает картинку во вкладке, без новых
/// пакетов». Flutter's own codecs read it ([consoleLinkIsImage] names the
/// kinds they take), at its own size or smaller, never larger, so that the
/// whole of it is seen. The trackpad's pinch and Command with `+` and `-`
/// zoom it, Command-0 shows it at its actual size and Command-9 fits it
/// again, as Preview's keys do (the owner on 2026-11-18, «Сделай как в
/// Просмотре: ⌘0 — реальный размер, ⌘9 — вписать»); a drag moves it, and a
/// checkerboard shows what is transparent in it. The line under it says
/// those keys, how far it is zoomed, 100 % being its actual size, and its
/// size in pixels.
///
/// The file is read again when it changes, as an agent overwrites a
/// screenshot under the same name: the bytes are read here and handed to
/// the picture, since an image read by its path is kept by that path in
/// Flutter's cache and stays as it was. A file gone leaves the picture last
/// read under a note.
///
/// The arrows left and right go to the picture before and after it in its
/// folder, by name as Finder lists them, as Preview and Quick Look do: the
/// owner's word of 2026-11-20, «при просмотре картинок дать возможность
/// листать по стрелкам влево/вправо картинки, находящиеся рядом». The line
/// under it says where it stands among them. Esc closes it and goes back
/// to what was shown before it (the owner's word of 2026-11-20, «Esc должен
/// закрывать картинку и возвращать назад»).
///
/// Where remarks have a place to go ([marks]), they are written on places
/// of the picture (the owner's task 647): with [mode] on, the mouse draws a
/// frame, and a field for the words opens by it. The picture is then moved
/// by two fingers and the wheel alone. Esc closes one thing at a time: the
/// field, the mode, the tab. The frames of the remarks not sent yet are seen
/// with the mode off too.
class ImageFileView extends StatefulWidget {
  const ImageFileView({
    super.key,
    required this.path,
    this.watcher,
    this.settle = const Duration(milliseconds: 150),
    this.onStep,
    this.onClose,
    this.place,
    this.onPlace,
    this.mode,
    this.marks,
  }) : assert((mode == null) == (marks == null), 'one without the other');

  /// Whether remarks are being made here, and the one being written.
  final MarkMode? mode;

  /// Where the remarks go; no remarks without it.
  final MarkPlace? marks;

  /// How the picture was zoomed and moved when it was shown last, as
  /// [onPlace] told it; fitted when null. A tab shown again opens it there:
  /// task 24 of the tracker, «при переходе с вкладки на вкладку сейчас
  /// теряется масштаб и позиция картинок». The view takes a copy.
  final Matrix4? place;

  /// Told a copy of the zoom and move after each change of the owner's: the
  /// keys, the pinch, a drag.
  final ValueChanged<Matrix4>? onPlace;

  /// Shows the picture at the path given in place of this one; the arrows
  /// do nothing without it.
  final ValueChanged<String>? onStep;

  /// Closes the picture and goes back to what was shown before it: Esc,
  /// which does nothing without it.
  final VoidCallback? onClose;

  /// The picture's absolute path.
  final String path;

  /// What tells of changes in the file's folder: the window's own when null.
  final FolderWatcher? watcher;

  /// How long changes are let settle before the file is read again: a
  /// program writes a picture in more than one go.
  final Duration settle;

  /// How far the picture zooms out of its fitted size, and in past its
  /// actual size.
  static const minScale = 0.25;
  static const maxScale = 32.0;

  @override
  State<ImageFileView> createState() => ImageFileViewState();
}

/// What the view has of its file.
sealed class _Picture {
  const _Picture();
}

final class _Reading extends _Picture {
  const _Reading();
}

/// The file's bytes and the size their header says, in pixels.
final class _Read extends _Picture {
  _Read(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;

  /// What the remarks on these very bytes go by ([MarkedPicture.stamp]).
  late final stamp = '${sha256.convert(bytes)}';
}

/// Bytes no codec here takes.
final class _Unreadable extends _Picture {
  const _Unreadable();
}

/// No file at the path, and nothing read before.
final class _Gone extends _Picture {
  const _Gone();
}

@visibleForTesting
class ImageFileViewState extends State<ImageFileView> {
  final _zoom = TransformationController();
  final _keys = FocusNode(debugLabel: 'image-file');
  _Picture _picture = const _Reading();

  /// The file was there once and is not now: the picture read last stays.
  bool _gone = false;

  /// The pictures of the file's folder in Finder's order, read with the
  /// file.
  List<String> _beside = const [];
  StreamSubscription<FolderEvent>? _watch;
  Timer? _settle;
  int _reads = 0;

  /// The number of the read shown last ([_shows]).
  int _lastShown = 0;

  /// How many reads of the file have ended, overtaken or not: what a test
  /// waits on, rather than on time.
  int _readsEnded = 0;

  @visibleForTesting
  int get readsEnded => _readsEnded;

  /// How many reads of the file have begun: a test waits for all of them
  /// to end, the read at once and the one once the watch hears among them.
  @visibleForTesting
  int get readsBegun => _reads;

  /// How much the picture was shrunk to fit the view, 1 when it fits at its
  /// actual size; null before it is laid out. The line under it reads it
  /// for the zoom it says, a frame after the layout that finds it.
  final _fit = ValueNotifier<double?>(null);

  /// The scale the picture is zoomed to, 1 being its first size.
  @visibleForTesting
  double get scale => _zoom.value.getMaxScaleOnAxis();

  /// The zoom the line under the picture says: 100 at its actual size, a
  /// pixel of it a pixel of the screen.
  int? get _percent => switch (_fit.value) {
    final fit? => (scale * fit * 100).round(),
    null => null,
  };

  @override
  void initState() {
    super.initState();
    _zoom.value = widget.place?.clone() ?? Matrix4.identity();
    _zoom.addListener(_tellPlace);
    widget.mode?.addListener(_modeChanged);
    _start();
  }

  /// The keys are the view's as the mode is turned by its button, and once
  /// the field of a remark goes that had them.
  void _modeChanged() {
    final on = widget.mode?.on ?? false;
    if (on != _wasOn || widget.mode?.spot == null && _keys.hasFocus) {
      _keys.requestFocus();
    }
    setState(() => _wasOn = on);
  }

  late var _wasOn = widget.mode?.on ?? false;

  /// The frame being drawn, in the points of the picture as first shown;
  /// where it was begun, and whether the picture was there at all.
  final _drawing = ValueNotifier<Rect?>(null);
  Offset? _drawnFrom;

  @override
  void didUpdateWidget(ImageFileView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.mode, widget.mode)) {
      oldWidget.mode?.removeListener(_modeChanged);
      widget.mode?.addListener(_modeChanged);
      _wasOn = widget.mode?.on ?? false;
      _drawnFrom = null;
    }
    if (oldWidget.path == widget.path) return;
    _stop();
    _picture = const _Reading();
    _gone = false;
    _placing = true;
    _zoom.value = widget.place?.clone() ?? Matrix4.identity();
    _placing = false;
    _start();
  }

  /// The zoom is set from [ImageFileView.place], not moved by the owner.
  var _placing = false;

  void _tellPlace() {
    if (!_placing) widget.onPlace?.call(_zoom.value.clone());
  }

  @override
  void dispose() {
    _zoom.removeListener(_tellPlace);
    widget.mode?.removeListener(_modeChanged);
    _drawing.dispose();
    _stop();
    _fit.dispose();
    _zoom.dispose();
    _keys.dispose();
    super.dispose();
  }

  void _start() {
    final watcher = widget.watcher ?? FolderWatcher.shared;
    final folder = _folderOf(widget.path);
    _watch = watcher
        .watch(folder)
        .where(
          (event) =>
              event.path == widget.path || event.destination == widget.path,
        )
        .listen((_) => _changed(), onError: (Object _, StackTrace _) {});
    // Read at once, and again once the watch hears: a change between a
    // read and the watch's first look is told by no event when macOS loses
    // it, nor by the look, for a file gone or a link led elsewhere (codex
    // review of task 210, round 3). Not only then: the watch starts in the
    // watcher's isolate, which waits for a busy fseventsd seconds a watch,
    // and the picture showed nothing all that while (2026-12-12).
    unawaited(_read());
    final watching = _watch;
    unawaited(
      watcher.ready(folder).then((_) {
        if (mounted && identical(_watch, watching)) return _read();
      }),
    );
  }

  void _stop() {
    _settle?.cancel();
    _settle = null;
    unawaited(_watch?.cancel());
    _watch = null;
  }

  void _changed() {
    _settle?.cancel();
    _settle = Timer(widget.settle, () => unawaited(_read()));
  }

  /// Reads the file and what size it says it is; a read that ends after a
  /// later one was shown is let go. One begun later and still under way
  /// does not let it go: the read at once would wait, for nothing, for the
  /// one once the watch hears, which begins before it ends.
  Future<void> _read() async {
    try {
      await _readNow();
    } finally {
      _readsEnded++;
    }
  }

  Future<void> _readNow() async {
    final path = widget.path;
    final number = ++_reads;
    _beside = picturesBeside(path);
    final Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException {
      if (!_shows(number, path)) return;
      setState(() {
        if (_picture is _Read) {
          _gone = true;
        } else {
          _picture = const _Gone();
        }
      });
      return;
    }
    // The same bytes read again, as once the watch hears, are the picture
    // shown: its size is not read anew, nor the picture drawn anew. The line
    // under it is: the pictures beside it may have changed meanwhile.
    if (_picture case _Read(bytes: final shown) when _same(shown, bytes)) {
      if (!_shows(number, path)) return;
      setState(() => _gone = false);
      return;
    }
    final size = await pictureSizeOf(bytes);
    if (!_shows(number, path)) return;
    setState(() {
      _gone = false;
      _picture = size == null
          ? const _Unreadable()
          : _Read(bytes, size.width, size.height);
    });
  }

  /// Whether the read [number] of [path], ended now, is shown: none later
  /// was, and the view still shows [path]. It counts as shown from here.
  bool _shows(int number, String path) {
    if (!mounted || number < _lastShown || path != widget.path) return false;
    _lastShown = number;
    return true;
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Zooms by [factor] around the middle of the view, within the scales the
  /// view allows.
  void _zoomBy(double factor, Size view, double fit) {
    final now = scale;
    final to = (now * factor).clamp(ImageFileView.minScale, _maxScale(fit));
    if (to == now) return;
    _zoom.value = _around(view, to / now)..multiply(_zoom.value);
  }

  /// The scale of [step] around the middle of [view].
  static Matrix4 _around(Size view, double step) {
    final middle = view.center(Offset.zero);
    return Matrix4.identity()
      ..translateByDouble(middle.dx, middle.dy, 0, 1)
      // Every axis, as the viewer's pinch does: it reads the scale off
      // the largest.
      ..scaleByDouble(step, step, step, 1)
      ..translateByDouble(-middle.dx, -middle.dy, 0, 1);
  }

  /// The largest scale: [ImageFileView.maxScale] times the actual size, a
  /// picture fitted at [fit] being that much smaller.
  static double _maxScale(double fit) => ImageFileView.maxScale / fit;

  /// Shows the picture [by] places from this one in its folder; at either
  /// end the arrow goes no further.
  void _step(int by) {
    final onStep = widget.onStep;
    if (onStep == null) return;
    // Read anew: a screenshot taken since is among them.
    final beside = _beside = picturesBeside(widget.path);
    final at = beside.indexOf(widget.path);
    if (at < 0) return;
    final to = at + by;
    if (to < 0 || to >= beside.length) return;
    onStep(beside[to]);
  }

  /// The view and the fit the picture was last laid out at, for the keys
  /// that zoom it.
  Size? _view;
  double? _fitNow;

  KeyEventResult _key(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    final mode = widget.mode;
    if (mode != null && isQuoteKey(event)) {
      if (event is KeyDownEvent) {
        act(
          Act(
            OwnerAction.tabMarks,
            by: ActBy.key,
            on: !mode.on,
            file: widget.path,
          ),
        );
        mode.toggle();
      }
      return KeyEventResult.handled;
    }
    // In the field of a remark the keys are its own, but those that zoom.
    final written = !_keys.hasPrimaryFocus;
    if (!keyboard.isMetaPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isShiftPressed) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.escape when mode != null && mode.on:
          // One thing a press: held, it goes no further.
          if (event is KeyDownEvent) {
            mode.spot != null ? mode.close() : mode.toggle();
          }
          return KeyEventResult.handled;
        case _ when written:
          return KeyEventResult.ignored;
        case LogicalKeyboardKey.arrowLeft:
          _step(-1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowRight:
          _step(1);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.escape when widget.onClose != null:
          // Not by the press that turned the remarks off, held on.
          if (event is KeyRepeatEvent && mode != null) {
            return KeyEventResult.handled;
          }
          widget.onClose!();
          return KeyEventResult.handled;
      }
    }
    final view = _view;
    final fit = _fitNow;
    if (!primaryHeld(keyboard) ||
        otherHeld(keyboard) ||
        _picture is! _Read ||
        view == null ||
        fit == null) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add:
        _zoomBy(_keyStep, view, fit);
      case LogicalKeyboardKey.minus:
        _zoomBy(1 / _keyStep, view, fit);
      // Actual size: a pixel of the picture a pixel of the screen, around
      // the middle.
      case LogicalKeyboardKey.digit0:
        _zoom.value = _around(view, 1 / fit);
      case LogicalKeyboardKey.digit9:
        _zoom.value = Matrix4.identity();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static const _keyStep = 1.25;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final console = consoleTheme(theme.brightness);
    final picture = _picture;
    final note = switch (picture) {
      _Gone() => words.imageFileGone,
      _Unreadable() => words.imageNotShown,
      _ when _gone => words.markdownFileGone,
      _ => null,
    };
    // The keys are the whole view's: Esc and the arrows work on a file that
    // does not read too.
    return Focus(
      focusNode: _keys,
      autofocus: true,
      onKeyEvent: (_, event) => _key(event),
      child: ColoredBox(
        color: console.background,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (note != null)
              ColoredBox(
                color: scheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Text(
                    note,
                    key: const ValueKey('image-file-note'),
                    style: TextStyle(color: scheme.onSecondaryContainer),
                  ),
                ),
              ),
            Expanded(
              child: switch (picture) {
                _Read() => LayoutBuilder(
                  builder: (context, constraints) =>
                      _shown(picture, constraints.biggest),
                ),
                _ => const SizedBox.shrink(),
              },
            ),
            if (picture case _Read(:final width, :final height))
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: DefaultTextStyle.merge(
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          (keysAreLinux
                              ? words.imageKeysLinux
                              : words.imageKeys),
                          key: const ValueKey('image-file-keys'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (_beside.indexOf(widget.path) case final at
                          when at >= 0 && _beside.length > 1)
                        Text(
                          '${words.imagePlace(at + 1, _beside.length)} · ',
                          key: const ValueKey('image-file-place'),
                        ),
                      ListenableBuilder(
                        listenable: Listenable.merge([_zoom, _fit]),
                        builder: (context, _) => Text(switch (_percent) {
                          final percent? => '${words.imageZoom(percent)} · ',
                          null => '',
                        }, key: const ValueKey('image-file-zoom')),
                      ),
                      Text(
                        '$width × $height',
                        key: const ValueKey('image-file-size'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The picture fitted into [view], at its own size when that fits.
  Widget _shown(_Read picture, Size view) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    // Its own size, a pixel of it a pixel of the screen.
    final own = Size(picture.width / ratio, picture.height / ratio);
    final fit = [
      1.0,
      if (own.width > 0) view.width / own.width,
      if (own.height > 0) view.height / own.height,
    ].reduce((a, b) => a < b ? a : b);
    final shown = own * fit;
    _view = view;
    _fitNow = fit;
    if (_fit.value != fit) {
      // Not in the middle of a layout: the line under it is built already.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fit.value = fit;
      });
    }
    final viewer = GestureDetector(
      onTap: _keys.requestFocus,
      child: InteractiveViewer(
        transformationController: _zoom,
        minScale: ImageFileView.minScale,
        maxScale: _maxScale(fit),
        boundaryMargin: const EdgeInsets.all(double.infinity),
        child: SizedBox.fromSize(
          size: view,
          child: Center(
            child: SizedBox.fromSize(
              size: shown,
              child: _framed(
                picture,
                shown,
                Image.memory(
                  picture.bytes,
                  key: const ValueKey('image-file-picture'),
                  width: shown.width,
                  height: shown.height,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final mode = widget.mode;
    final marks = widget.marks;
    if (mode == null || marks == null) return viewer;
    // Where the picture's corner stands in the view, neither zoomed.
    final corner = (view - shown as Offset) / 2;
    final spot = mode.spot;
    return Stack(
      fit: StackFit.expand,
      children: [
        MouseRegion(
          cursor: mode.on ? SystemMouseCursors.precise : MouseCursor.defer,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              if (mode.on)
                FrameRecognizer: _frames(
                  (at) => _zoom.toScene(at) - corner,
                  shown,
                ),
            },
            child: viewer,
          ),
        ),
        if (spot is PictureSpot && _drawnFrom == null)
          CustomSingleChildLayout(
            delegate: MarkNotePlace(
              () => MatrixUtils.transformRect(
                _zoom.value,
                spot.on(shown).shift(corner),
              ),
              relayout: _zoom,
            ),
            child: MarkNote(
              mode: mode,
              place: marks,
              source: widget.path,
              onAdd: (words) => _add(picture, spot, words),
            ),
          ),
      ],
    );
  }

  /// The picture [child], [shown] points large, on its checkerboard and
  /// under the frames of its remarks.
  Widget _framed(_Read picture, Size shown, Widget child) {
    final ground = PictureCheckerboard(Theme.of(context).brightness);
    final mode = widget.mode;
    final marks = widget.marks;
    if (mode == null || marks == null) {
      return CustomPaint(painter: ground, child: child);
    }
    return ListenableBuilder(
      listenable: marks,
      builder: (context, child) => CustomPaint(
        painter: ground,
        foregroundPainter: PictureMarksPainter(
          marks: _marksOn(picture, shown, marks),
          chosen: () =>
              _drawing.value ??
              switch (mode.spot) {
                final PictureSpot spot => spot.on(shown),
                _ => null,
              },
          scaleOf: () => scale,
          repaint: Listenable.merge([_zoom, _drawing]),
        ),
        child: child,
      ),
      child: child,
    );
  }

  /// The frames of the remarks made on these very bytes of this file: none
  /// on the picture drawn anew since.
  List<({int number, Rect rect})> _marksOn(
    _Read picture,
    Size shown,
    MarkPlace marks,
  ) => [
    for (final marked in marks.marked)
      if (marked.source == widget.path &&
          marked.isOf(widget.path, picture.stamp))
        for (final mark in marked.marks)
          (
            number: mark.number,
            rect: Rect.fromLTRB(
              mark.rect.left * shown.width / picture.width,
              mark.rect.top * shown.height / picture.height,
              mark.rect.right * shown.width / picture.width,
              mark.rect.bottom * shown.height / picture.height,
            ),
          ),
  ];

  /// What draws the frames on the picture [shown] points large; [on] says
  /// where on it a point of the view is.
  GestureRecognizerFactory _frames(Offset Function(Offset at) on, Size shown) {
    Rect? drawn(Offset to) => switch (_drawnFrom) {
      final from? => frameDrawn(from, to, size: shown, scale: scale),
      null => null,
    };
    return GestureRecognizerFactoryWithHandlers<FrameRecognizer>(
      () => FrameRecognizer(debugOwner: this),
      (frames) => frames
        ..onStart = (at) {
          final from = on(at);
          if (widget.mode?.spot == null) _keys.requestFocus();
          if (!(Offset.zero & shown).contains(from) || widget.mode!.adding) {
            return;
          }
          setState(() => _drawnFrom = from);
        }
        ..onMove = (at) {
          _drawing.value = drawn(on(at));
        }
        ..onEnd = (at) {
          final frame = drawn(on(at));
          _letGo();
          if (frame == null) return;
          widget.mode?.choose(
            PictureSpot(
              Rect.fromLTRB(
                frame.left / shown.width,
                frame.top / shown.height,
                frame.right / shown.width,
                frame.bottom / shown.height,
              ),
            ),
          );
        }
        ..onCancel = _letGo,
    );
  }

  void _letGo() {
    if (!mounted) return;
    setState(() => _drawnFrom = null);
    _drawing.value = null;
  }

  /// Puts the remark [words] on [spot] of [picture] where it goes.
  void _add(_Read picture, PictureSpot spot, String words) {
    act(Act(OwnerAction.markAdd, file: widget.path));
    unawaited(
      widget.mode!.add(
        widget.marks!,
        () => MarkRemark(
          source: widget.path,
          bytes: picture.bytes,
          kind: widget.path.split('.').last.toLowerCase(),
          rect: spot.on(
            Size(picture.width.toDouble(), picture.height.toDouble()),
          ),
          words: words,
        ),
        AppLocalizations.of(context)!,
      ),
    );
  }
}

/// The size [bytes] say they are, by their header alone, or null when no
/// codec here takes them.
Future<({int width, int height})?> pictureSizeOf(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return (width: descriptor.width, height: descriptor.height);
  } on Exception {
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// The pictures of the folder [path] stands in, by their whole paths, in
/// Finder's order: by name, a run of digits by its value. Only [path] when
/// the folder cannot be read.
@visibleForTesting
List<String> picturesBeside(String path) {
  final folder = _folderOf(path);
  try {
    final names = [
      for (final entry in Directory(folder).listSync(followLinks: false))
        if (entry is File && consoleLinkIsImage(entry.path))
          entry.path.substring(entry.path.lastIndexOf('/') + 1),
    ]..sort(compareNatural);
    return [
      for (final name in names) folder == '/' ? '/$name' : '$folder/$name',
    ];
  } on FileSystemException {
    return [path];
  }
}

String _folderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash <= 0 ? '/' : path.substring(0, slash);
}

/// The squares under a picture that show what is transparent in it.
class PictureCheckerboard extends CustomPainter {
  const PictureCheckerboard(this.brightness);

  final Brightness brightness;

  static const side = 8.0;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? const Color(0xFF2A2A2A) : const Color(0xFFFFFFFF),
    );
    final square = Paint()
      ..color = dark ? const Color(0xFF3A3A3A) : const Color(0xFFE6E6E6);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (var y = 0.0, row = 0; y < size.height; y += side, row++) {
      for (var x = (row.isOdd ? side : 0.0); x < size.width; x += 2 * side) {
        canvas.drawRect(Rect.fromLTWH(x, y, side, side), square);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PictureCheckerboard old) => old.brightness != brightness;
}
