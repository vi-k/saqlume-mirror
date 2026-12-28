import 'dart:async';

import '../native/native_control.dart' show ConsentPanelText;
import 'linux_banners.dart';

/// The consent plaque while the window is out of sight, on Linux: a banner in
/// Plasma's centre that stays until the request is answered, where the Mac
/// has its panel in a corner of the screen (task 573). A press on it opens the
/// window, and the owner answers on the plaque there: «Уведомление, ответ
/// в окне» (the owner, 2026-12-28). It has no buttons, for it comes up under
/// the pointer unasked, and a press meant for something else would allow.
class LinuxConsentBanner {
  LinuxConsentBanner(
    this._banners, {
    this.retryAfter = const Duration(seconds: 10),
  });

  final LinuxBanners _banners;

  /// How long after the server refused a banner it is asked again, while the
  /// request waits out of sight: the window tells an unchanged request once.
  final Duration retryAfter;
  Timer? _retry;

  /// The one id the banner goes by: the next request takes its place.
  static const id = 'consent';

  ConsentPanelText? _asked;
  var _inSight = true;

  /// What the banner said last, since the window was last in sight.
  ConsentPanelText? _shown;

  /// The request the banner last came up with a sound for, while it waits: a
  /// session's next picture goes by the same key and sounds again.
  String? _sounded;

  Future<void> _work = Future.value();

  /// Ends once the banner says what it was last told to.
  Future<void> get settled => _work;

  /// The plaque as the window draws it now; null when nothing is asked.
  void tell(ConsentPanelText? plaque) {
    _asked = plaque;
    if (plaque?.sessionId != _sounded) _sounded = null;
    _follow();
  }

  /// Whether the window is in the owner's sight.
  set inSight(bool inSight) {
    if (inSight == _inSight) return;
    _inSight = inSight;
    _follow();
  }

  /// One step after another: a banner whose number the server has not said
  /// yet cannot be taken away.
  void _follow() {
    _retry?.cancel();
    _retry = null;
    _work = _work.then((_) => _settle()).catchError((Object _) {
      // The server refused, or there is none now.
      _shown = null;
      _retry?.cancel();
      _retry = Timer(retryAfter, _follow);
    });
  }

  Future<void> _settle() async {
    final wanted = _inSight ? null : _asked;
    final shown = _shown;
    if (wanted == null) {
      _shown = null;
      // One the server would not replace is still up, though [_shown] is not.
      if (_banners.holds(id)) await _banners.withdraw(id);
      return;
    }
    if (wanted == shown) return;
    // The owner closed it: the same request does not come up again because
    // another one joined the line behind it.
    if (shown?.sessionId == wanted.sessionId && !_banners.holds(id)) return;
    await _banners.post(
      id: id,
      title: wanted.title,
      body: [
        wanted.command,
        wanted.reason,
        ?wanted.alsoAsked,
        ?wanted.waiting,
      ].where((line) => line.isNotEmpty).join('\n'),
      consent: wanted.sessionId,
      quiet: _sounded == wanted.sessionId,
    );
    _shown = wanted;
    if (_asked?.sessionId == wanted.sessionId) _sounded = wanted.sessionId;
  }
}
