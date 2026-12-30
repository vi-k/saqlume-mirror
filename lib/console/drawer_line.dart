import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        DragStartBehavior,
        PointerDeviceKind,
        kPrimaryMouseButton,
        kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/localized_app.dart' show saqlumeDarkTheme, saqlumeTheme;
import '../panel/block_menu.dart' show panelMenuStyle;
import '../panel/blocks/section_colours.dart' show SectionPaint;
import '../panel/compact_block.dart' show headingBand;
import '../shared/button_shape.dart' show smallButtonCorners;
import '../shared/window_measure.dart';

/// A drawer line's colours: the line, its handle's fill under it, and the
/// handle's word. The line is the brighter: «сделай линии ярче.
/// уровень ручки при этом под линией» (the owner, 2026-11-12).
typedef DrawerLineColours = ({Color line, Color fill, Color words});

/// A line's colours from [paint]'s section of the Agents block: the line
/// its colour, the handle its heading over the drawer's ground [under], or
/// with no [under] the heading's band as the panel draws it, over the
/// section's own grey. TODO.md, the owner's, 2026-11-11: «цвет для всей
/// плашки заголовка возьми из раздела терминалов».
DrawerLineColours drawerLineColours(
  Brightness brightness,
  SectionPaint paint, {
  Color? under,
}) {
  final panel = brightness == Brightness.dark ? saqlumeDarkTheme : saqlumeTheme;
  return (
    line: paint.colour(brightness),
    fill: headingBand(panel, paint.colour(brightness), under: under),
    words: paint.words(brightness),
  );
}

/// The open drawer's far edge, a line as its [DrawerLine]'s is, without a
/// handle: «после раскрытии пусть будет вторая линия, ограничивающая
/// с обратной стороны» (the owner, 2026-11-12). Laid over the drawer's
/// last point, so that the drawer keeps its height; it holds no pointer.
final class DrawerEdge extends StatelessWidget {
  const DrawerEdge({super.key, required this.colours});

  final DrawerLineColours colours;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox(
      height: DrawerLine.thickness,
      width: double.infinity,
      child: ColoredBox(color: colours.line),
    ),
  );
}

/// Where another session's drawer of the same kind stands its line, shown
/// while this one's line is dragged: a faint line across in its [colour],
/// at [DrawerLine.thickness]. «при изменении размера Беседы и Терминала,
/// показывать полупрозрачные линии, где в других сессиях стоит граница
/// Беседы или Терминала» (the owner's task 40, 2026-11-30). It holds no
/// pointer.
final class DrawerGuide extends StatelessWidget {
  const DrawerGuide({super.key, required this.name, required this.colour});

  /// How much of the line's colour it keeps.
  static const opacity = 0.45;

  /// Whose drawer's guide it is: `history`, `bottom`.
  final String name;

  /// The dragged line's colour, before [opacity].
  final Color colour;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox(
      height: DrawerLine.thickness,
      width: double.infinity,
      child: ColoredBox(color: colour.withValues(alpha: opacity)),
    ),
  );
}

/// [bottoms], the heights from the bottom of a frame other sessions'
/// lines stand at, as [DrawerGuide]s of [name] in [colour] laid in a
/// [Stack] over the frame: each the bottom edge of a line that high, one
/// for lines of the same point.
List<Widget> drawerGuides(
  Iterable<double> bottoms, {
  required String name,
  required Color colour,
}) {
  final seen = <int>{};
  return [
    for (final bottom in bottoms)
      if (seen.add((bottom * 2).round()))
        Positioned(
          key: ValueKey(('$name-guide', bottom)),
          left: 0,
          right: 0,
          bottom: bottom,
          height: DrawerLine.thickness,
          child: DrawerGuide(name: name, colour: colour),
        ),
  ];
}

/// Which end of its line a handle stands near.
enum DrawerHandleEnd { left, right }

/// The items of a handle's menu on the right button; [close] closes it.
typedef DrawerMenuBuilder = List<Widget> Function(
  BuildContext context,
  VoidCallback close,
);

