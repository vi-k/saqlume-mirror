import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:flutter/services.dart';

/// What the runner does with the desktop's notification server,
/// `org.freedesktop.Notifications` (task 112, design §1): a double in the
/// tests.
abstract interface class BannerServer {
  /// Shows a banner, in place of the one numbered [replaces] when it is not
  /// 0, and answers the server's number of it. [actions] are the buttons'
  /// ids and titles in turn; a press on the banner itself is the action
  /// `default`, which the runner adds. One that [stays] is not taken off the
  /// screen by the time.
  Future<int> notify({
    required int replaces,
    required String title,
    required String body,
    required List<String> actions,
    required bool quiet,
    required bool stays,
  });

  /// Takes the banner numbered [number] away.
  Future<void> close(int number);

  /// The bus name of the server now, which changes when plasmashell starts
  /// again; null with no server.
  Future<String?> owner();
}

/// The runner's server: `notify`, `closeNotification` and
/// `notificationServer` over the native control channel.
class RunnerBannerServer implements BannerServer {
  const RunnerBannerServer();

  /// `NativeControl.channelName`, which imports this file.
  static const _channel = MethodChannel('com.saqlume/native_control');

  @override
  Future<int> notify({
    required int replaces,
    required String title,
    required String body,
    required List<String> actions,
    required bool quiet,
    required bool stays,
  }) async {
    final number = await _channel.invokeMethod<int>('notify', {
      'replaces': replaces,
      'title': title,
      'body': markupOf(body),
      'actions': actions,
      'quiet': quiet,
      'stays': stays,
    });
    if (number == null || number <= 0) {
      throw PlatformException(code: 'notify_failed');
    }
    return number;
  }

  /// [body] as the server is to read it: a banner's body is markup, and
  /// Plasma drops a tag it does not know, so a session's `List<String>` came
  /// out as `List`. The title is plain text.
  @visibleForTesting
  static String markupOf(String body) => body
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  @override
  Future<void> close(int number) =>
      _channel.invokeMethod<void>('closeNotification', {'id': number});

  @override
  Future<String?> owner() =>
      _channel.invokeMethod<String>('notificationServer');
}

/// One banner the window showed: the server's number of it and where a
/// press on it goes, as `postNotification` names it on the Mac.
@immutable
class LinuxBanner {
  const LinuxBanner({
    required this.number,
    required this.title,
    required this.body,
    this.tty,
    this.job,
    this.session,
    this.section,
    this.anchor,
    this.item,
    this.consent,
    this.buttons = const [],
  });

  final int number;
  final String title;
  final String body;
  final String? tty;
  final String? job;
  final String? session;
  final String? section;
  final String? anchor;
  final String? item;

  /// The request a press leads to, as `openConsentSession` takes it: the
  /// banner of [LinuxConsentBanner].
  final String? consent;
  final List<({String id, String title})> buttons;

  LinuxBanner numbered(int number) => LinuxBanner(
    number: number,
    title: title,
    body: body,
    tty: tty,
    job: job,
    session: session,
    section: section,
    anchor: anchor,
    item: item,
    consent: consent,
    buttons: buttons,
  );

  List<String> get actions => [
    for (final (:id, :title) in buttons) ...[id, title],
  ];

  Map<String, Object?> toJson() => {
    'number': number,
    'title': title,
    'body': body,
    'tty': ?tty,
    'job': ?job,
    'session': ?session,
    'section': ?section,
    'anchor': ?anchor,
    'item': ?item,
    'consent': ?consent,
    if (buttons.isNotEmpty)
      'buttons': [
        for (final (:id, :title) in buttons) {'id': id, 'title': title},
      ],
  };

