import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

/// What the window hears from the side that holds the pages of its html
/// tabs ([PageHost.listen]).
typedef PageHostEvents = ({
  /// An address a page went to away from itself, by a link, a form or a
  /// script, for the window to open as a Ctrl-click would.
  void Function(String address) open,

  /// A press of a mouse button in a page, at its point in the window: on the
  /// Mac, where Flutter never hears one.
  void Function(Offset position) press,

  /// Where the page of [key] is read: its scroll in points and its place
  /// in its address, `?…#…` (`isPagePlace`).
  void Function(String key, int at, String? anchor) place,

  /// What the script of the remarks said in the page of [key], a line of it
  /// (`PageMarksSaid`, task 647).
  void Function(String key, String line) marks,
});

/// The side that holds the pages of the window's html tabs, by their tab's
/// key (`htmlTabKey`): the Mac's `WKWebView`s behind the channel
/// `saqlume/html-pages` ([ChannelPageHost]), or Linux's program of pages,
/// saqlume-page, in a nested compositor (`LinuxPages`, task 410). `HtmlPages`
/// talks to it alike on both.
abstract interface class PageHost {
  /// Starts hearing the pages; [stop] ends it.
  void listen(PageHostEvents events);

  /// The pages of these tabs stay; the others go.
  void keep(List<String> keys);

  /// Loads the pages of [keys] anew, their files written.
  void reload(List<String> keys);

  /// The page of [key] goes to [at], a place in its own file, `?…#…`
  /// (`isPagePlace`), as a link inside it would take it there: a section
  /// without a load, other parameters with one (task 406). A page not
  /// made yet opens where its arguments say.
  void go(String key, String at);

  /// Runs [script] in the page of [key], in a world apart from the page's own
  /// scripts; a page not made yet runs nothing.
  void run(String key, String script);

  /// What the page of [key] shows now, the whole of its view, in the pixels
  /// of the screen; null where no picture of it came out, or it is not
  /// shown. The caller disposes it.
  Future<ui.Image?> shoot(String key);

  /// The page of [key], shown, takes the keys from Flutter.
  void takeKeys(String key);

  /// Stops hearing the pages.
  void stop();
}

/// The Mac's pages, behind `macos/Runner/HtmlPage.swift`.
class ChannelPageHost implements PageHost {
  const ChannelPageHost([this._channel = const MethodChannel(channelName)]);

  static const channelName = 'saqlume/html-pages';

  final MethodChannel _channel;

  @override
  void listen(PageHostEvents events) {
    _channel.setMethodCallHandler((call) async {
      switch (call) {
        case MethodCall(method: 'open', arguments: final String address):
          events.open(address);
        case MethodCall(
          method: 'press',
          arguments: {'x': final num x, 'y': final num y},
        ):
          events.press(Offset(x.toDouble(), y.toDouble()));
        case MethodCall(
          method: 'place',
          arguments: {'key': final String key, 'place': final int at},
        ):
          events.place(key, at, switch ((call.arguments as Map)['anchor']) {
            final String anchor => anchor,
            _ => null,
          });
        case MethodCall(
          method: 'marks',
          arguments: {'key': final String key, 'said': final String line},
        ):
          events.marks(key, line);
      }
      return null;
    });
  }

  // Nothing to answer: a window without the native side (a case) has no
  // pages to let go.
  @override
  void keep(List<String> keys) =>
      _channel.invokeMethod<void>('keep', keys).ignore();

  @override
  void reload(List<String> keys) =>
      _channel.invokeMethod<void>('reload', keys).ignore();

  @override
  void go(String key, String at) =>
      _channel.invokeMethod<void>('go', {'key': key, 'at': at}).ignore();

  @override
  void run(String key, String script) => _channel.invokeMethod<void>('run', {
    'key': key,
    'script': script,
  }).ignore();

  @override
  Future<ui.Image?> shoot(String key) async {
    final Object? shot;
    try {
      shot = await _channel.invokeMethod<Object?>('shoot', {'key': key});
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
    if (shot
        case {
          'width': final int width,
          'height': final int height,
          'pixels': final Uint8List pixels,
        }
        when width > 0 && height > 0 && pixels.length == width * height * 4) {
      final image = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        pixels,
        width,
        height,
        ui.PixelFormat.rgba8888,
        image.complete,
      );
      return image.future;
    }
    return null;
  }

  @override
  void takeKeys(String key) =>
      _channel.invokeMethod<void>('takeKeys', key).ignore();

  @override
  void stop() => _channel.setMethodCallHandler(null);
}
