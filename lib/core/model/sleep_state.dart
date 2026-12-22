/// Why the lid is not being held, when it is not.
enum LidRefusal {
  /// The owner never asked for it.
  notEnabled,

  /// Nothing to hold the Mac awake for.
  noAgents,

  /// The Mac is too hot to be kept awake with its lid shut.
  thermal,

  /// The battery is too low to spend on it.
  battery,

  /// The closed lid has been held for as long as the owner allowed.
  timeLimit,

  /// The kernel would not allow it on this Mac.
  unsupported,
}

/// How firmly the closed lid is held, when it is.
///
/// The kernel bit Saqlume sets by itself is fragile by nature: powerd writes zero
/// over it whenever its clamshell decision changes, and the kernel latches
/// clamshell sleep in the same millisecond. The machine-wide sleep-disable flag
/// survives that, and needs a one-time privileged grant the owner installs by
/// hand. The difference is the difference between a promise kept and a promise
/// broken seventy seconds after the charger goes in.
enum LidHoldFirmness {
  /// The sleep-disable flag stands: the wipe cannot end this hold.
  firm,

  /// Held by the kernel bit alone, because this machine has no grant.
  fragileNoGrant,

  /// Held by the kernel bit alone, because the granted command would not work.
  fragileFailed,
}

/// What saqlume is actually doing about sleep, as opposed to what the owner
/// asked for.
///
/// A sibling of the settings rather than part of them, for the same reason the
/// Telegram channel is: settings are what he sets and travel back to the helper
/// whole, and these are facts he does not set. The tile used to read the mode
/// out of the settings, which answers what he wanted rather than what he is
/// getting — and a lid hold nobody can see is exactly the case where the Mac
/// quietly warms up in a bag.
class SleepState {
  const SleepState({
    this.isPreventingSystemSleep = false,
    this.isHoldingLid = false,
    this.lidRefusal = LidRefusal.notEnabled,
    this.lidHoldFirmness,
    this.releasePending = false,
    this.lastError,
    this.lidPresent,
    this.lidReleaseSleeps,
  });

  final bool isPreventingSystemSleep;
  final bool isHoldingLid;

  /// Why the lid is not held. `null` when it is, and also when a later helper
  /// names a reason this build has never heard of — an unknown word is not a
  /// reason to fail to draw.
  final LidRefusal? lidRefusal;

  /// How firmly it is held. `null` when it is not held at all, and also when a
  /// later helper names a firmness this build has never heard of — the same rule
  /// as the refusal above.
  final LidHoldFirmness? lidHoldFirmness;

  /// Whether a release is waiting out the debounce. The agents have run out and
  /// the hold has not come down yet.
  final bool releasePending;

  /// The last failure, in the helper's own words. English, and shown as it is:
  /// it names a system call rather than anything the owner chose.
  final String? lastError;

  /// Whether this machine has a lid there is a hold for (Linux, task 113):
  /// a lid UPower watches and Plasma's power management to act on it.
  /// `null` from a Mac's helper, which does not say, and from an older one.
  final bool? lidPresent;

  /// Whether the last release under a shut lid put the machine to sleep
  /// (Linux, task 113); `null` with none, and from a Mac's helper.
  final bool? lidReleaseSleeps;

  /// An absent key reads as a helper that predates the lid, and one of those
  /// holds nothing.
  factory SleepState.fromJson(Map<String, Object?> json) => SleepState(
    isPreventingSystemSleep: json['is_preventing_system_sleep'] == true,
    isHoldingLid: json['is_holding_lid'] == true,
    lidRefusal: _refusal(json['lid_refusal']),
    lidHoldFirmness: _firmness(json['lid_hold_firmness']),
    releasePending: json['release_pending'] == true,
    lastError: switch (json['last_error']) {
      final String value when value.isNotEmpty => value,
      _ => null,
    },
    lidPresent: json['lid_present'] as bool?,
    lidReleaseSleeps: json['lid_release_sleeps'] as bool?,
  );

  static LidRefusal? _refusal(Object? value) => switch (value) {
    'not_enabled' => LidRefusal.notEnabled,
    'no_agents' => LidRefusal.noAgents,
    'thermal' => LidRefusal.thermal,
    'battery' => LidRefusal.battery,
    'time_limit' => LidRefusal.timeLimit,
    'unsupported' => LidRefusal.unsupported,
    _ => null,
  };

  static LidHoldFirmness? _firmness(Object? value) => switch (value) {
    'firm' => LidHoldFirmness.firm,
    'fragile_no_grant' => LidHoldFirmness.fragileNoGrant,
    'fragile_failed' => LidHoldFirmness.fragileFailed,
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is SleepState &&
      other.isPreventingSystemSleep == isPreventingSystemSleep &&
      other.isHoldingLid == isHoldingLid &&
      other.lidRefusal == lidRefusal &&
      other.lidHoldFirmness == lidHoldFirmness &&
      other.releasePending == releasePending &&
      other.lastError == lastError &&
      other.lidPresent == lidPresent &&
      other.lidReleaseSleeps == lidReleaseSleeps;

  @override
  int get hashCode => Object.hash(
    isPreventingSystemSleep,
    isHoldingLid,
    lidRefusal,
    lidHoldFirmness,
    releasePending,
    lastError,
    lidPresent,
    lidReleaseSleeps,
  );
}
