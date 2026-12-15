import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../l10n/app_localizations.dart';
import '../sim/world.dart';
import '../sim/world_land.dart';
import '../world_runner.dart';
import 'animal_bench.dart';
import 'cell_words.dart';
import 'chronicle_panel.dart';
import 'person_bench.dart';
import 'start_form.dart';
import 'tree_bench.dart';
import 'world_painter.dart';

/// The «World» page: the start form while there is no world, then the map
/// over the whole page, with the year and «Delete world» at the top right,
/// and under them the forest's switch, the switch of the land people ate
/// ([WorldPainter.showFood]) and, once a tribe died out, «Bring people»
/// ([World.bringPeople]).
/// Its chronicle is the window's right side ([ChroniclePanel]). A world
/// whose step failed ([WorldRunner.failed]) says so in one line at the
/// bottom of the map, where it is seen with that side folded too. Under it
/// a line tells what the pointer is over on the map ([cellLine]): the
/// ground or the water, what lies and grows there, and the animal.
///
/// A new world takes the shape the page has when it is created; whatever
/// the page's size later, the map covers the whole page.
///
/// While mounted it tells [runner] that the world is shown, unless the app
/// is hidden or [windowInSight] says the window is out of the owner's sight:
/// covered by other windows, in the Dock, on another desktop or closed to
/// the menu bar. Out of sight, the map is not drawn.
///
/// In a debug build a row of the sketch's test tools stands at the top left
/// ([debugControls]): the world's speed, fire, plague and people. The game
/// has no such buttons for the player.
class WorldPage extends StatefulWidget {
  const WorldPage({
    super.key,
    required this.runner,
    this.windowInSight,
    this.debugControls = kDebugMode,
    this.newWorldNarrows,
    this.covered = false,
  });

  final WorldRunner runner;

  /// How much narrower the page grows, in a window of the given width, as
  /// a world is created and the window opens the World's tab beside it
  /// (`WindowLayout.newWorldNarrows`); nothing when not given. A new world
  /// takes the shape of the page it will be shown on.
  final double Function(double windowWidth)? newWorldNarrows;

  /// Whether the window is in the owner's sight, as its host says; in sight
  /// when nothing says. The app's lifecycle alone would not do: the app is
  /// visible while any window of it is, the panel too.
  final ValueListenable<bool>? windowInSight;

  /// Whether a file's tab stands over the page in the centre (task 77): the
  /// world is out of sight then, and steps as one hidden.
  final bool covered;

  /// Whether the debug controls show over the world: in a debug build only,
  /// unless a case says otherwise. Their tools wait for the world to live;
  /// the speed works from the start.
  final bool debugControls;

  @override
  State<WorldPage> createState() => _WorldPageState();
}

enum _BenchKind { animals, trees, people }

class _WorldPageState extends State<WorldPage> {
  final _picture = WorldPicture();
  late final AppLifecycleListener _lifecycle;

  bool _showForest = true;
  bool _showFood = false;
  bool _benchOpen = false;

  /// Where the pointer stands over the map; null while it is off it.
  final _pointer = ValueNotifier<Offset?>(null);

  /// Whether the app is on screen. An unknown state counts as shown, and so
  /// does an app that merely lost the key focus: the owner may watch the
  /// world while working in another app.
  bool _appShown = true;

  /// Whether the world is shown: the app on screen, the window in sight and
  /// no file over the page.
  bool get _shown =>
      _appShown && !widget.covered && (widget.windowInSight?.value ?? true);

  void _tellShown() => widget.runner.shown = _shown && !_benchOpen;

