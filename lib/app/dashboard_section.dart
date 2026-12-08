import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

/// The things the dashboard is for. The order is the order of the rail.
///
/// Agents used to be the fourth. The compact panel says everything that page
/// said — the name, the directory, the state, the load, the terminal — and the
/// row itself now carries the three things the owner does to a session, so the
/// page was a second place saying one thing.
///
/// The name is no longer the label: a label has a language and an enumeration
/// case does not. What each one is called is asked of the catalogue.
///
/// The new session page was the fourth for a while. A dialog over the
/// window asks what it asked, and a launch holds the centre over the section
/// it was made over.
enum DashboardSection {
  overview,
  alerts,

  /// The world simulation: its map and chronicle, or the form that creates
  /// one.
  world,
  settings;

  Key get key => Key('section-$name');

  String label(AppLocalizations words) => switch (this) {
    DashboardSection.overview => words.sectionOverview,
    DashboardSection.alerts => words.sectionAlerts,
    DashboardSection.world => words.sectionWorld,
    DashboardSection.settings => words.sectionSettings,
  };
}

/// A place inside a section, so that a click on a block of the compact panel
/// opens the window where the owner was looking rather than at the top of a
/// page he then has to search.
///
/// The overview holds most of them: it is the one page that holds several
/// things the panel shows separately. A block whose section is the whole
/// answer — agents, alerts — names no place. The settings hold the hooks,
/// because the row saying they need repair is about them and the alerts page
/// has nothing to say about it; the agent sections, because «New tag…» on a
/// session's row is about them; the logins of a launch; and the helper,
/// which the status bar's plug opens.
enum DashboardAnchor {
  processor,
  memory,
  machine,
  thermal,
  lid,
  network,
  swap,
  hooks,
  agentSections,

  /// The «Launch» card of Settings: the logins new sessions start with.
  launch,

  /// The helper's card of Settings: the status bar's plug opens it, «при
  /// нажатии на helper открыть настройки с Helper» (the owner, 2026-11-11).
  helper;

  Key get key => Key('anchor-$name');
}
