import 'platform_keys.dart';

/// What of the machine the window shows on the system it answers (task 421).
///
/// On Linux the helper reads no low power mode yet: a switch or a rule of it
/// would never act, and a chart would stay a gap. The window hides it there
/// by the system alone, not by what a setting brought from a Mac says. The
/// network chart and the rule «network gone» stand on both systems: the
/// helper reads the name servers on Linux too (task 433).

/// Whether the helper says this machine has a lid to hold (Linux, task 113),
/// as its last snapshot said it; set by the controller as snapshots come.
bool? lidPresentOnLinux;

/// The lid: its switch, its menu item, its robot in the status bar, its chart
/// and its footnote. On Linux only where the helper found a lid UPower
/// watches and Plasma's power management acts on (task 113): a desktop has
/// none, and a switch there would never act.
bool get lidShown => !keysAreLinux || lidPresentOnLinux == true;

/// The rule of low power mode.
bool get lowPowerShown => !keysAreLinux;

/// Whether the rule [id] stands among the rules: one of the lid's or of low
/// power mode only where the window shows them.
bool ruleShown(String id) => switch (id) {
  'lid_hold_ending' || 'lid_hold_broken' => lidShown,
  // The charger's wipe of the Mac's kernel bit: logind's hold has no such
  // break (task 113).
  'lid_hold_at_risk' => lidShown && !keysAreLinux,
  'low_power_mode' => lowPowerShown,
  _ => true,
};
