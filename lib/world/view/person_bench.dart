import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_dialog.dart';
import '../../shared/whole_commands.dart' show CopiedAsWritten;
import '../sim/preset.dart';
import 'person_gait.dart';
import 'person_look.dart';
import 'person_motion.dart';
import 'person_rig.dart';
import 'person_signs.dart';

enum PersonBenchMode { walk, run, stand }

/// Time and path are accumulated separately, so changing speed never jumps.
final class PersonBenchMoment {
  const PersonBenchMoment(this.seconds, this.distance);
  final double seconds, distance;
}

/// An inspection board using exactly the map's figures and planted feet.
class PersonBench extends StatefulWidget {
  const PersonBench({
    super.key,
    required this.mapScale,
    required this.onClose,
    this.windowInSight,
  });
  final double mapScale;
  final VoidCallback onClose;
  final ValueListenable<bool>? windowInSight;

  @override
  State<PersonBench> createState() => _PersonBenchState();
}

class _PersonBenchState extends State<PersonBench>
    with SingleTickerProviderStateMixin {
  final _time = ValueNotifier(const PersonBenchMoment(0, 0));
  final _transform = TransformationController();
  final _gaits = <int, PersonGait>{};
  late final Ticker _ticker;
  late final AppLifecycleListener _lifecycle;
  Duration _last = Duration.zero;
  bool _paused = false, _appShown = true, _tickerMode = true;
  bool _slow = false, _wading = false, _contacts = true, _skeleton = false;
  PersonBenchMode _mode = PersonBenchMode.walk;
  int _dir = 0;
  double? _turnHeading;
  double _figureScale = 6;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    _appShown = _shown(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _appShown = _shown(state);
        _syncTicker();
      },
    );
    widget.windowInSight?.addListener(_syncTicker);
  }

  static bool _shown(AppLifecycleState? s) => switch (s) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerMode = TickerMode.valuesOf(context).enabled;
    _syncTicker();
  }

  @override
  void didUpdateWidget(PersonBench oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.windowInSight != widget.windowInSight) {
      oldWidget.windowInSight?.removeListener(_syncTicker);
      widget.windowInSight?.addListener(_syncTicker);
    }
    _syncTicker();
  }

  void _syncTicker() {
    final run =
        !_paused &&
        _appShown &&
        _tickerMode &&
        (widget.windowInSight?.value ?? true);
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1000000 * (_slow ? .25 : 1);
    _last = elapsed;
    if (dt <= 0) return;
    _advance(dt);
  }

  void _advance(double dt) {
    final speed = switch (_mode) {
      PersonBenchMode.walk => .5,
      PersonBenchMode.run => 1.1,
      PersonBenchMode.stand => 0.0,
    };
    _time.value = PersonBenchMoment(
      _time.value.seconds + dt,
      _time.value.distance + speed * dt,
    );
  }

  @override
  void dispose() {
    widget.windowInSight?.removeListener(_syncTicker);
    _lifecycle.dispose();
    _ticker.dispose();
    _time.dispose();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData.light(useMaterial3: true);
    return Theme(
      data: theme,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
        },
        child: Focus(
          autofocus: true,
          child: Material(
            key: const Key('person-bench'),
            color: const Color(0xffeee9da),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        key: const Key('person-bench-close'),
                        onPressed: widget.onClose,
                        child: const Text('Назад в Мир · Esc'),
                      ),
                      Text(
                        'Люди · каменный век',
                        style: theme.textTheme.titleSmall,
                      ),
                      for (final (mode, label) in [
                        (PersonBenchMode.walk, 'Шаг'),
                        (PersonBenchMode.run, 'Бег'),
                        (PersonBenchMode.stand, 'Стоять'),
                      ])
                        ChoiceChip(
                          key: Key('person-bench-${mode.name}'),
                          label: Text(label),
                          selected: _mode == mode,
                          onSelected: (_) => setState(() {
                            _mode = mode;
                            if (mode != PersonBenchMode.stand) {
                              _turnHeading = null;
                            }
                          }),
                        ),
                      TextButton(
                        key: const Key('person-bench-pause'),
                        onPressed: () {
                          setState(() => _paused = !_paused);
                          _syncTicker();
                        },
                        child: Text(_paused ? 'Продолжить' : 'Пауза'),
                      ),
                      TextButton(
                        key: const Key('person-bench-frame'),
                        onPressed: () {
                          setState(() => _paused = true);
                          _syncTicker();
                          _advance(1 / 30);
                        },
                        child: const Text('Кадр +'),
                      ),
                      FilterChip(
                        key: const Key('person-bench-skeleton'),
                        label: const Text('Скелет'),
                        selected: _skeleton,
                        onSelected: (v) => setState(() => _skeleton = v),
                      ),
                      FilterChip(
                        label: const Text('Замедлить ×¼'),
                        selected: _slow,
                        onSelected: (v) => setState(() => _slow = v),
                      ),
                      const Text('Разворот:'),
                      for (final (key, label, angle) in [
                        ('left90', '↶ 90°', -math.pi / 2),
                        ('right90', '↷ 90°', math.pi / 2),
                        ('halfturn', '180°', math.pi),
                      ])
                        TextButton(
                          key: Key('person-bench-$key'),
                          onPressed: () => setState(() {
                            _turnHeading = (_gaits[0]?.heading ?? 0) + angle;
                            _mode = PersonBenchMode.stand;
                          }),
                          child: Text(label),
                        ),
                      TextButton(
                        key: const Key('person-bench-turn'),
                        onPressed: () => setState(() {
                          _dir = (_dir + 1) & 3;
                        }),
                        child: const Text('Повернуть вид'),
                      ),
                      FilterChip(
                        label: const Text('Брод'),
                        selected: _wading,
                        onSelected: (v) => setState(() => _wading = v),
                      ),
                      FilterChip(
                        label: const Text('Опоры'),
                        selected: _contacts,
                        onSelected: (v) => setState(() => _contacts = v),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _figureScale = widget.mapScale;
                          _transform.value = Matrix4.identity();
                        }),
                        child: const Text('Масштаб Мира'),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _figureScale = 6;
                          _transform.value = Matrix4.identity();
                        }),
                        child: const Text('Крупно'),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    'Зелёная точка — опорная стопа. Земля неподвижна. '
                    'Можно увеличивать и перетаскивать стенд.',
                    style: TextStyle(fontSize: 12, color: Color(0xff574d3c)),
                  ),
                ),
                TextButton(
                  key: const Key('person-motion-source'),
                  onPressed: () => showAppDialog<void>(
                    dialog: ActOf.worldBench,
                    context: context,
                    builder: (context) => SelectionArea(
                      child: CopiedAsWritten(
                        child: AlertDialog(
                          title: const Text('Источник движений'),
                          content: const SingleChildScrollView(
                            child: Text(PersonMotion.attribution),
                          ),
                          actions: [
                            SelectionContainer.disabled(
                              child: TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Закрыть'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  child: const Text('Движения: ACCAD / Ohio State · CC BY 3.0'),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = (constraints.maxWidth / 240)
                          .floor()
                          .clamp(1, 3);
                      final cell = Size(
                        math.max(240, (constraints.maxWidth - 16) / columns),
                        235,
                      );
                      final board = Size(
                        cell.width * columns + 16,
                        cell.height * (12 / columns).ceil() + 16,
                      );
                      return ClipRect(
                        child: InteractiveViewer(
                          key: const Key('person-bench-viewer'),
                          constrained: false,
                          transformationController: _transform,
                          alignment: Alignment.topLeft,
                          minScale: .5,
                          maxScale: 4,
                          boundaryMargin: const EdgeInsets.all(24),
                          child: SizedBox.fromSize(
                            size: board,
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: PersonBenchPainter(
                                  time: _time,
                                  gaits: _gaits,
                                  cell: cell,
                                  columns: columns,
                                  scale: _figureScale,
                                  mode: _mode,
                                  dir: _dir,
                                  facingHeading: _turnHeading,
                                  wading: _wading,
                                  contacts: _contacts,
                                  skeleton: _skeleton,
                                  fontFamily:
                                      theme.textTheme.bodySmall?.fontFamily,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Twelve independent people on stationary marked lanes, sharing one clock.
class PersonBenchPainter extends CustomPainter {
  static Offset pathPoint(double distance, int dir) {
    const radius = .35;
    const arc = math.pi * radius;
    final along = distance % (4 + 2 * arc);
    final Offset p;
    if (along < 2) {
      p = Offset(along - 1, -radius);
    } else if (along < 2 + arc) {
      final angle = (along - 2) / radius - math.pi / 2;
      p = Offset(1 + radius * math.cos(angle), radius * math.sin(angle));
    } else if (along < 4 + arc) {
      p = Offset(3 + arc - along, radius);
    } else {
      final angle = (along - 4 - arc) / radius + math.pi / 2;
      p = Offset(-1 + radius * math.cos(angle), radius * math.sin(angle));
    }
    final angle = dir * math.pi / 2;
    return Offset(
      p.dx * math.cos(angle) - p.dy * math.sin(angle),
      p.dx * math.sin(angle) + p.dy * math.cos(angle),
    );
  }

  PersonBenchPainter({
    required this.time,
    required this.gaits,
    required this.cell,
    required this.columns,
    required this.scale,
    required this.mode,
    required this.dir,
    required this.wading,
    required this.contacts,
    this.fontFamily,
    this.skeleton = false,
    this.facingHeading,
  }) : super(repaint: time);
  final ValueListenable<PersonBenchMoment> time;
  final Map<int, PersonGait> gaits;
  final Size cell;
  final int columns, dir;
  final double scale;
  final double? facingHeading;
  final PersonBenchMode mode;
  final bool wading, contacts, skeleton;
  final String? fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xffeee9da), BlendMode.src);
    final moment = time.value;
    final map = pathPoint(moment.distance, 0);
    final displayMap = pathPoint(moment.distance, dir);
    final tangent = pathPoint(moment.distance + .001, 0) - map;
    final facing =
        ((facingHeading ?? math.atan2(tangent.dy, tangent.dx)) / (math.pi / 2))
            .round() &
        3;
    final ground = Offset((map.dx - map.dy) * 12, (map.dx + map.dy) * 6);
    final displayGround = Offset(
      (displayMap.dx - displayMap.dy) * 12,
      (displayMap.dx + displayMap.dy) * 6,
    );
    final lane = PersonGait.forward(dir);
    final paint = Paint();
    for (var i = 0; i < 12; i++) {
      final climate = i ~/ 3;
      final kind = i % 3;
      final origin = Offset(
        8 + (i % columns) * cell.width,
        8 + (i ~/ columns) * cell.height,
      );
      final tile = Rect.fromLTWH(
        origin.dx,
        origin.dy,
        cell.width - 8,
        cell.height - 8,
      );
      paint.color = wading
          ? const Color(0xffb7d0d0)
          : const [
              Color(0xffdce0d8),
              Color(0xffd3d9bb),
              Color(0xffd6cf9f),
              Color(0xffe1d1af),
            ][climate];
      canvas.drawRRect(
        RRect.fromRectAndRadius(tile, const Radius.circular(10)),
        paint,
      );
      final title =
          '${const ['Холод', 'Умеренный климат', 'Влажная жара', 'Сухая жара'][climate]} · '
          '${const ['мужчина', 'женщина', 'ребёнок'][kind]}';
      final text = TextPainter(
        text: TextSpan(
          text: title,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 12,
            color: const Color(0xff3e392e),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: cell.width - 32);
      text.paint(canvas, origin + const Offset(10, 10));
      text.dispose();
      canvas.save();
      canvas.clipRect(tile);
      canvas.translate(origin.dx + (cell.width - 8) / 2, origin.dy + 155);
      canvas.scale(scale);
      paint
        ..color = const Color(0x556f745b)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .12;
      canvas.drawLine(-lane, lane, paint);
      for (var tick = -4; tick <= 4; tick++) {
        final at = lane * (tick / 4);
        canvas.drawLine(
          at + const Offset(0, -.6),
          at + const Offset(0, .6),
          paint,
        );
      }
      final frame = gaits
          .putIfAbsent(i, () => PersonGait.world(i * .17))
          .at(
            map: map,
            ground: ground,
            seconds: moment.seconds,
            dir: facing,
            heading: facingHeading,
            child: kind == 2,
            running: mode == PersonBenchMode.run,
            moving: mode != PersonBenchMode.stand,
          );
      final look = PersonLook.forPreset(
        const [
          Preset.tundra,
          Preset.broadleaf,
          Preset.jungle,
          Preset.desert,
        ][climate],
        i * 7 + 3,
      );
      PersonSigns.paint(
        canvas,
        displayGround.dx,
        displayGround.dy,
        facing,
        child: kind == 2,
        female: kind == 1,
        stride: 0,
        brightness: Brightness.light,
        gait: frame,
        look: look,
        wading: wading,
        skeleton: skeleton,
        viewQuarterTurns: dir,
      );
      if (contacts && !wading) {
        paint
          ..style = PaintingStyle.fill
          ..color = const Color(0xff277148);
        for (final foot in frame.feet) {
          if (foot.planted) {
            final local = PersonJoint.ground(foot.point - ground, 0);
            canvas.drawCircle(displayGround + local.project(dir), .18, paint);
          }
        }
      }
      canvas.restore();
      final phase = frame.phase % 1;
      final label = phaseLabel(frame, mode);
      final caption = TextPainter(
        text: TextSpan(
          text: frame.motion == null
              ? 'Левая нога: $label · ${(phase * 100).floor()}%'
              : label,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 11,
            color: const Color(0xff574d3c),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
      )..layout(maxWidth: cell.width - 28);
      caption.paint(canvas, origin + Offset(10, cell.height - 44));
      caption.dispose();
      paint.style = PaintingStyle.fill;
    }
  }

  /// Names the left leg's phase on the inspection board.
  static String phaseLabel(PersonFrame frame, PersonBenchMode mode) {
    if (frame.motion case final motion?) {
      return switch (motion.state) {
        PersonMotionState.idle => 'Стояние',
        PersonMotionState.start => 'Начало движения',
        PersonMotionState.stop => 'Остановка',
        PersonMotionState.turn => 'Разворот',
        PersonMotionState.walk || PersonMotionState.run =>
          motion.contacts[0]
              ? 'Опора'
              : motion.contacts[1]
              ? 'Перенос'
              : 'Полёт',
      };
    }
    final phase = frame.phase % 1;
    if (mode == PersonBenchMode.stand) {
      return frame.feet.every((f) => f.planted) ? 'Стоит' : 'Завершение шага';
    }
    if (!frame.feet[0].planted) {
      return frame.feet[1].planted ? 'Перенос' : 'Полёт';
    }
    if (mode == PersonBenchMode.run) {
      return phase < .19 ? 'Приём веса' : 'Отталкивание';
    }
    return phase < .10
        ? 'Приём веса'
        : phase < .30
        ? 'Середина опоры'
        : phase < .50
        ? 'Конец опоры'
        : 'Отталкивание';
  }

  @override
  bool shouldRepaint(PersonBenchPainter old) =>
      old.time != time ||
      old.cell != cell ||
      old.columns != columns ||
      old.scale != scale ||
      old.mode != mode ||
      old.dir != dir ||
      old.facingHeading != facingHeading ||
      old.wading != wading ||
      old.contacts != contacts ||
      old.skeleton != skeleton ||
      old.fontFamily != fontFamily;
}
