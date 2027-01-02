// A field of a task's type on the bar of the task's tab (task 425,
// `docs/records/2026-12-22-type-fields-design.md`, «Карточка и вкладка» and
// «Правка каждого вида»): its kind's sign and its value, an empty one its
// sign and «+», the field's name and hint in the tip; a press opens its edit
// while the tab takes changes.
import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart'
    show panelMenuDivider, panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../shared/window_measure.dart';
import 'tracker_bar.dart';
import 'tracker_field_line.dart';
import 'tracker_fields.dart';
import 'tracker_task_view.dart' show trackerPlateField;

/// The sign of a field of [kind] on the bar: a day a calendar, a choice
/// a checklist, a line of text a comment (the plan's «Уточнения»).
AgentSign trackerFieldSign(TrackerFieldKind kind) => switch (kind) {
  TrackerFieldKind.date => AgentSign.calendar,
  TrackerFieldKind.choice || TrackerFieldKind.choices => AgentSign.checklist,
  TrackerFieldKind.text => AgentSign.comment,
};

/// [field] on the bar, its value [reading] (none for an empty one) in [look],
/// keyed `tracker-task-field-<key>`. With [onSet] a press opens its edit,
/// which gives it the value to write as the helper takes it: a day
/// `YYYY-MM-DD`, an option's key, a list of them for `choices`, a line of
/// text, or null to take the value away. Without, it only shows. A text's
/// edit goes to [onWords] when given, with the words the field opened with
/// beside, none for an empty one: the value the owner saw, which a session
/// may have changed meanwhile (review of task 425, finding 2).
///
/// A date opens a month's calendar with «Remove the date» under it
/// (`<key>-calendar`, `<key>-clear`); a choice its options, the one chosen
/// ticked, and «None» (`<key>-to-<option>`, `<key>-none`); `choices` its
/// options with ticks, a press not closing the menu, as the funnel's; text
/// a field in its place (`<key>-words`), Enter and leaving it sending,
/// Esc letting it go. An option the value names that the type's file no
/// longer has stands in the menu after a warning (`<key>-stale-<word>`)
/// and takes no press: the next tick goes without it (the plan's review
/// focus, 5).
class TrackerBarField extends StatefulWidget {
  const TrackerBarField({
    super.key,
    required this.field,
    required this.reading,
    required this.look,
    required this.narrow,
    this.onSet,
    this.onWords,
    this.onAddress,
    this.closed = false,
  });

  final TrackerTypeFieldDecl field;
  final TrackerFieldReading? reading;
  final TrackerBarLook look;
  final bool narrow;
  final ValueChanged<Object?>? onSet;
  final void Function(String? text, String? opened)? onWords;

  /// Opens a page of the web the value links (task 492): a press on the link
  /// opens it, one beside it the edit, and a pencil after the value stands
  /// for a value of links alone. None, the value is no link.
  final ValueChanged<Uri>? onAddress;

  /// See [TrackerFieldLine.closed].
  final bool closed;

  @override
  State<TrackerBarField> createState() => _TrackerBarFieldState();
}

class _TrackerBarFieldState extends State<TrackerBarField> {
  final _menu = MenuController();
  final _words = TextEditingController();
  late final _focus = FocusNode(
    debugLabel: 'tracker-task-field',
    onKeyEvent: _key,
  )..addListener(_focusChanged);

  /// Whether the field of a text stands in the button's place.
  var _typing = false;

  /// The text the field opened with: left as it was, it sends nothing.
  var _opened = '';

  /// Esc let the field go: its words go nowhere.
  var _escaped = false;

  String get _prefix => 'tracker-task-field-${widget.field.key}';

  @override
  void dispose() {
    _words.dispose();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _escaped = true;
    node.unfocus();
    return KeyEventResult.handled;
  }

  void _focusChanged() {
    if (_focus.hasFocus || !_typing) return;
    if (!_escaped) _sendWords();
    if (mounted) setState(() => _typing = false);
  }

