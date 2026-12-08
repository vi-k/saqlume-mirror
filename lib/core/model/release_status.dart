import '../ipc/protocol_codec.dart';

/// What an update check found, or why it found nothing.
///
/// Four shapes rather than one with four optional fields. The helper fills the
/// versions and the link together or not at all
/// (`GitHubReleaseChecker.check`), and the flat shape made the panel say so
/// with `?? ''` — which is how «saqlume  is the latest release» could reach the
/// owner with a hole where the version belongs.
sealed class ReleaseStatus {
  const ReleaseStatus();

  factory ReleaseStatus.fromJson(Map<String, Object?> json) =>
      switch (requiredString(json, 'state')) {
        'disabled' => const ReleaseChecksOff(),
        'unavailable' => const ReleaseFeedMissing(),
        // A version is not optional here, and a state that arrives without one
        // is refused rather than shown as a gap: there is nothing to say, and
        // saying it with empty brackets is worse than the error path.
        'current' => ReleaseCurrent(
          version: requiredString(json, 'current_version'),
        ),
        'newer' => ReleaseNewer(
          latestVersion: requiredString(json, 'latest_version'),
          currentVersion: requiredString(json, 'current_version'),
          releaseUrl: optionalString(json, 'release_url'),
        ),
        _ => throw invalidProtocolMessage(),
      };
}

/// The owner turned checking off.
final class ReleaseChecksOff extends ReleaseStatus {
  const ReleaseChecksOff();
}

/// This build names no release feed, so there is nothing to ask.
final class ReleaseFeedMissing extends ReleaseStatus {
  const ReleaseFeedMissing();
}

final class ReleaseCurrent extends ReleaseStatus {
  const ReleaseCurrent({required this.version});

  final String version;
}

final class ReleaseNewer extends ReleaseStatus {
  const ReleaseNewer({
    required this.latestVersion,
    required this.currentVersion,
    this.releaseUrl,
  });

  final String latestVersion;
  final String currentVersion;

  /// Where the newer release lives. Nothing reads it yet; it belongs to the one
  /// state where it means something, so a button that opens the release page
  /// has it waiting rather than a round trip to add.
  final String? releaseUrl;
}