/// A thin line across the centre that a drawer over or under the agent's
/// console hangs from, and a handle on it with the drawer's name, one thing
/// to the pointer: the owner's word of 2026-11-12, «ручка и линия как-будто
/// отдельно друг от друга… сделай, чтобы они были как одно целое». Under
/// the pointer, on the line or on the handle, the handle brightens and the
/// line stays as it is: «убери подсветку линий у всех. ручки достаточно»
/// (the owner, 2026-11-13), where both brightened; the line no thicker and
/// no tooltip by them: «не увеличивай ширину линий при
/// наведении», «не показывай тултип» (the owner, 2026-11-12); the handle
/// says the drawer's word itself. A press opens or closes the drawer. A drag
/// of the line sizes it, from closed too, with the resizing arrows a thin
/// divider has; the handle is a button alone, under the pointing hand:
/// «перетаскивать за ручку Беседы и Терминала не надо. пусть работают только
/// как кнопка. соответственно, указатель становится пальцем» (the owner,
/// 2026-11-28). Its [buttons] stand in it after its word.
///
/// The handle stands over the line, in room of its own, the line along
/// the bottom, as the bottom terminal's: «здесь ручка пусть не наезжает
/// сверху на консоль и сводку - выдели для неё пространство». It hung under
/// it too, over the console's first line, as History's drawer's, till the
/// drawer went (2026-12-04). The line is taken hold of [reach] upwards.
final class DrawerLine extends StatefulWidget {
  const DrawerLine({
    super.key,
    required this.name,
    required this.colours,
    required this.label,
    this.buttons = const [],
    required this.end,
    this.reach = DrawerLine.defaultReach,
    this.tall,
    this.shadow = false,
    this.along,
    this.menu,
    required this.onPressed,
    this.onDragStart,
    this.onDrag,
    this.onDragEnd,
  });

  /// What the line is thick: «сделай линию на 1pt тоньше», then «сделай
  /// линии тоньше» (the owner, 2026-11-12), from 3 and 2.
  static const thickness = 1.0;

  /// How much brighter the handle is under the pointer: its
  /// value up by it and their saturation by half of it, a brighter colour
  /// rather than a paler one. «сейчас ручка становится больше белесой, чем
  /// яркой» (the owner, 2026-11-12) of a step towards the handle's word.
  static const heldLift = 0.2;

  /// How far the handle's words go towards white under the pointer.
  static const heldWords = 0.6;

  /// [colour] as it is under the pointer.
  static Color brighter(Color colour) {
    final hsv = HSVColor.fromColor(colour);
    return hsv
        .withValue((hsv.value + heldLift).clamp(0.0, 1.0))
        .withSaturation((hsv.saturation + heldLift / 2).clamp(0.0, 1.0))
        .toColor();
  }

  /// How far from the line it is taken hold of, the line within it.
  static const defaultReach = 8.0;

  /// The handle's height: under a line of the console's type.
  static const handleHeight = 14.0;

  /// The type of a handle's words, which what [along] says is written in
  /// too.
  static const wordStyle = TextStyle(
    fontSize: 10.5,
    height: 1,
    fontWeight: FontWeight.w600,
  );

  /// The handle's distance from its end of the line, clear of a scroll bar.
  static const inset = 24.0;

  /// The line and its handle together.
  static const height = thickness + handleHeight;

  /// The air between this line's handle and what stands along it.
  static const apart = 6.0;

  /// How far an open drawer's shadow falls up, as the bottom terminal's
  /// on what stands over it: «тень сверху - лишь небольшим отголоском -
  /// небольшая, лёгкая», then «тень сверху сделай чуть заметнее» (the
  /// owner, 2026-11-13), from 3 points and `#1F000000`, and then «сделай
  /// 4 точки, но светлее», from `#33000000`. The light is from above:
  /// History's drawer cast a longer, darker one down, 8 points of
  /// `#66000000`, «свет падает сверху. поэтому тень снизу должна быть
  /// длинной и темной, как сейчас у истории» (the same day), till it went
  /// (2026-12-04).
  static const upShadowDepth = 4.0;