  void _openWords() {
    _words.text = _opened = switch (widget.reading) {
      TrackerFieldText(:final text) => text,
      TrackerFieldBad(:final raw) => raw,
      _ => '',
    };
    _escaped = false;
    setState(() => _typing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _typing) _focus.requestFocus();
    });
  }

  /// Sends the words of the field, its ends trimmed, none taking the value
  /// away, over the words it opened with; nothing for those words.
  void _sendWords() {
    final text = _words.text.trim();
    if (text == _opened.trim()) return;
    final value = text.isEmpty ? null : text;
    if (widget.onWords case final onWords?) {
      onWords(value, _opened.isEmpty ? null : _opened);
    } else {
      widget.onSet?.call(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final field = widget.field;
    final look = widget.look;
    final onSet = widget.onSet;
    if (_typing && onSet != null) return _wordsField(words);
    final reading = widget.reading;
    final tip = [
      if (reading == null && onSet != null)
        words.trackerFieldAdd(field.name)
      else
        field.name,
      if (reading case TrackerFieldBad(:final problem))
        words.trackerFieldProblem(problem),
      if (field.hint.isNotEmpty) field.hint,
    ].join('\n');
    Widget button(VoidCallback? onTap, {bool lit = false, bool menu = false}) =>
        TrackerBarButton(
          key: ValueKey(_prefix),
          tip: tip,
          menu: menu && reading != null,
          lit: lit,
          quiet: look.quiet,
          grows: onSet == null && _linked(words, reading) != null,
          onTap: onTap,
          children: [
            AgentMark(
              trackerFieldSign(field.kind),
              size: 11,
              color: look.quiet,
            ),
            const SizedBox(width: 4),
            ..._value(words, reading),
          ],
        );
    if (onSet == null) return button(null);
    if (field.kind == TrackerFieldKind.text) return button(_openWords);
    final theme = Theme.of(context);
    return MenuAnchor(
      controller: _menu,
      style: panelMenuStyle(theme),
      menuChildren: WindowSized.all(switch (field.kind) {
        TrackerFieldKind.date => _calendar(words, theme, onSet),
        TrackerFieldKind.choice => _options(words, theme, onSet, many: false),
        TrackerFieldKind.choices => _options(words, theme, onSet, many: true),
        TrackerFieldKind.text => const [],
      }),
      builder: (context, menu, _) => button(
        () => menu.isOpen ? menu.close() : menu.open(),
        lit: menu.isOpen,
        menu: true,
      ),
    );
  }

  /// The value [reading] as shown, when it has links to open; else none.
  String? _linked(AppLocalizations words, TrackerFieldReading? reading) {
    if (reading == null || widget.onAddress == null) return null;
    final shown = _shown(words, reading);
    return trackerFieldLinks(widget.field, shown).isEmpty ? null : shown;
  }

  String _shown(AppLocalizations words, TrackerFieldReading reading) =>
      trackerFieldShown(
        widget.field,
        reading,
        locale: words.localeName,
        today: clock.now(),
      );

  /// The value on the button: a «+» for none, one that does not do as
  /// written after a warning, in the bar's quiet words.
  List<Widget> _value(AppLocalizations words, TrackerFieldReading? reading) {
    final look = widget.look;
    Widget text(String text, TextStyle style) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: widget.narrow ? 130 : 200),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
    return switch (reading) {
      null => [AgentMark(AgentSign.plus, size: 10, color: look.quiet)],
      TrackerFieldBad(:final raw) => [
        AgentMark(AgentSign.warning, size: 10, color: look.quiet),
        const SizedBox(width: 2),
        text(raw, look.value.copyWith(color: look.quiet)),
      ],
      _ => () {
        final shown = _linked(words, reading);
        if (shown == null) return [text(_shown(words, reading), look.value)];
        Widget line({int? maxLines}) => TrackerFieldLine(
          onAddress: widget.onAddress,
          closed: widget.closed,
          maxLines: maxLines,
          style: look.value,
          spans: (linked) => linked(widget.field, shown),
        );
        return [
          // On a tab that only shows, whole: an archived task has no card,
          // and a link cut off would open nowhere.
          if (widget.onSet == null)
            Flexible(child: line())
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: widget.narrow ? 130 : 200),
              child: line(maxLines: 1),
            ),
          if (widget.onSet != null) ...[
            const SizedBox(width: 4),
            AgentMark(
              AgentSign.pencil,
              key: ValueKey('$_prefix-pencil'),
              size: 10,
              color: look.quiet,
            ),
          ],
        ];
      }(),
    };
  }

  /// A month's calendar, the day set chosen, its first weekday the
  /// locale's ([CalendarDatePicker] asks [MaterialLocalizations]), and
  /// «Remove the date» under it.
  List<Widget> _calendar(
    AppLocalizations words,
    ThemeData theme,
    ValueChanged<Object?> onSet,
  ) {
    final first = DateTime(1900);
    final last = DateTime(2200, 12, 31);
    final day = switch (widget.reading) {
      TrackerFieldDay(:final year, :final month, :final day) => DateTime(
        year,
        month,
        day,
      ),
      _ => null,
    };
    final today = clock.now();
    return [
      // Its own scrolls, the months and the years: the menu's scrollbar
      // takes the primary controller, which one position only may hold.
      SizedBox(
        width: 280,
        height: 300,
        child: PrimaryScrollController.none(
          child: Builder(
            builder: (calendar) => CalendarDatePicker(
              key: ValueKey('$_prefix-calendar'),
              initialDate:
                  day != null && !day.isBefore(first) && !day.isAfter(last)
                  ? day
                  : null,
              currentDate: DateTime(today.year, today.month, today.day),
              firstDate: first,
              lastDate: last,
              onDateChanged: (chosen) {
                // A year chosen in the header's list calls back too, with
                // the day the calendar had or its month's first, while the
                // list still stands: it only turns the calendar to the year.
                if (_holdsYearPicker(calendar)) return;
                _menu.close();
                onSet(_dayOf(chosen));
              },
            ),
          ),
        ),
      ),
      panelMenuDivider(theme),
      MenuItemButton(
        key: ValueKey('$_prefix-clear'),
        style: panelMenuItemStyle(theme),
        leadingIcon: const AgentMark(AgentSign.cross, size: 10),
        onPressed: widget.reading == null ? null : () => onSet(null),
        child: Text(words.trackerFieldDateClear),
      ),
    ];
  }

  /// The options of a choice, the ones chosen ticked; [many] for
  /// `choices`, whose press ticks or unticks one and leaves the menu open,
  /// else «None» after them.
  List<Widget> _options(
    AppLocalizations words,
    ThemeData theme,
    ValueChanged<Object?> onSet, {
    required bool many,
  }) {
    final field = widget.field;
    final style = panelMenuItemStyle(theme);
    final reading = widget.reading;
    final (chosen, stale) = _chosen(reading);
    Widget tick(bool on) => on
        ? AgentMark(AgentSign.tick, size: 12, color: theme.colorScheme.primary)
        : const SizedBox(width: 12);
    void press(String key) {
      if (!many) {
        onSet(key);
        return;
      }
      final next = {...chosen};
      if (!next.remove(key)) next.add(key);
      final keys = [
        for (final option in field.options)
          if (next.contains(option.key)) option.key,
      ];
      onSet(keys.isEmpty ? null : keys);
    }

    return [
      for (final option in field.options)
        MenuItemButton(
          key: ValueKey('$_prefix-to-${option.key}'),
          style: style,
          closeOnActivate: !many,
          leadingIcon: tick(chosen.contains(option.key)),
          onPressed: !many && chosen.contains(option.key)
              ? null
              : () => press(option.key),
          child: Text(option.name),
        ),
      for (final word in stale)
        MenuItemButton(
          key: ValueKey('$_prefix-stale-$word'),
          style: style,
          leadingIcon: AgentMark(
            AgentSign.warning,
            size: 12,
            color: widget.look.quiet,
          ),
          onPressed: null,
          child: Text('$word · ${words.trackerFieldProblem('not_an_option')}'),
        ),
      if (!many) ...[
        panelMenuDivider(theme),
        MenuItemButton(
          key: ValueKey('$_prefix-none'),
          style: style,
          leadingIcon: tick(reading == null),
          onPressed: reading == null ? null : () => onSet(null),
          child: Text(words.trackerFieldNone),
        ),
      ],
    ];
  }

  /// The keys of the options [reading] chooses, and the words of it that
  /// no option of the field has any more: a value that does not do keeps
  /// the options it still names.
  (Set<String>, List<String>) _chosen(TrackerFieldReading? reading) {
    switch (reading) {
      case TrackerFieldChosen(:final keys):
        return ({...keys}, const []);
      case TrackerFieldBad(:final raw):
        final chosen = <String>{};
        final stale = <String>[];
        final words = widget.field.kind == TrackerFieldKind.choices
            ? raw.split(',')
            : [raw];
        for (final word in words.map((word) => word.trim())) {
          if (word.isEmpty) continue;
          if (widget.field.option(word) case final option?) {
            chosen.add(option.key);
          } else if (!stale.contains(word)) {
            stale.add(word);
          }
        }
        return (chosen, stale);
      default:
        return (const {}, const []);
    }
  }

  /// The field of a text in the button's place, framed as the tags' is,
  /// holding [trackerFieldLongestText] characters at most: the helper
  /// refuses a longer one.
  Widget _wordsField(AppLocalizations words) {
    final look = widget.look;
    return Container(
      width: widget.narrow ? 160 : 220,
      height: trackerBarHeight,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: look.field,
        border: Border.all(color: look.words),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          AgentMark(
            trackerFieldSign(widget.field.kind),
            size: 11,
            color: look.quiet,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: trackerPlateField(
              key: ValueKey('$_prefix-words'),
              controller: _words,
              focusNode: _focus,
              style: look.value,
              hint: widget.field.name,
              hintStyle: look.value.copyWith(color: look.quiet),
              cursor: look.loud,
              maxLength: trackerFieldLongestText,
              onSubmitted: (_) {
                _typing = false;
                _sendWords();
                setState(() {});
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether a [YearPicker] stands under [context]: a calendar's list of
/// years, open while the calendar answers a year chosen in it.
bool _holdsYearPicker(BuildContext context) {
  var found = false;
  void visit(Element element) {
    if (found) return;
    if (element.widget is YearPicker) {
      found = true;
    } else {
      element.visitChildren(visit);
    }
  }

  context.visitChildElements(visit);
  return found;
}

/// The day [moment] is on, `YYYY-MM-DD`, as a header keeps it.
String _dayOf(DateTime moment) =>
    '${'${moment.year}'.padLeft(4, '0')}-'
    '${'${moment.month}'.padLeft(2, '0')}-'
    '${'${moment.day}'.padLeft(2, '0')}';
