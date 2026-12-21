import 'platform_keys.dart';

/// What of the machine the window shows on the system it answers (task 421).
///
/// On Linux the helper holds no lid and reads no low power mode yet: a switch
/// or a rule of them would never act, and a chart would stay a gap. The window
/// hides them there by the system alone, not by what a setting brought from a
/// Mac says. The lid comes back with #113, the task that teaches the helper.
/// The network chart and the rule «network gone» stand on both systems: the
/// helper reads the name servers on Linux too (task 433).

/// The lid: its switch, its menu item, its robot in the status bar, its chart
/// and its footnote.
bool get lidShown => !keysAreLinux;

/// The rule of low power mode.
bool get lowPowerShown => !keysAreLinux;

/// Whether the rule [id] stands among the rules: one of the lid's or of low
/// power mode only where the window shows them.
bool ruleShown(String id) => switch (id) {
  'lid_hold_ending' || 'lid_hold_broken' || 'lid_hold_at_risk' => lidShown,
  'low_power_mode' => lowPowerShown,
  _ => true,
};