  /// The dark of [upShadowDepth]'s shadow at the line.
  static const upShadowColour = Color(0x26000000);

  /// What its parts' keys begin with: `<name>-line`, `<name>-handle`.
  final String name;

  final DrawerLineColours colours;

  /// The handle's word. Its key stood after it from «добавь значок
  /// и клавиши в ручки» (the owner, 2026-11-12) to «текст клавиш убери
  /// с обеих ручек» (2026-11-28); the sign before it went the next day:
  /// «убери значки из ручек» (2026-11-13).
  final String label;

  /// The buttons in the handle after its word, the last at its right end:
  /// «кнопки перенеси в саму ручку справа. кнопка сворачивания пусть станет
  /// кнопкой закрытия - самай правой кнопкой» (the owner, 2026-11-28). Their
  /// keys are `<name>-button-<key>`, the signs `<name>-button-<key>-sign`.
  final List<HandleButton> buttons;

  final DrawerHandleEnd end;
  final double reach;

  /// How high it stands, [height] at the least: a row of the console's,
  /// so that what stands under it keeps the console's rows, «все символы
  /// в истории и сводке должны быть на своих местах синхронно с консолью»
  /// (the owner, 2026-11-26). The handle stays on the line, the room over
  /// it.
  final double? tall;

  /// The open drawer's shadow on what the line stands over: «можем
  /// у истории сделать тень?» (the owner, 2026-11-12), then «терминалу
  /// и сводке добавь тень» (the owner's TODO.md, 2026-11-13). It falls
  /// from the line up, away from the drawer, short and light:
  /// [upShadowDepth]. It holds no pointer.
  final bool shadow;

  /// What stands on the line at its other end from the handles, in what
  /// room they leave it: the folded summary's suggestions (the owner's word
  /// of 2026-11-13, «если сводка свернута, показывай подсказки на самой
  /// строке, где стоит ручка сводки», «прижми к левому краю»). Past what it
  /// takes, the line is pressed as ever.
  final Widget? along;

  /// The menu the right button opens on the handle or the line, as
  /// [drawerMenuOf] builds it; none with none.
  final DrawerMenuBuilder? menu;

  final VoidCallback onPressed;

  /// A drag of the line sizes the drawer; without [onDrag] the line only
  /// opens and closes it, a press under the pointing hand, as the handle
  /// always does.
  final VoidCallback? onDragStart;

  /// How far down the pointer has gone since the drag began.
  final ValueChanged<double>? onDrag;

  /// The same, when the pointer lets go.
  final ValueChanged<double>? onDragEnd;

  @override
  State<DrawerLine> createState() => _DrawerLineState();
}

final class _DrawerLineState extends State<DrawerLine> {
  /// Counted from where the drag began: two moves between two frames must
  /// not undo each other.
  double _moved = 0;

  var _onLine = false;
  var _onHandle = false;

  /// The button is down on it, a press or a drag alike.
  var _pressed = false;

  final _menu = GlobalKey<_HandleMenuState>();

  /// The press under way asked for the menu: it neither opens nor closes
  /// the drawer, nor drags it.
  var _menuPress = false;