  /// One read back from the file, or null for one of another shape.
  static LinuxBanner? fromJson(Object? json) {
    if (json
        case {
          'number': final int number,
          'title': final String title,
          'body': final String body,
        }
        when number > 0) {
      String? text(String key) => switch (json[key]) {
        final String value => value,
        _ => null,
      };
      return LinuxBanner(
        number: number,
        title: title,
        body: body,
        tty: text('tty'),
        job: text('job'),
        session: text('session'),
        section: text('section'),
        anchor: text('anchor'),
        item: text('item'),
        consent: text('consent'),
        buttons: [
          if (json['buttons'] case final List<Object?> buttons)
            for (final button in buttons)
              if (button case {
                'id': final String id,
                'title': final String title,
              })
                (id: id, title: title),
        ],
      );
    }
    return null;
  }
}

/// What a press on a banner asks of the window: the button [button] of the
/// banner [id], or, with no button, the places to try in turn, as
/// `BannerDestination.open` tries them on the Mac — each a call of the
/// host's, its method and arguments; a call that answers false passes on to
/// the next. The overview comes last.
typedef BannerPress = ({
  String id,
  String? button,
  List<(String, Map<String, Object?>)> places,
});

/// The window's banners in Plasma's notification centre (task 112, design
/// §1): what `postNotification`, `withdrawNotification` and
/// `deliveredNotifications` do on the Mac, over [server].
///
/// The server knows its banners by number and tells no list of them, so the
/// window keeps «its id → the number and where a press goes» here and in
/// [file], `banners.json` beside the window's journal: a window started
/// again knows what the one before it showed. Plasma takes no press on a
/// banner whose program is gone and shows no buttons on it; one shown again
/// under its number by a live program is pressed again. So [start] shows
/// each of them again, quietly, unless the server is another one — then its
/// numbers belong to nobody, and the window forgets them.
class LinuxBanners {
  LinuxBanners({required this.server, required this.file});

  final BannerServer server;
  final File file;

  final Map<String, LinuxBanner> _banners = {};
  String? _owner;
  Future<void> _writing = Future.value();

  /// The ids of the banners the window showed and the centre still holds,
  /// as far as the window knows.
  Future<List<String>> delivered() async {
    await start();
    return _banners.keys.toList();
  }

  /// Reads [file] and shows its banners again, quietly. A server that
  /// changed, or one that does not answer, leaves the window with none.
  /// Once a launch: the calls below wait for it, so that a banner shown
  /// again does not land on one posted meanwhile.
  Future<void> start() => _started ??= _start();

  Future<void>? _started;

  Future<void> _start() async {
    final kept = _read();
    _owner = await server.owner().catchError((Object _) => null);
    if (_owner == null || kept.server != _owner) {
      unawaited(_save());
      return;
    }
    for (final MapEntry(key: id, value: banner) in kept.banners.entries) {
      try {
        if (banner.consent != null) {
          // The window that asked is gone, and the request may be too: what
          // still waits this window shows itself.
          await server.close(banner.number);
          continue;
        }
        final number = await server.notify(
          replaces: banner.number,
          title: banner.title,
          body: banner.body,
          actions: banner.actions,
          quiet: true,
          stays: false,
        );
        _banners[id] = banner.numbered(number);
      } on Object catch (_) {
        // A banner not shown again is not the window's any more.
      }
    }
    unawaited(_save());
  }

  /// Shows a banner under [id], in place of the one shown under it before.
  Future<void> post({
    required String id,
    required String title,
    required String body,
    String? tty,
    String? job,
    String? session,
    String? section,
    String? anchor,
    String? item,
    String? consent,
    bool quiet = false,
    List<({String id, String title})> buttons = const [],
  }) async {
    await start();
    await _sameServer();
    final banner = LinuxBanner(
      number: _banners[id]?.number ?? 0,
      title: title,
      body: body,
      tty: tty,
      job: job,
      session: session,
      section: section,
      anchor: anchor,
      item: item,
      consent: consent,
      buttons: buttons,
    );
    final number = await server.notify(
      replaces: banner.number,
      title: title,
      body: body,
      actions: banner.actions,
      quiet: quiet,
      stays: consent != null,
    );
    _banners[id] = banner.numbered(number);
    unawaited(_save());
  }

