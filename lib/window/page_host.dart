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
  void stop() => _channel.setMethodCallHandler(null);
}
