/// A release of saqlume newer than the one that runs.
typedef NewRelease = ({
  String version,
  Uri page,

  /// Its line over the consoles was put away: the Settings still name it.
  bool dismissed,
});

/// What came of asking GitHub at a press. What it found is in [Updates].
enum UpdateLook {
  answered,

  /// This build has no address to ask.
  nowhere,

  /// GitHub has no release of saqlume.
  noRelease,
  unreachable,
  failed;

  /// Null for a refusal that is not of GitHub's.
  static UpdateLook? ofRefusal(String code) => switch (code) {
    'release_feed_empty' => noRelease,
    'release_feed_unreachable' => unreachable,
    'release_feed_http_status' ||
    'release_response_too_large' ||
    'release_response_invalid' => failed,
    _ => null,
  };
}

/// What the helper knows of new releases (task 520): whether the owner is to
/// be asked about looking for them, and what the last look found.
final class Updates {
  const Updates({
    required this.ask,
    required this.currentVersion,
    this.checkedAt,
    this.newer,
  });

  /// Null when the helper says nothing of them, one older than this window,
  /// and when what it says cannot be read: the window then shows nothing.
  static Updates? tryFromJson(Object? json) {
    if (json case {
      'ask': final bool ask,
      'current_version': final String current,
    }) {
      return Updates(
        ask: ask,
        currentVersion: current,
        checkedAt: switch (json['checked_at']) {
          final String at => DateTime.tryParse(at),
          _ => null,
        },
        newer: _newer(json['newer']),
      );
    }
    return null;
  }

  static NewRelease? _newer(Object? json) {
    if (json case {
      'version': final String version,
      'url': final String url,
      'dismissed': final bool dismissed,
    }) {
      final page = Uri.tryParse(url);
      if (page == null || !page.isScheme('https')) return null;
      return (version: version, page: page, dismissed: dismissed);
    }
    return null;
  }

  final bool ask;
  final String currentVersion;

  /// When GitHub last answered.
  final DateTime? checkedAt;
  final NewRelease? newer;

  Object get _all => (ask, currentVersion, checkedAt, newer);

  @override
  bool operator ==(Object other) => other is Updates && other._all == _all;

  @override
  int get hashCode => _all.hashCode;
}