  Future<void> _openBench([_BenchKind kind = _BenchKind.animals]) async {
    final world = widget.runner.world;
    final size = context.size;
    if (world == null || size == null || size.isEmpty || _benchOpen) return;
    final scale = WorldPainter.mapScale(size, world);
    _benchOpen = true;
    _tellShown();
    try {
      await showAppDialog<void>(
        dialog: ActOf.worldBench,
        context: context,
        useSafeArea: false,
        builder: (context) => Dialog.fullscreen(
          child: switch (kind) {
            _BenchKind.trees => TreeBench(
              mapScale: scale,
              onClose: () => Navigator.of(context).pop(),
            ),
            _BenchKind.animals => AnimalBench(
              mapScale: scale,
              windowInSight: widget.windowInSight,
              onClose: () => Navigator.of(context).pop(),
            ),
            _BenchKind.people => PersonBench(
              mapScale: scale,
              windowInSight: widget.windowInSight,
              onClose: () => Navigator.of(context).pop(),
            ),
          },
        ),
      );
    } finally {
      _benchOpen = false;
      if (mounted) _tellShown();
    }
  }

  @override
  void initState() {
    super.initState();
    _appShown = _isShown(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _appShown = _isShown(state);
        _tellShown();
      },
    );
    widget.windowInSight?.addListener(_tellShown);
    _tellShown();
  }

  static bool _isShown(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  void didUpdateWidget(WorldPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windowInSight != widget.windowInSight) {
      oldWidget.windowInSight?.removeListener(_tellShown);
      widget.windowInSight?.addListener(_tellShown);
    }
    if (oldWidget.runner != widget.runner) oldWidget.runner.shown = false;
    _tellShown();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.windowInSight?.removeListener(_tellShown);
    widget.runner.shown = false;
    _picture.dispose();
    _pointer.dispose();
    super.dispose();
  }

  Future<void> _askDiscard() async {
    final words = AppLocalizations.of(context)!;
    final approved = await showAppDialog<bool>(
      dialog: ActOf.worldDelete,
      context: context,
      builder: (context) => AppDialog(
        title: words.worldDelete,
        actions: [
          TextButton(
            // The focus goes to the way out: a discarded world is gone.
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(words.stopCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(words.worldDiscard),
          ),
        ],
        children: [Text(words.worldDiscardQuestion)],
      ),
    );
    if (approved == true) unawaited(widget.runner.discard());
  }

  /// The page's width over its height once a new world has opened its
  /// panel beside it ([WorldPage.newWorldNarrows]), or the default shape
  /// when the page has no finite, non-empty size.
  double _aspectOf(BoxConstraints constraints) {
    final size = constraints.biggest;
    if (!size.isFinite || size.isEmpty) return WorldLand.defaultAspect;
    final narrows =
        widget.newWorldNarrows?.call(MediaQuery.sizeOf(context).width) ?? 0;
    final width = size.width - narrows;
    if (width <= 0) return WorldLand.defaultAspect;
    return width / size.height;
  }

  @override
  Widget build(BuildContext context) {
    final runner = widget.runner;
    return ListenableBuilder(
      listenable: runner,
      builder: (context, _) {
        final world = runner.world;
        if (world == null) {
          return LayoutBuilder(
            builder: (context, constraints) => StartForm(
              onCreate: (c) => unawaited(
                // A failed first write is tried again by the periodic save.
                runner
                    .create(c, aspect: _aspectOf(constraints))
                    .onError((_, _) {}),
              ),
              unreadableMovedTo: runner.unreadableMovedTo,
            ),
          );
        }
        final words = AppLocalizations.of(context)!;
        final theme = Theme.of(context);
        final backdrop = DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(8),
          ),
        );
        final year = world.year;
        final yearBox = Stack(
          children: [
            Positioned.fill(child: backdrop),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              // The forest's switch under the year: beside it a narrow
              // page has no room.
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        year == null
                            ? words.worldGenesis
                            : words.worldYear(year),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _askDiscard,
                        child: Text(words.worldDelete),
                      ),
                    ],
                  ),
                  TextButton(
                    key: const Key('world-forest'),
                    onPressed: () => setState(() => _showForest = !_showForest),
                    child: Text(
                      _showForest
                          ? words.worldHideForest
                          : words.worldShowForest,
                    ),
                  ),
                  TextButton(
                    key: const Key('world-food'),
                    onPressed: () => setState(() => _showFood = !_showFood),
                    child: Text(
                      _showFood ? words.worldHideFood : words.worldShowFood,
                    ),
                  ),
                  _BringPeople(runner: runner),
                ],
              ),
            ),
          ],
        );
        return LayoutBuilder(
          builder: (context, constraints) => Stack(
            fit: StackFit.expand,
            children: [
              // Its own layer: a new year label does not redraw the map, and
              // the animals walking on every frame redraw the map alone.
              MouseRegion(
                onHover: (e) => _pointer.value = e.localPosition,
                onExit: (_) => _pointer.value = null,
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: WorldPainter(
                      world: world,
                      // The world's daylight is independent of the app theme.
                      brightness: Brightness.light,
                      picture: _picture,
                      showForest: _showForest,
                      showFood: _showFood,
                      animateAnimals: runner.speed <= 1,
                      pixelRatio: MediaQuery.devicePixelRatioOf(context),
                      repaint: runner.frames,
                    ),
                  ),
                ),
              ),
              // The lines at the bottom take no pointer: one over them
              // stays over the map.
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // A world whose step failed stands still: one
                          // line says so.
                          if (runner.failed)
                            _Box(
                              backdrop: backdrop,
                              child: Text(
                                words.worldStopped,
                                key: const Key('world-stopped'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.error,
                                ),
                              ),
                            ),
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              _pointer,
                              runner.frames,
                            ]),
                            builder: (context, _) {
                              final at = _pointer.value;
                              final point = at == null
                                  ? null
                                  : WorldPainter.pick(
                                      world,
                                      _picture,
                                      constraints.biggest,
                                      at,
                                    );
                              if (point == null) return const SizedBox();
                              return Padding(
                                padding: EdgeInsets.only(
                                  top: runner.failed ? 4 : 0,
                                ),
                                child: _Box(
                                  backdrop: backdrop,
                                  child: Text(
                                    cellLine(world, point, words),
                                    key: const Key('world-hover'),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.debugControls)
                Positioned(
                  left: 12,
                  top: 12,
                  right: 12,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Stack(
                            children: [
                              Positioned.fill(child: backdrop),
                              Padding(
                                padding: const EdgeInsets.all(4),
                                child: _DebugControls(
                                  runner: runner,
                                  onBench: () => unawaited(_openBench()),
                                  onTrees: () =>
                                      unawaited(_openBench(_BenchKind.trees)),
                                  onPeople: () =>
                                      unawaited(_openBench(_BenchKind.people)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      yearBox,
                    ],
                  ),
                )
              else
                Positioned(right: 12, top: 12, child: yearBox),
            ],
          ),
        );
      },
    );
  }
}

