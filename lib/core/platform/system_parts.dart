import 'platform_keys.dart';

/// What of the machine the window shows on the system it answers (task 421).
///
/// On Linux the helper holds no lid, reads no low power mode and no name
/// servers yet: a switch or a rule of them would never act, and a chart would
/// stay a gap. The window hides them there by the system alone, not by what a
/// setting brought from a Mac says. Each comes back with the task that teaches
/// the helper: the lid with #113, the network with #433.

/// The lid: its switch, its menu item, its robot in the status bar, its chart
/// and its footnote.
bool get lidShown => !keysAreLinux;

/// The network chart and the rule «network gone».
bool get networkShown => !keysAreLinux;

/// The rule of low power mode.
bool get lowPowerShown => !keysAreLinux;

/// Whether the rule [id] stands among the rules: one of the lid's, the
/// network's or of low power mode only where the window shows them.
bool ruleShown(String id) => switch (id) {
  'lid_hold_ending' || 'lid_hold_broken' || 'lid_hold_at_risk' => lidShown,
  'network_gone' => networkShown,
  'low_power_mode' => lowPowerShown,
  _ => true,
};
