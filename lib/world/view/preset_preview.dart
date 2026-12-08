import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../sim/preset.dart';
import '../sim/start_conditions.dart';
import '../sim/world.dart';
import '../sim/world_land.dart';
import 'world_painter.dart';

/// The seed every preset's picture in the start form is grown from, so the
/// same preset always shows the same land.
const presetPreviewSeed = 1;
const presetPreviewWidth = 160.0;
const presetPreviewHeight = 100.0;
const presetPreviewRadius = 8.0;

/// The bounded, application-lifetime cache shared by creation forms.
final presetPreviews = PresetPreviews();

/// The fifteen preset worlds, grown away from the UI isolate and retained
/// across form openings. These worlds must never be stepped or edited.
/// The most recently requested image set is retained between form openings.
final class PresetPreviews {
  PresetPreviews({
    Future<Map<Preset, World>> Function()? grow,
    Future<ui.Image> Function(World, double)? rasterize,
  }) : _grow = grow ?? _growApart,
       _rasterize = rasterize ?? _paintImage;

  final Future<ui.Image> Function(World, double) _rasterize;
  final _imageSets = <_PresetImages>{};
  _PresetImages? _recentImages;
  bool _disposed = false;

  /// Borrows images at this screen scale. Each call needs one [PresetImages.release].
  PresetImages acquireImages(double pixelRatio) {
    if (_disposed) throw StateError('PresetPreviews used after dispose');
    if (!pixelRatio.isFinite || pixelRatio <= 0) {
      throw ArgumentError.value(pixelRatio, 'pixelRatio');
    }
    final previous = _recentImages;
    final images =
        _imageSets.where((s) => s.pixelRatio == pixelRatio).firstOrNull ??
        _PresetImages(this, pixelRatio);
    _imageSets.add(images);
    _recentImages = images;
    images._owners++;
    if (previous != null && previous != images) _release(previous);
    return images;
  }

  void _release(_PresetImages images) {
    if (_disposed || (images != _recentImages && images._owners == 0)) {
      images.dispose();
      _imageSets.remove(images);
    }
  }

  /// Called by the owner of a non-shared cache after its forms have closed.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final images in _imageSets) {
      images.dispose();
    }
    _imageSets.clear();
    _recentImages = null;
    _worlds = null;
  }

  final Future<Map<Preset, World>> Function() _grow;
  Map<Preset, World>? _worlds;
  Future<void>? _pending;

  bool get isReady => _worlds != null;

  /// The prepared world, or null while preparation has not finished.
  World? worldOf(Preset preset) => _worlds?[preset];

  /// Shares an in-flight request. A failed attempt can be retried; a
  /// completed one is retained even when every form has been closed.
  Future<void> prepare() {
    if (_disposed) throw StateError('PresetPreviews used after dispose');
    if (isReady) return Future.value();
    return _pending ??= _prepare();
  }

  Future<void> _prepare() async {
    try {
      // Future.sync also defers a synchronous failure until _pending is set.
      final worlds = await Future.sync(_grow);
      if (!_disposed) _worlds = Map.unmodifiable(worlds);
    } finally {
      _pending = null;
    }
  }

  static Future<ui.Image> _paintImage(World world, double pixelRatio) async {
    final width = (presetPreviewWidth * pixelRatio).ceil();
    final height = (presetPreviewHeight * pixelRatio).ceil();
    final land = WorldPicture();
    final recorder = ui.PictureRecorder();
    ui.Picture? drawing;
    try {
      final canvas = ui.Canvas(recorder)
        ..scale(width / presetPreviewWidth, height / presetPreviewHeight)
        ..clipRRect(
          ui.RRect.fromRectAndRadius(
            const ui.Rect.fromLTWH(
              0,
              0,
              presetPreviewWidth,
              presetPreviewHeight,
            ),
            const ui.Radius.circular(presetPreviewRadius),
          ),
        );
      WorldPainter(
        world: world,
        brightness: ui.Brightness.light,
        picture: land,
      ).paint(canvas, const ui.Size(presetPreviewWidth, presetPreviewHeight));
      drawing = recorder.endRecording();
      return await drawing.toImage(width, height);
    } finally {
      if (recorder.isRecording) recorder.endRecording().dispose();
      drawing?.dispose();
      land.dispose();
    }
  }

  static Future<Map<Preset, World>> _growApart() => Isolate.run(_growAll);

  static Map<Preset, World> _growAll() => {
    for (final preset in Preset.values) preset: _growOne(preset),
  };

  static World _growOne(Preset preset) {
    final world = World.create(
      StartConditions.of(preset),
      presetPreviewSeed,
      size: WorldLand.baseSize,
    );
    while (world.phase != WorldPhase.life) {
      world.step();
    }
    return world;
  }
}

/// A borrowed set of static previews. The cache owns the images; consumers
/// can pass them to RawImage, whose render object owns its own image handle.
/// Release once for each acquireImages call, after removing the listener.
abstract interface class PresetImages implements Listenable {
  double get pixelRatio;
  bool get isReady;
  ui.Image? imageOf(Preset preset);
  Future<void> prepare();
  void release();
}

final class _PresetImages extends ChangeNotifier implements PresetImages {
  _PresetImages(this._source, this.pixelRatio);

  final PresetPreviews _source;
  @override
  final double pixelRatio;
  final _images = <Preset, ui.Image>{};
  Future<void>? _pending;
  int _owners = 0;
  bool _closed = false;

  @override
  bool get isReady => _images.length == Preset.values.length;

  @override
  ui.Image? imageOf(Preset preset) => _images[preset];

  @override
  Future<void> prepare() {
    if (_closed || isReady) return Future.value();
    return _pending ??= _prepare();
  }

  Future<void> _prepare() async {
    try {
      await _source.prepare();
      for (final preset in Preset.values) {
        if (_closed) return;
        if (_images.containsKey(preset)) continue;
        // A visible form gets a frame between cards. Without a form, yield
        // to other work while finishing the cache for its next opening.
        if (hasListeners) {
          await SchedulerBinding.instance.endOfFrame;
        } else {
          await Future<void>.delayed(Duration.zero);
        }
        if (_closed) return;
        final image = await _source._rasterize(
          _source.worldOf(preset)!,
          pixelRatio,
        );
        if (_closed) {
          image.dispose();
          return;
        }
        _images[preset] = image;
        notifyListeners();
      }
    } finally {
      _pending = null;
    }
  }

  @override
  void release() {
    assert(_owners > 0, 'More releases than acquisitions');
    _owners--;
    _source._release(this);
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    super.dispose();
  }
}
