import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/bottom_memory.dart';
import 'package:saqlume/console/console_conductor.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/panel/panel_host.dart';
import 'package:saqlume/project/file_base.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/window/centre.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/world/world_runner.dart';
import 'package:saqlume/world/world_store.dart';

import 'fake_bottom_store.dart';
import 'fake_console_pty.dart';
import 'list_memory.dart';
import 'window_app.dart';
import 'window_consoles.dart';

/// The centre of the window alone, in the dashboard's theme: what the cases
/// of a page need — the page the controller has open, under its notices —
/// without the sides around it.
class CentreApp extends StatefulWidget {
  const CentreApp({
    super.key,
    required this.controller,
    this.window,
    this.consoles,
    this.initialTheme,
    this.launches,
    this.chooseFolder,
    this.host,
    this.windowInSight,
    this.aside,
    this.tracker,
    this.onCloseItem,
    this.todo,
    this.bases,
  });

  final AppController controller;
  final WindowController? window;

  /// A case about a console hands its own in; every other case gets
  /// consoles that never open.
  final WindowConsoles? consoles;
  final AppTheme? initialTheme;

  /// A case about launching hands its own in; every other case gets
  /// [caseLaunches] and [chooseNoFolder].
  final LaunchController? launches;
  final FolderChooser? chooseFolder;

  /// What a press on the consent plaque asks of the window; the window's own
  /// when a case does not watch the presses.
  final PanelHost? host;

  /// Whether the window is in the owner's sight; in it always unless a case
  /// hands its own in.
  final ValueListenable<bool>? windowInSight;

  /// What stands over the centre in the case's window, nothing unless a
  /// case is about what else in the window has the keys.
  final Widget? aside;

  /// The window's task trackers, for a case about a tracker's tab; none
  /// otherwise.
  final TrackerBook? tracker;

  /// The close of an item's page, the window's to do; nothing unless a case
  /// watches it.
  final ValueChanged<String>? onCloseItem;

  /// The To Do the right panel shows, for a case that reads which project
  /// it follows; one of the app's own otherwise.
  final TodoBook? todo;

  /// The bases of the files shown, for a case about their changes; the
  /// centre's own otherwise.
  final FileBases? bases;

  @override
  State<CentreApp> createState() => _CentreAppState();
}

class _CentreAppState extends State<CentreApp> {
  /// A case that does not watch the layout gets one of its own.
  late final WindowController _window =
      widget.window ?? WindowController(memory: ListMemory());
  late final _world = FakeConsoleWorld();
  late final ConsoleConductor _conductor =
      widget.consoles?.conductor ?? ConsoleConductor(runtime: _world.runtime());
  late final ConsoleLinks _links = widget.consoles?.links ?? caseLinks(_world);
  late final BottomMemory _bottoms =
      widget.consoles?.bottoms ?? BottomMemory(store: FakeBottomStore());
  late final LaunchController _launches = widget.launches ?? caseLaunches();
  late final PanelHost _host =
      widget.host ?? WindowPanelHost(widget.controller, _conductor);

  /// No task file is chosen, and the owner cancels every panel.
  late final _todo = widget.todo ?? TodoBook();

  /// No world yet, and none on the owner's disk.
  late final _worldRunner = WorldRunner(store: MemoryWorldStore());

  @override
  void dispose() {
    if (widget.window == null) _window.dispose();
    if (widget.consoles == null) _conductor.dispose();
    _worldRunner.dispose();
    if (widget.todo == null) unawaited(_todo.dispose());
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.start());
  }

  @override
  Widget build(BuildContext context) => LocalizedApp(
    controller: widget.controller,
    initialTheme: widget.initialTheme,
    theme: dashboardLightTheme,
    darkTheme: dashboardDarkTheme,
    home: Scaffold(
      body: _withAside(
        CentrePages(
          controller: widget.controller,
          window: _window,
          conductor: _conductor,
          links: _links,
          bottoms: _bottoms,
          todo: _todo,
          bases: widget.bases,
          launches: _launches,
          chooseFolder: widget.chooseFolder ?? chooseNoFolder,
          host: _host,
          world: _worldRunner,
          windowInSight: widget.windowInSight,
          tracker: widget.tracker,
          onCloseItem: widget.onCloseItem,
        ),
      ),
    ),
  );

  Widget _withAside(Widget centre) => switch (widget.aside) {
    final aside? => Column(
      children: [
        aside,
        Expanded(child: centre),
      ],
    ),
    null => centre,
  };
}
