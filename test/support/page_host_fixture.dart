import 'dart:convert';
import 'dart:ui' as ui;

import 'package:saqlume/window/page_host.dart';
import 'package:saqlume/window/page_marks_script.dart';

/// The side of the pages as a case sees it, and one page of it, the script
/// of the remarks in it: a stamp asked for shows on the pictures, and the
/// page says what the real script does.
class FakePageHost implements PageHost {
  PageHostEvents? events;

  /// Each script run, with its page's key, as [kindOf] names it.
  final ran = <(String, String)>[];

  /// The pages given the keys.
  final keyed = <String>[];

  /// The last state the page was told of.
  Map<String, Object?>? state;
  String? token;

  /// The page's view, in its points, and a picture's pixels to a point.
  ui.Size view = const ui.Size(800, 600);
  double scale = 2;

  /// Where the chosen element is, as the page says when its stamp goes.
  ui.Rect? element = const ui.Rect.fromLTWH(300, 200, 100, 40);

  /// How many pictures late the page is, its stamp on or off; how many of
  /// them never come out at all.
  int late = 0;
  int lost = 0;

  /// Whether the page hears scripts: one still loading does not.
  var hears = true;
  int shots = 0;

  List<bool>? _stamp;
  final _drawn = <List<bool>?>[];

  /// The pictures the page would give, the last one [late] behind.
  List<bool>? _next() {
    _drawn.add(_stamp);
    final at = _drawn.length - 1 - late;
    return at < 0 ? null : _drawn[at];
  }

  static String kindOf(String script) => switch (script) {
    _ when script.contains('.state({') => 'state',
    _ when script.contains('.stamp(') && script.length < 400 => 'stamp',
    _ when script.contains('.hide(') && script.length < 400 => 'hide',
    _ when script.contains('.show(') && script.length < 400 => 'show',
    _ => 'other',
  };

  List<String> get kinds => [for (final (_, kind) in ran) kind];

  /// The page says [what], with the script's own token unless [token].
  void say(String key, Map<String, Object?> what, {String? token}) =>
      events?.marks(key, jsonEncode({...what, 'token': token ?? this.token}));

  void chosen(
    String key,
    String id, {
    ui.Rect rect = const ui.Rect.fromLTWH(300, 200, 100, 40),
    String? selector = '#save',
    String element = 'button#save',
    String said = 'Save',
    List<double>? part,
    List<String>? pictures,
  }) => say(key, {
    'kind': 'chosen',
    'id': id,
    'selector': selector,
    'trace': null,
    'element': element,
    'said': said,
    'part': ?part,
    'pictures': ?pictures,
    ..._at(rect),
  });

  void place(String key, String id, ui.Rect? rect) =>
      say(key, {'kind': 'place', 'id': id, ..._at(rect)});

  Map<String, Object?> _at(ui.Rect? rect) => {
    'rect': rect == null
        ? null
        : [rect.left, rect.top, rect.width, rect.height],
    'view': [view.width, view.height],
  };

  @override
  void run(String key, String script) {
    final kind = kindOf(script);
    ran.add((key, kind));
    if (!hears) return;
    final quoted = RegExp(r'"([0-9a-f]+)"').firstMatch(script)?.group(1);
    switch (kind) {
      case 'state':
        final end = script.lastIndexOf('.state(') + '.state('.length;
        state = jsonDecode(
          script.substring(end, script.lastIndexOf(')')),
        ) as Map<String, Object?>;
        token = RegExp(r'\)\("([0-9a-f]+)", "#').firstMatch(script)!.group(1);
      case 'stamp':
        _stamp = [
          for (final one in RegExp(
            'true|false|[01](?=[,\\]])',
          ).allMatches(script.substring(script.indexOf('['))))
            one.group(0) == 'true' || one.group(0) == '1',
        ];
        assert(_stamp!.length == pageStampSquares, script);
        say(key, {'kind': 'stamped', 'id': quoted});
      case 'hide':
        _stamp = null;
        say(key, {'kind': 'hidden', 'id': quoted, ..._at(element)});
      case 'show':
        _drawn.clear();
    }
  }

  /// The page: white, a stamp in its corner when one is on, the element
  /// blue, green around it where the frame would be.
  @override
  Future<ui.Image?> shoot(String key) async {
    shots++;
    if (shots <= lost) return null;
    final stamp = _next();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..scale(scale)
      ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
    if (element case final element?) {
      canvas.drawRect(element, ui.Paint()..color = const ui.Color(0xFF0000FF));
    }
    for (final (index, white) in (stamp ?? const <bool>[]).indexed) {
      canvas.drawRect(
        ui.Rect.fromLTWH(
          index * pageStampSquare,
          0,
          pageStampSquare,
          pageStampSquare,
        ),
        ui.Paint()
          ..isAntiAlias = false
          ..color = ui.Color(white ? 0xFFFFFFFF : 0xFF000000),
      );
    }
    return recorder.endRecording().toImage(
      (view.width * scale).round(),
      (view.height * scale).round(),
    );
  }

  @override
  void takeKeys(String key) => keyed.add(key);

  @override
  void listen(PageHostEvents events) => this.events = events;

  @override
  void keep(List<String> keys) {}

  @override
  void reload(List<String> keys) {}

  @override
  void go(String key, String at) {}

  @override
  void stop() => events = null;
}