  /// [child] pressed as the line is, and dragged unless it is the handle
  /// ([drags]); the resizing arrows over it where it drags, the pointing
  /// hand where it is only pressed.
  Widget _grip({
    required Key key,
    required ValueChanged<bool> onHover,
    bool drags = true,
    required Widget child,
  }) {
    final drag = drags ? widget.onDrag : null;
    return MouseRegion(
      key: key,
      cursor: drag == null
          ? SystemMouseCursors.click
          : SystemMouseCursors.resizeUpDown,
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: Listener(
        onPointerDown: (event) {
          _menuPress = _asksMenu(event, _menu);
          if (!_menuPress && event.buttons == kPrimaryMouseButton) {
            setState(() => _pressed = true);
          }
        },
        onPointerUp: (_) => setState(() => _pressed = false),
        onPointerCancel: (_) => setState(() => _pressed = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // A press and a drag of the button, never the trackpad's pan: two
          // fingers touch it before they press the right button, and the
          // pan began a drag the menu's press then left hanging, the drawer
          // held at nought. «при первой попытке терминал из меню
          // не открывается» (the owner, 2026-11-13).
          supportedDevices: drawerPressDevices,
          // From the point pressed: the line must not lag the pointer by the
          // slop.
          dragStartBehavior: DragStartBehavior.down,
          onTap: () {
            if (!_menuPress) widget.onPressed();
          },
          onVerticalDragStart: drag == null
              ? null
              : (_) {
                  if (_menuPress) return;
                  _moved = 0;
                  widget.onDragStart?.call();
                },
          onVerticalDragUpdate: drag == null
              ? null
              : (details) {
                  if (_menuPress) return;
                  _moved += details.delta.dy;
                  drag(_moved);
                },
          onVerticalDragEnd: drag == null
              ? null
              : (_) {
                  if (!_menuPress) widget.onDragEnd?.call(_moved);
                },
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colours = widget.colours;
    final held = _onLine || _onHandle || _pressed;
    // The handle, wherever the pointer is on the line or on it, and its
    // words: «делай ярче линию и ручку, и текст на ручке при наведении»
    // (the owner, 2026-11-12). The line stays: «убери подсветку линий
    // у всех. ручки достаточно» (2026-11-13), after «и там, и там меняй
    // цвет и у ручки, и у линии».
    final line = colours.line;
    final reach = widget.reach.clamp(DrawerLine.thickness, DrawerLine.height);
    final left = widget.end == DrawerHandleEnd.left ? DrawerLine.inset : null;
    final right = widget.end == DrawerHandleEnd.right ? DrawerLine.inset : null;
    final handle = _grip(
      key: Key('${widget.name}-handle'),
      onHover: (on) => setState(() => _onHandle = on),
      drags: false,
      child: _handleBody(
        name: widget.name,
        colours: colours,
        held: held,
        label: widget.label,
        buttons: widget.buttons,
      ),
    );
    final along = widget.along;
    final rightEnd = widget.end == DrawerHandleEnd.right;
    final tall = math.max(DrawerLine.height, widget.tall ?? 0);
    return _HandleMenu(
      key: _menu,
      menu: widget.menu,
      child: SizedBox(
        height: tall,
        // Only the line, its reach and the handle are held: past them the
        // pointer goes through to what is under.
        child: Stack(
          children: [
            if (widget.shadow)
              Positioned(
                key: Key('${widget.name}-shadow'),
                left: 0,
                right: 0,
                bottom: DrawerLine.thickness,
                height: DrawerLine.upShadowDepth,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [DrawerLine.upShadowColour, Color(0x00000000)],
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: reach,
              child: _grip(
                key: Key('${widget.name}-line'),
                onHover: (on) => setState(() => _onLine = on),
                child: ColoredBox(
                  color: Colors.transparent,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      height: DrawerLine.thickness,
                      width: double.infinity,
                      child: ColoredBox(
                        key: Key('${widget.name}-stroke'),
                        color: line,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              // With something along it, the whole line, that right up to
              // its own edge: «прижми подсказки вплотную к краю, без отступа»
              // (the owner, 2026-11-13).
              left: along == null ? left : (left ?? 0),
              right: along == null ? right : (right ?? 0),
              top: tall - DrawerLine.height,
              child: along == null
                  ? handle
                  : Row(
                      children: [
                        if (rightEnd) ...[
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: along,
                            ),
                          ),
                          const SizedBox(width: DrawerLine.apart),
                        ],
                        handle,
                        if (!rightEnd) ...[
                          const SizedBox(width: DrawerLine.apart),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: along,
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A handle's tab: its fill, the drawer's word and its [buttons], rounded
/// on top, away from its line. [held] brightens it as the pointer on it
/// or on its line does.
Widget _handleBody({
  required String name,
  required DrawerLineColours colours,
  required bool held,
  required String label,
  List<HandleButton> buttons = const [],
}) {
  final fill = held ? DrawerLine.brighter(colours.fill) : colours.fill;
  final words = held
      ? Color.lerp(
          colours.words,
          const Color(0xFFFFFFFF),
          DrawerLine.heldWords,
        )!
      : colours.words;
  final word = DrawerLine.wordStyle.copyWith(color: words);
  const round = Radius.circular(5);
  return Container(
    height: DrawerLine.handleHeight,
    padding: EdgeInsets.only(left: 10, right: buttons.isEmpty ? 10 : 2),
    decoration: BoxDecoration(
      color: fill,
      borderRadius: const BorderRadius.vertical(top: round),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, key: Key('$name-label'), style: word),
        if (buttons.isNotEmpty) ...[
          const SizedBox(width: 4),
          _HandleButtons(
            name: name,
            fill: fill,
            words: words,
            buttons: buttons,
          ),
        ],
      ],
    ),
  );
}

/// The [buttons] in a handle after its word, each a sign in its [words]'
/// colour, quieter than the word, on a ground a step brighter than its
/// [fill] under the pointing hand, with its tooltip. A press is the
/// button's, not the handle's.
final class _HandleButtons extends StatefulWidget {
  const _HandleButtons({
    required this.name,
    required this.fill,
    required this.words,
    required this.buttons,
  });

  final String name;
  final Color fill;
  final Color words;
  final List<HandleButton> buttons;

  /// How much of its words' colour a sign wears, the rest the fill's.
  static const quiet = 0.8;

  @override
  State<_HandleButtons> createState() => _HandleButtonsState();
}

final class _HandleButtonsState extends State<_HandleButtons> {
  /// The button under the pointer.
  String? _held;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [for (final button in widget.buttons) _button(button)],
  );

  Widget _button(HandleButton button) {
    final held = button.key == _held;
    final key = '${widget.name}-button-${button.key}';
    return Tooltip(
      message: button.tip,
      child: MouseRegion(
        key: Key(key),
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _held = button.key),
        onExit: (_) => setState(() {
          if (_held == button.key) _held = null;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          supportedDevices: drawerPressDevices,
          onTap: button.onPressed,
          child: Container(
            height: DrawerLine.handleHeight,
            padding: const EdgeInsets.symmetric(horizontal: 1),
            decoration: held
                ? BoxDecoration(
                    color: DrawerLine.brighter(widget.fill),
                    borderRadius: smallButtonCorners,
                  )
                : null,
            alignment: Alignment.center,
            child: Icon(
              button.icon,
              key: Key('$key-sign'),
              size: DrawerLine.handleHeight - 2,
              color: held
                  ? widget.words
                  : Color.lerp(widget.fill, widget.words, _HandleButtons.quiet),
            ),
          ),
        ),
      ),
    );
  }
}

/// Choices hanging from a line, one of them chosen: History's filters,
/// «вся переписка / только сводка сессии / только задачи сессии», «промпты
/// четвёртым фильтром» (the owner, 2026-11-16). A tab as a handle is,
/// rounded on the side away from its line, the bottom: they hang from the
/// line under History's header over its page, «переверни вкладки верх
/// ногами, что бы они были направлены в беседу» (the owner's task 225,
/// 2026-12-08); they stood on it, round at the top, from «переверни кнопки
/// фильтров, нижнюю линию убери» (2026-11-28) till then. A word a choice:
/// the chosen one on the handle's fill, the line's colour, the others on a
/// muted one, the fill mixed into the [ground], solid all: «сейчас вкладки
/// фильтров полупрозрачные и их плохо видно, на фоне текста консоли. сделай
/// непрозрачные, но приглушённым цветом» (the owner, 2026-11-16). Each
/// brighter under the pointer; a press chooses. Its keys are
/// `<name>-<choice>`, the chosen one's words `<name>-chosen`.
final class DrawerChoice extends StatefulWidget {
  const DrawerChoice({
    super.key,
    required this.name,
    required this.colours,
    required this.choices,
    required this.chosen,
    required this.ground,
    this.menu,
    required this.onChoose,
  });

  final String name;
  final DrawerLineColours colours;

  /// A quiet line in [colours] on [ground]: the chosen choice's ground, as
  /// the line their own over the choices was, «линию над фильтрами сделай
  /// тусклее, как фон выделенной вкладки» (the owner, 2026-11-26), until
  /// «переверни кнопки фильтров, нижнюю линию убери» (2026-11-28) stood them
  /// on the strip's line; the line under History's header, which they hang
  /// from since the owner's task 225.
  static Color lineOf(DrawerLineColours colours, Color ground) =>
      Color.alphaBlend(colours.fill, ground.withValues(alpha: 1));

  /// The ground their fill is mixed into: History's header's, the line's
  /// they hang from ([lineOf]), so that the chosen one is of a piece with
  /// it. Not the page's they hang over: the chosen one would part from the
  /// line by a shade.
  final Color ground;

  /// Each choice's key and word, in their order along the line.
  final List<({String key, String label})> choices;

  /// The key of the choice chosen.
  final String chosen;

  /// The menu the right button opens on it, as [DrawerLine.menu].
  final DrawerMenuBuilder? menu;

  final ValueChanged<String> onChoose;

  /// How much of the handle's fill a choice not chosen wears, the rest the
  /// ground's.
  static const paleFill = 0.45;

  /// How much of the handle's words' colour its word wears, the rest its
  /// fill's.
  static const paleWords = 0.75;

  @override
  State<DrawerChoice> createState() => _DrawerChoiceState();
}

final class _DrawerChoiceState extends State<DrawerChoice> {
  /// The choice under the pointer.
  String? _held;

  final _menu = GlobalKey<_HandleMenuState>();

  /// The press under way asked for the menu, as [_DrawerLineState]'s.
  var _menuPress = false;

  @override
  Widget build(BuildContext context) {
    final colours = widget.colours;
    const round = Radius.circular(5);
    return _HandleMenu(
      key: _menu,
      menu: widget.menu,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(bottom: round),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final choice in widget.choices)
              _choice(
                colours,
                choice.key,
                chosen: choice.key == widget.chosen,
                onPressed: () => widget.onChoose(choice.key),
                child: (words) => Text(
                  choice.label,
                  key: choice.key == widget.chosen
                      ? Key('${widget.name}-chosen')
                      : null,
                  style: DrawerLine.wordStyle.copyWith(
                    color: words,
                    fontWeight: choice.key == widget.chosen
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// A tab [chosen] or not, [child] drawn in its words' colour; a press
  /// on one not chosen is [onPressed].
  Widget _choice(
    DrawerLineColours colours,
    String key, {
    required bool chosen,
    required VoidCallback onPressed,
    required Widget Function(Color words) child,
  }) {
    final held = key == _held;
    final under = widget.ground.withValues(alpha: 1);
    final solid = Color.alphaBlend(colours.fill, under);
    final ground = chosen
        ? solid
        : Color.lerp(under, solid, DrawerChoice.paleFill)!;
    final fill = held ? DrawerLine.brighter(ground) : ground;
    final words = chosen || held
        ? Color.alphaBlend(colours.words, fill)
        : Color.lerp(
            fill,
            Color.alphaBlend(colours.words, fill),
            DrawerChoice.paleWords,
          )!;
    return MouseRegion(
      key: Key('${widget.name}-$key'),
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _held = key),
      onExit: (_) => setState(() {
        if (_held == key) _held = null;
      }),
      child: Listener(
        onPointerDown: (event) => _menuPress = _asksMenu(event, _menu),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          supportedDevices: drawerPressDevices,
          onTap: () {
            if (!_menuPress && !chosen) onPressed();
          },
          child: Container(
            height: DrawerLine.handleHeight,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            color: fill,
            alignment: Alignment.center,
            child: child(words),
          ),
        ),
      ),
    );
  }
}

/// A button in a drawer's handle ([DrawerLine.buttons]) or on History's tab
/// over the whole console: its key, its sign, what its tooltip says, and
/// its press.
typedef HandleButton = ({
  String key,
  IconData icon,
  String tip,
  VoidCallback onPressed,
});

/// What presses and drags a handle: every pointer but the trackpad's pan.
const drawerPressDevices = {
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

/// Whether [down] asks for the handle's menu, and opens it where it was
/// pressed: the right button, or a click with Control, as in every Mac
/// app. Such a press is the menu's alone: «правая кнопка на Истории
/// и Терминале показывает меню и открывает бокс. не надо открывать» (the
/// owner, 2026-11-13). With no menu a click with Control is a click.
bool _asksMenu(PointerDownEvent down, GlobalKey<_HandleMenuState> menu) {
  final secondary = down.buttons == kSecondaryMouseButton;
  final control =
      down.buttons == kPrimaryMouseButton &&
      HardwareKeyboard.instance.isControlPressed;
  if (!secondary && !control) return false;
  final opened = menu.currentState?.open(down.position) ?? false;
  return secondary || opened;
}

/// The menu of a handle, opened by the right button where it was pressed;
/// with no [menu], only [child].
final class _HandleMenu extends StatefulWidget {
  const _HandleMenu({super.key, required this.menu, required this.child});

  final DrawerMenuBuilder? menu;
  final Widget child;

  @override
  State<_HandleMenu> createState() => _HandleMenuState();
}

final class _HandleMenuState extends State<_HandleMenu> {
  final _controller = MenuController();

  /// Opens the menu at [global], a point on the screen; whether there was
  /// one to open.
  bool open(Offset global) {
    if (widget.menu == null) return false;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    _controller.open(position: box.globalToLocal(global));
    return true;
  }

  /// Esc closes the menu wherever the focus is: the console the owner was
  /// typing in keeps it, and would take Esc for itself.
  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_controller.isOpen) {
      return false;
    }
    _controller.close();
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_escape);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final menu = widget.menu;
    if (menu == null) return widget.child;
    return MenuAnchor(
      controller: _controller,
      style: panelMenuStyle(Theme.of(context)),
      onOpen: () => HardwareKeyboard.instance.addHandler(_escape),
      onClose: () => HardwareKeyboard.instance.removeHandler(_escape),
      menuChildren: WindowSized.all(menu(context, _controller.close)),
      child: widget.child,
    );
  }
}

/// A press area with a handle's menu ([DrawerLine.menu]), for a widget of
/// another kind that stands for a drawer: History's tab over the centre.
/// The right button, or a click with Control, opens [menu] where it was
/// pressed and is no press: [builder] gets the press to hand on, which
/// calls [onPressed] for the others.
final class DrawerMenuArea extends StatefulWidget {
  const DrawerMenuArea({
    super.key,
    required this.menu,
    required this.onPressed,
    required this.builder,
  });

  final DrawerMenuBuilder? menu;
  final VoidCallback onPressed;
  final Widget Function(BuildContext context, VoidCallback onPressed) builder;

  @override
  State<DrawerMenuArea> createState() => _DrawerMenuAreaState();
}

final class _DrawerMenuAreaState extends State<DrawerMenuArea> {
  final _menu = GlobalKey<_HandleMenuState>();

  /// The press under way asked for the menu, as [_DrawerLineState]'s.
  var _menuPress = false;

  @override
  Widget build(BuildContext context) => _HandleMenu(
    key: _menu,
    menu: widget.menu,
    child: Listener(
      onPointerDown: (event) => _menuPress = _asksMenu(event, _menu),
      child: widget.builder(context, () {
        if (!_menuPress) widget.onPressed();
      }),
    ),
  );
}