/// A line over the map on the page's [backdrop].
class _Box extends StatelessWidget {
  const _Box({required this.backdrop, required this.child});

  final Widget backdrop;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: backdrop),
      Padding(padding: const EdgeInsets.all(8), child: child),
    ],
  );
}

/// The sketch's test tools, for debug builds only: the world's speed, and
/// fire, plague and people on a living world. The words are the sketch's,
/// in Russian, and not translated: no player sees them.
class _DebugControls extends StatelessWidget {
  const _DebugControls({
    required this.runner,
    required this.onBench,
    required this.onTrees,
    required this.onPeople,
  });

  final WorldRunner runner;
  final VoidCallback onBench;
  final VoidCallback onTrees;
  final VoidCallback onPeople;

  static String _speedLabel(int speed) => speed == 0 ? 'Пауза' : '×$speed';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final world = runner.world;
    final living = world?.phase == WorldPhase.life;
    final style = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 28),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: theme.textTheme.bodySmall,
    );
    Widget tool(String key, String label, void Function(World w)? use) =>
        OutlinedButton(
          key: Key('world-debug-$key'),
          style: style,
          onPressed: use == null || !living ? null : () => runner.act(use),
          child: Text(label),
        );
    return Wrap(
      key: const Key('world-debug'),
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton(
          key: const Key('world-debug-animals'),
          style: style,
          onPressed: onBench,
          child: const Text('Стенд животных'),
        ),
        OutlinedButton(
          key: const Key('world-debug-trees'),
          style: style,
          onPressed: onTrees,
          child: const Text('Стенд деревьев'),
        ),
        OutlinedButton(
          key: const Key('world-debug-people-bench'),
          style: style,
          onPressed: onPeople,
          child: const Text('Стенд людей'),
        ),
        for (final s in WorldRunner.speeds)
          s == runner.speed
              ? FilledButton.tonal(
                  key: Key('world-debug-speed-$s'),
                  style: style,
                  onPressed: () {},
                  child: Text(_speedLabel(s)),
                )
              : TextButton(
                  key: Key('world-debug-speed-$s'),
                  style: style,
                  onPressed: () => runner.speed = s,
                  child: Text(_speedLabel(s)),
                ),
        ValueListenableBuilder(
          valueListenable: runner.pace,
          builder: (context, pace, _) {
            // The real speed, where the beats do not keep up with the
            // chosen one.
            final behind = runner.speed > 1 && pace < runner.speed * 0.9;
            return Text(
              behind ? 'идёт ×${pace.toStringAsFixed(pace < 10 ? 1 : 0)}' : '',
              key: const Key('world-debug-pace'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            );
          },
        ),
        tool('fire', 'Пожар в лесу', (w) => w.lightFire()),
        tool(
          'erupt',
          'Извержение',
          world == null || !world.conditions.spec.alwaysFire
              ? null
              : (w) => w.erupt(),
        ),
        tool('plague', 'Мор: половина зверей', (w) => w.plague()),
        tool('take', 'Люди берут землю', (w) => w.takeField()),
        tool('fence', 'Люди у всей воды', (w) => w.fenceWater()),
        tool(
          'leave',
          'Люди уходят',
          world == null || world.holds.isEmpty ? null : (w) => w.leave(),
        ),
      ],
    );
  }
}

