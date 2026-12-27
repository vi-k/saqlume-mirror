import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/app_scope.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/model/sign_style.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart' show SignStyleScope;
import 'package:saqlume/panel/compact_panel.dart';
import 'package:saqlume/panel/panel_host.dart';
import 'package:saqlume/project/git_ignore_offers.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/window/shown_project.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import 'fake_console_pty.dart';
import 'list_memory.dart';

/// One side of the window alone, in an application of its own: what the
/// cases of the panel need.
///
/// Its blocks are read off the helper's `compact_blocks` on every snapshot,
/// the way the floating panel read them, so the cases that arrange the blocks
/// through a snapshot keep saying what they said. In the app the window's
/// layout says which blocks a side has (`WindowLayout`); the seed from that
/// field is a case of its own (`test/window/`).
class PanelApp extends StatefulWidget {
  const PanelApp({
    super.key,
    required this.controller,
    this.host,
    this.initialTheme,
    this.madeUpCharts = false,
    this.withCentre = false,
    this.signStyle = SignStyle.robots,
    this.side = WindowSide.left,
    this.blockMenu,
    this.tracker,
    this.shownProject,
  });

  final AppController controller;

  /// The window's own when a case does not watch the presses.
  final PanelHost? host;
  final AppTheme? initialTheme;
  final bool madeUpCharts;

  /// Stands the side where the window has its left one, at its usual width,
  /// beside an empty centre: what a case needs to see a card stand beside the
  /// side rather than over it. Such a case gives itself a surface as wide as a
  /// window, 1200 points.
  final bool withCentre;

  /// What the window's «View → Signs» says, handed down the way it does.
  final SignStyle signStyle;

  /// Which panel of the window the side is: the Agents' unless a case asks
  /// for another.
  final WindowSide side;

  /// The ⋯ of each block, as the window gives it: none unless a case asks.
  final Widget Function(CompactBlockKind kind, {List<Widget> extra})? blockMenu;

  /// The window's trackers, for a case that reads them: none otherwise, and
  /// then no blocks of a project either, as in a panel of its own,
  /// unless it hands in [shownProject].
  final TrackerBook? tracker;

  /// The project the trackers' blocks show, for a case that shows one: with
  /// [tracker] alone, none.
  final ShownProject? shownProject;

  @override
  State<PanelApp> createState() => _PanelAppState();
}

class _PanelAppState extends State<PanelApp> {
  /// Consoles on a fake world, with no pty and no `claude` behind them: a
  /// case that watches the presses passes a host of its own.
  late final ConsoleConductor _consoles = ConsoleConductor(
    runtime: FakeConsoleWorld().runtime(),
  );

  @override
  void initState() {
    super.initState();
    widget.controller.showMadeUpCharts(widget.madeUpCharts);
    unawaited(widget.controller.start());
  }

  late final _shownProject = widget.shownProject ?? ShownProject();
  late final _ignore = GitIgnoreOffers.off();
  late final _window = WindowController(memory: ListMemory());

  @override
  void dispose() {
    _consoles.dispose();
    _window.dispose();
    if (widget.shownProject == null) _shownProject.dispose();
    _ignore.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LocalizedApp(
    controller: widget.controller,
    initialTheme: widget.initialTheme,
    home: SignStyleScope(
      style: widget.signStyle,
      // Built again only when the blocks the helper names change, as the
      // window's side is only when its layout does: a block that did not
      // follow a change of its own would pass here unseen otherwise.
      child: ListenableSelector<AppController, Same<List<CompactBlockChoice>?>>(
        listenable: widget.controller,
        selector: (controller) => Same(controller.settings.compactBlocks),
        builder: (context, controller, _, _) {
          final arranged = controller.settings.compactBlocks;
          final panel = CompactPanel(
            controller: widget.controller,
            host: widget.host ?? WindowPanelHost(widget.controller, _consoles),
            blocks: [
              for (final row in arrangedBlockRows(arranged))
                // The incidents stand over the agents on the left alone, as
                // in the window: no tab of the right panel holds them.
                if (row.shown &&
                    (widget.side == WindowSide.left ||
                        row.id != CompactBlockKind.alerts.name))
                  CompactBlockKind.values.byName(row.id),
            ],
            chartRows: arrangedChartRows(arranged),
            side: widget.side,
            blockMenu: widget.blockMenu,
            sources: switch ((widget.tracker, widget.shownProject)) {
              (null, null) => null,
              (final tracker, _) => (
                shown: _shownProject,
                window: _window,
                ignore: _ignore,
                links: null,
                git: null,
                repository: null,
                tracker: tracker,
                routineTerminals: null,
              ),
            },
          );
          if (!widget.withCentre) return panel;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: WindowLayout.defaultLeftWidth, child: panel),
              const Expanded(child: ColoredBox(color: Color(0xFF1E1E1E))),
            ],
          );
        },
      ),
    ),
  );
}