  /// Whether the centre still holds the banner shown under [id], as far as
  /// the window knows.
  bool holds(String id) => _banners.containsKey(id);

  /// Takes the banner shown under [id] away; nothing for one never shown.
  Future<void> withdraw(String id) async {
    await start();
    await _sameServer();
    final banner = _banners.remove(id);
    if (banner == null) return;
    unawaited(_save());
    await server.close(banner.number);
  }

  /// Forgets every number when the server is not the one that gave them:
  /// Plasma's shell restarted under a living window (the codex review of
  /// task 112, round 1). The new server hands those numbers to other
  /// programs, and it closes and replaces a banner by its number for anyone,
  /// so a number kept would take away or overwrite another program's banner.
  Future<void> _sameServer() async {
    final owner = await server.owner().catchError((Object _) => null);
    if (owner == _owner) return;
    _owner = owner;
    if (_banners.isEmpty) return;
    _banners.clear();
    unawaited(_save());
  }

  /// The server closed the banner numbered [number]: the owner pressed it or
  /// cleared it, or it was taken away. The server says this of numbers that
  /// are not the window's too.
  void closed(int number) {
    final id = _idOf(number);
    if (id == null) return;
    _banners.remove(id);
    unawaited(_save());
  }

  /// What a press on the banner numbered [number] asks, [action] the
  /// server's name of it: `default` for the banner itself, else a button's
  /// id. Null for a number that is not the window's.
  BannerPress? pressed(int number, String action) {
    final id = _idOf(number);
    final banner = id == null ? null : _banners[id];
    if (id == null || banner == null) return null;
    if (action != 'default') {
      return (id: id, button: action, places: const []);
    }
    return (
      id: id,
      button: null,
      places: [
        if (banner.tty case final tty?) ('showConsole', {'tty': tty}),
        if (banner.job case final job?) ('openConsole', {'job': job}),
        if (banner.session case final session?)
          ('openSession', {'session': session}),
        if (banner.item case final item?) ('openItem', {'item': item}),
        if (banner.consent case final request?)
          ('openConsentSession', {'sessionId': request}),
        if (banner.section case final section?)
          ('openSection', {'section': section, 'anchor': ?banner.anchor}),
        ('openSection', {'section': 'overview'}),
      ],
    );
  }

  String? _idOf(int number) {
    for (final MapEntry(key: id, value: banner) in _banners.entries) {
      if (banner.number == number) return id;
    }
    return null;
  }

  ({String? server, Map<String, LinuxBanner> banners}) _read() {
    try {
      final json = jsonDecode(file.readAsStringSync());
      if (json case {'banners': final Map<String, Object?> banners}) {
        return (
          server: switch (json['server']) {
            final String server => server,
            _ => null,
          },
          banners: {
            for (final MapEntry(:key, :value) in banners.entries)
              key: ?LinuxBanner.fromJson(value),
          },
        );
      }
    } on Object catch (_) {
      // No file, or one of another shape: no banners.
    }
    return (server: null, banners: const {});
  }

  /// Ends once every write asked for so far is on the disk, or lost. The
  /// calls above do not wait for their writes: a banner is the centre's
  /// once the server answered, and the file only says so to the next
  /// launch.
  Future<void> get written => _writing;

  /// Writes the whole map beside [file] and renames it into place, one
  /// write after another. A write the disk refused is lost: the banners are
  /// then not shown again after a restart, and nothing else.
  Future<void> _save() => _writing = _writing
      .then((_) async {
        final text = jsonEncode({
          'server': ?_owner,
          'banners': {
            for (final MapEntry(:key, :value) in _banners.entries)
              key: value.toJson(),
          },
        });
        await file.parent.create(recursive: true);
        final next = File('${file.path}.next');
        await next.writeAsString(text, flush: true);
        await next.rename(file.path);
      })
      .catchError((Object _) {});
}