/// «Bring people»: shown while people may be brought to the world [runner]
/// runs (`People.canBring`), the first having come and none living now;
/// pressed, it brings them ([World.bringPeople]) and is gone at once, as
/// the people brought live. Follows the frames, as a tribe dies out on a
/// step that may change nothing of the land.
class _BringPeople extends StatefulWidget {
  const _BringPeople({required this.runner});

  final WorldRunner runner;

  @override
  State<_BringPeople> createState() => _BringPeopleState();
}

class _BringPeopleState extends State<_BringPeople> {
  late bool _can = _read();

  @override
  void initState() {
    super.initState();
    _listen(widget.runner);
  }

  void _listen(WorldRunner runner) {
    runner.addListener(_refresh);
    runner.frames.addListener(_refresh);
  }

  void _unlisten(WorldRunner runner) {
    runner.removeListener(_refresh);
    runner.frames.removeListener(_refresh);
  }

  @override
  void didUpdateWidget(_BringPeople oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runner != widget.runner) {
      _unlisten(oldWidget.runner);
      _listen(widget.runner);
      _can = _read();
    }
  }

  @override
  void dispose() {
    _unlisten(widget.runner);
    super.dispose();
  }

  bool _read() => widget.runner.world?.people.canBring ?? false;

  void _refresh() {
    final can = _read();
    if (can != _can) setState(() => _can = can);
  }

  @override
  Widget build(BuildContext context) {
    if (!_can) return const SizedBox.shrink();
    return TextButton(
      key: const Key('world-bring-people'),
      onPressed: () => widget.runner.act((w) => w.bringPeople()),
      child: Text(AppLocalizations.of(context)!.worldBringPeople),
    );
  }
}
