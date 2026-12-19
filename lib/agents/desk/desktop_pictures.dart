import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../../core/native/native_control.dart';
import 'agent_desk.dart';
import 'capture_book.dart';
import 'screen_capture.dart';

/// Linux's pictures for the agents (task 112, design §3): the window drawn
/// from the boundary at [window] around the whole app, dialogs and menus
/// over it included, and KDE's dialog through the runner.
final class LinuxDesktopPictures implements DesktopPictures {
  LinuxDesktopPictures({
    required this.window,
    required this.onAsking,
    required this.onAsked,
    this.native = const NativeControl(),
  });

  final GlobalKey window;
  final NativeControl native;

  /// The quiet banner of [asking], and its taking back.
  final void Function(CaptureCaller caller, CaptureSubject subject) onAsking;
  final void Function(CaptureCaller caller) onAsked;

  @override
  Future<Uint8List> ownWindow(int scale) async {
    final boundary = window.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary ||
        !boundary.attached ||
        !boundary.hasSize ||
        boundary.size.isEmpty) {
      throw const CaptureFailure('the window is not drawn');
    }
    final ui.Image image;
    try {
      image = await boundary.toImage(pixelRatio: scale.toDouble());
    } on Object catch (error) {
      throw CaptureFailure('the window could not be drawn: $error');
    }
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const CaptureFailure('no PNG of the window');
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  @override
  Future<String?> pick() async {
    final answer = await native.screenshot();
    return switch (answer) {
      (result: 'taken', uri: final uri?, reason: _) => Uri.parse(
        uri,
      ).toFilePath(),
      (result: 'cancelled', uri: _, reason: _) => null,
      (result: _, uri: _, :final reason) => throw CaptureFailure(
        'the portal: ${reason ?? 'no picture'}',
      ),
    };
  }

  @override
  Future<void> cancel() => native.cancelScreenshot();

  @override
  Future<Uint8List> read(String path, int scale) async {
    final file = File(path);
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (error) {
      throw CaptureFailure('the picture could not be read: ${error.message}');
    } finally {
      unawaited(file.delete().then<void>((_) {}, onError: (Object _) {}));
    }
    final ratio = ui.PlatformDispatcher.instance.views.first.devicePixelRatio;
    if (scale != 1 || ratio <= 1) return bytes;
    return shrink(bytes, ratio);
  }

  /// [bytes] made [ratio] times smaller: the screen's real pixels down to
  /// its points.
  static Future<Uint8List> shrink(Uint8List bytes, double ratio) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final codec = await descriptor.instantiateCodec(
      targetWidth: (descriptor.width / ratio).round(),
      targetHeight: (descriptor.height / ratio).round(),
    );
    final frame = await codec.getNextFrame();
    try {
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const CaptureFailure('no smaller picture');
      return data.buffer.asUint8List();
    } finally {
      frame.image.dispose();
      codec.dispose();
      descriptor.dispose();
      buffer.dispose();
    }
  }

  @override
  void asking(CaptureCaller caller, CaptureSubject subject) =>
      onAsking(caller, subject);

  @override
  void asked(CaptureCaller caller) => onAsked(caller);
}
