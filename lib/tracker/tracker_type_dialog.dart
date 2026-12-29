/// The window's «New type» of the project's page (task 534) and «Sign and
/// colour…» of a type there and of a task's «Type ▾» (task 424, step 12 of
/// `docs/records/2026-12-21-types-in-own-files-plan.md`; «Как заводится
/// новый тип» and «Знак и цвет» of
/// `docs/records/2026-12-19-types-in-own-files-design.md`): one dialog for
/// both, its sign of the app's set or an own icon, its colour of the
/// palette of sections, and for a new type its name, the key under it, and
/// its base. The helper writes the files (`new_type`, `type_look`); a
/// refusal is said in the dialog, which stays open.
library;

import 'dart:async';
import 'dart:io' show File, FileSystemEntityType;

import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/app_dialog.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_menu.dart' show panelMenuItemStyle, panelMenuStyle;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart';
import '../shared/button_shape.dart' show smallButtonCorners;
import '../shared/sign_beside.dart';
import '../shared/window_measure.dart';
import 'tracker_book.dart';
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerRefusalReason, trackerRefusalSaid;
import 'tracker_row_parts.dart'
    show TrackerTypeGlyph, trackerTypeLook, trackerTypeName, trackerTypeSigns;
import 'tracker_slug.dart';

/// One `tracker_workflow` request of a project's types: [action]
/// `new_type` or `type_look` with its [fields]; answers the files after it
/// and the file of the type (`path`). Refusals are thrown as
/// `HelperProtocolException`.
typedef TrackerTypeCall = Future<TrackerWorkflowState> Function(
  String action,
  Map<String, Object?> fields,
);

/// What the dialogs of a project's types reach: the helper ([call]), the
/// panel an own icon is picked in ([chooseFile]), open on [startingAt],
/// none where no file can be picked, and the editor a new type's file is
/// opened in ([editFile]), none where nothing can, as after «Extend for
/// this project».
final class TrackerTypeAccess {
  const TrackerTypeAccess({
    required this.call,
    this.chooseFile,
    this.startingAt = '',
    this.editFile,
  });

  /// [project]'s types through [book]: its panel of a file, open on the
  /// project.
  factory TrackerTypeAccess.of(
    TrackerBook book,
    String project, {
    Future<void> Function(String path)? editFile,
  }) => TrackerTypeAccess(
    call: (action, fields) => book.workflow(project, action, fields: fields),
    chooseFile: book.chooseFile,
    startingAt: project,
    editFile: editFile,
  );

  final TrackerTypeCall call;
  final Future<String?> Function(String startingAt)? chooseFile;
  final String startingAt;
  final Future<void> Function(String path)? editFile;
}

/// «New type…»: the dialog of a new type of [workflow]'s project; once the
/// helper made it, its file opens to be edited. A project with no type at
/// all has it too: so its first type is made.
Future<void> showTrackerNewTypeDialog(
  BuildContext context, {
  required TrackerWorkflowRef? workflow,
  required TrackerTypeAccess access,
}) => showAppDialog<bool>(
  dialog: ActOf.newType,
  context: context,
  builder: (context) =>
      TrackerTypeDialog(workflow: workflow, access: access, type: null),
);

/// «Sign and colour…» of the type [type] of [workflow]'s project: the same
/// choice of a sign and a colour, first the file's own, and one it takes
/// from below as left out ([TrackerTypeInfo.inherited]).
Future<void> showTrackerTypeLookDialog(
  BuildContext context, {
  required TrackerWorkflowRef workflow,
  required TrackerTypeKey type,
  required TrackerTypeAccess access,
}) => showAppDialog<bool>(
  dialog: ActOf.typeLook,
  context: context,
  builder: (context) =>
      TrackerTypeDialog(workflow: workflow, access: access, type: type),
);

/// The most characters a type's name has, as the helper's
/// `TrackerWorkflow.longestName`.
const trackerTypeNameLongest = 60;

/// Whether the helper takes [name], trimmed, as a type's name
/// (`TrackerTypeFileText.nameProblem`): not empty, up to
/// [trackerTypeNameLongest] characters, one line, no braces and no comment.
bool trackerTypeNameFits(String name) =>
    name.isNotEmpty &&
    name.characters.length <= trackerTypeNameLongest &&
    !name.contains(_control) &&
    !name.contains('{') &&
    !name.contains('}') &&
    !name.contains('<!--') &&
    !name.contains('-->');

final _control = RegExp('[\\x00-\\x1F\\x7F-\\x9F]');

/// The key a new type named [name] gets, as the helper makes it
/// (`TrackerSlug.make` of the trimmed name); none for a name that gives
/// no key a type may take, or that does not do as a name.
TrackerTypeKey? trackerNewTypeKey(String name) {
  final trimmed = name.trim();
  if (!trackerTypeNameFits(trimmed)) return null;
  return TrackerTypeKey.fromWire(trackerSlug(trimmed));
}

/// The colours a type may wear: the first row of the palette of sections,
/// the helper's `TrackerTypeColours.names`.
final trackerTypeHues = [
  for (final hue in SectionHue.values)
    if (!hue.muted) hue,
];

/// The sign a type's file gives it: none (the default circle of a full
/// file, the base's of an addition), a sign of the set by its word, or an
/// own icon by its file, picked or kept.
sealed class _Sign {
  const _Sign();
}

final class _NoSign extends _Sign {
  const _NoSign();
}

final class _SetSign extends _Sign {
  const _SetSign(this.word);
  final String word;
}

final class _OwnIcon extends _Sign {
  const _OwnIcon(this.icon);
  final TrackerTypeIcon icon;
}

/// The dialog of a new type ([type] none) or of the sign and colour of
/// [type]. The choice of «As the base's» stands where the type's file is an
/// addition (the type's [TrackerTypeInfo.base]), or a new type has a base:
/// its sign or colour is then left out of the file. What a sign or colour
/// left out gives is drawn as the helper says the type would take it
/// ([TrackerTypeInfo.inherited]), a new type's as its base's. Keys:
/// `tracker-type-name`, `tracker-type-key`, `tracker-type-base` and its
/// items `tracker-type-base-none`, `tracker-type-base-<key>`, the cells
/// `tracker-type-sign-<word>`, `tracker-type-sign-default`,
/// `tracker-type-sign-base`, `tracker-type-sign-own`, the button
/// `tracker-type-icon`, the cells `tracker-type-colour-<hue>`,
/// `tracker-type-colour-base`, the line `tracker-type-refused` and the
/// button `tracker-type-save`.
class TrackerTypeDialog extends StatefulWidget {
  const TrackerTypeDialog({
    super.key,
    required this.workflow,
    required this.access,
    required this.type,
  });

  final TrackerWorkflowRef? workflow;
  final TrackerTypeAccess access;
  final TrackerTypeKey? type;

  @override
  State<TrackerTypeDialog> createState() => _TrackerTypeDialogState();
}

class _TrackerTypeDialogState extends State<TrackerTypeDialog> {
  final _name = TextEditingController();
  final _baseMenu = MenuController();

  /// A new type's base; none for one from scratch.
  TrackerTypeKey? _base;
  _Sign _sign = const _NoSign();

  /// None for one the file leaves out: the base's, or the default.
  SectionHue? _hue = SectionHue.grey;

  bool _sending = false;

  /// The words of the last refusal.
  String? _refused;

  /// The type was made, and its file did not open: «Close» alone stays.
  bool _made = false;

  TrackerTypeInfo? get _info => switch (widget.type) {
    final type? => widget.workflow?.type(type),
    null => null,
  };

  /// Whether a sign or colour may be left to the base.
  bool get _hasBase =>
      widget.type == null ? _base != null : _info?.base != null;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    if (_info case final info?) {
      // A sign or colour the file leaves out stays out, so that a change of
      // the other does not write it in (review 12 of task 424); one the
      // file names stays in, though it says what the base does (review of
      // task 424, round 2, finding 4). A helper that says no tags of the
      // file leaves out one that is the look the type would take with its
      // tags off; one of before says no such look either: both are the
      // file's then.
      final inherited = info.inherited;
      final own = info.ownTags;
      final sign = _signOf(info.sign, info.icon);
      final signOwn =
          own?.contains('sign') ??
          !(inherited != null &&
              _sameSign(sign, _signOf(inherited.sign, inherited.icon)));
      _sign = signOwn ? sign : const _NoSign();
      final hueOwn =
          own?.contains('colour') ??
          !(inherited != null && info.hue == inherited.hue);
      _hue = hueOwn ? info.hue : null;
    }
  }

  /// The choice a look of [sign] and [icon] is.
  static _Sign _signOf(String? sign, TrackerTypeIcon? icon) => switch (icon) {
    final icon? => _OwnIcon(icon),
    null when trackerTypeSigns.containsKey(sign) => _SetSign(sign!),
    null => const _NoSign(),
  };

  static bool _sameSign(_Sign a, _Sign b) => switch ((a, b)) {
    (_NoSign(), _NoSign()) => true,
    (_SetSign(word: final one), _SetSign(word: final other)) => one == other,
    (_OwnIcon(icon: final one), _OwnIcon(icon: final other)) =>
      one.path == other.path,
    _ => false,
  };

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// The key the name gives, for a new type.
  TrackerTypeKey? get _key => trackerNewTypeKey(_name.text);

  /// Whether the project has a type of the key already, as the helper
  /// refuses it (`newTrackerType`): a key of the list no file gives is
  /// free, its file is to be made ([TrackerTypeInfo.missing]).
  bool get _taken => switch (_key) {
    final key? => widget.workflow?.type(key)?.missing == false,
    null => false,
  };

  bool get _ready =>
      !_sending && !_made && (widget.type != null || (_key != null && !_taken));

  /// The look the file gives with its sign and colour left out: a new
  /// type's base's; the one the helper says a type would take
  /// ([TrackerTypeInfo.inherited]), which is not its base's where the
  /// project has no file of it, as the standard bug's over the feature.
  /// The default circle in grey without either.
  ({String? sign, TrackerTypeIcon? icon, SectionHue hue}) get _inheritedLook {
    const none = (sign: null, icon: null, hue: SectionHue.grey);
    final workflow = widget.workflow;
    if (widget.type == null) {
      final base = _base;
      if (base == null || workflow?.type(base) == null) return none;
      final look = trackerTypeLook(workflow, base);
      return (sign: _wordOf(look.sign), icon: look.icon, hue: look.hue);
    }
    return switch (_info?.inherited) {
      final look? => (sign: look.sign, icon: look.icon, hue: look.hue),
      null => none,
    };
  }

  /// A list of one type, the look chosen, for [TrackerTypeGlyph] to draw.
  TrackerWorkflowRef get _preview {
    final inherited = _inheritedLook;
    final (String? sign, TrackerTypeIcon? icon) = switch (_sign) {
      _SetSign(:final word) => (word, null),
      _OwnIcon(:final icon) => (null, icon),
      _NoSign() => (inherited.sign, inherited.icon),
    };
    return _oneType(sign, icon, _hue ?? inherited.hue);
  }

  /// A list of one type of [sign], [icon] and [hue], for
  /// [TrackerTypeGlyph] to draw.
  static TrackerWorkflowRef _oneType(
    String? sign,
    TrackerTypeIcon? icon,
    SectionHue hue,
  ) => TrackerWorkflowRef(
    origin: 'project',
    types: [
      TrackerTypeInfo(
        key: _previewKey,
        name: '',
        sign: sign,
        icon: icon,
        hue: hue,
      ),
    ],
  );

  /// Picks a file to be the type's own icon; one the panel names is drawn
  /// as it is now, before the helper checks it.
  Future<void> _pickIcon() async {
    final choose = widget.access.chooseFile;
    if (choose == null) return;
    final path = await choose(widget.access.startingAt);
    if (path == null || !mounted) return;
    final stat = File(path).statSync();
    setState(() {
      _sign = _OwnIcon(
        TrackerTypeIcon(
          path: path,
          size: stat.type == FileSystemEntityType.notFound ? 0 : stat.size,
          modified: stat.modified.microsecondsSinceEpoch / 1e6,
        ),
      );
    });
  }

  /// The fields of the request: what the file is to say, a sign or colour
  /// left to the base left out.
  Map<String, Object?> get _fields => {
    if (widget.type case final type?)
      'key': type.key
    else ...{
      'name': _name.text.trim(),
      'base': ?_base?.key,
    },
    ...switch (_sign) {
      _SetSign(:final word) => {'sign': word},
      _OwnIcon(:final icon) => {'icon': icon.path},
      _NoSign() => const {},
    },
    'colour': ?_hue?.name,
  };

  Future<void> _send() async {
    if (!_ready) return;
    final words = AppLocalizations.of(context)!;
    setState(() {
      _sending = true;
      _refused = null;
    });
    final TrackerWorkflowState state;
    try {
      state = await widget.access.call(
        widget.type == null ? 'new_type' : 'type_look',
        _fields,
      );
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _sending = false;
          _refused = trackerRefusalSaid(words, error);
        });
      }
      return;
    }
    if (!mounted) return;
    final edit = widget.access.editFile;
    final path = state.path;
    // A new type's file opens to be edited, as after «Extend for this
    // project»; the type is made whether it opens or not.
    if (widget.type == null && edit != null && path != null) {
      try {
        await edit(path);
      } on Object catch (error) {
        if (mounted) {
          setState(() {
            _sending = false;
            _made = true;
            _refused = words.trackerWorkflowOpenFailed(
              trackerRefusalReason(words, error),
            );
          });
        }
        return;
      }
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final error = small?.copyWith(color: theme.colorScheme.error);
    final workflow = widget.workflow;
    final type = widget.type;
    final brightness = theme.brightness;
    final inherited = _inheritedLook;
    final hue = _hue ?? inherited.hue;
    final colour = sectionHueColour(hue, brightness);
    final busy = _sending || _made;
    void choose(_Sign sign) => setState(() => _sign = sign);

    final name = _name.text.trim();
    final key = _key;
    final String? keyLine;
    final bool keyWrong;
    if (type != null || name.isEmpty) {
      (keyLine, keyWrong) = (null, false);
    } else if (key == null) {
      (keyLine, keyWrong) = (words.trackerTypeBadName, true);
    } else if (_taken) {
      (keyLine, keyWrong) = (words.trackerTypeTaken(key.key), true);
    } else {
      (keyLine, keyWrong) = (words.trackerTypeKeyLine(key.key), false);
    }

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(text, style: small),
    );

    final signs = <Widget>[
      TrackerTypeChoiceCell(
        key: ValueKey(
          _hasBase ? 'tracker-type-sign-base' : 'tracker-type-sign-default',
        ),
        chosen: _sign is _NoSign,
        tooltip: _hasBase
            ? words.trackerTypeAsBase
            : words.trackerTypeDefaultSign,
        act: const Act(OwnerAction.workflowPress, what: ActOf.typeSign),
        onPressed: busy ? null : () => choose(const _NoSign()),
        // The default of a full file: the sign it would take, the circle
        // of an own type, the standard feature's of a task heading.
        child: _hasBase
            ? Text(words.trackerTypeAsBase, style: small)
            : TrackerTypeGlyph(
                type: _previewKey,
                workflow: _oneType(inherited.sign, inherited.icon, hue),
                size: 16,
                color: colour,
              ),
      ),
      for (final MapEntry(key: word, value: sign) in trackerTypeSigns.entries)
        TrackerTypeChoiceCell(
          key: ValueKey('tracker-type-sign-$word'),
          chosen: switch (_sign) {
            _SetSign(word: final chosen) => chosen == word,
            _ => false,
          },
          tooltip: word,
          act: const Act(OwnerAction.workflowPress, what: ActOf.typeSign),
          onPressed: busy ? null : () => choose(_SetSign(word)),
          child: AgentMark(sign, size: 16, color: colour),
        ),
      if (_sign case _OwnIcon(:final icon))
        TrackerTypeChoiceCell(
          key: const ValueKey('tracker-type-sign-own'),
          chosen: true,
          tooltip: words.trackerTypeOwnIconTip(icon.path.split('/').last),
          act: null,
          onPressed: null,
          child: TrackerTypeGlyph(
            type: _previewKey,
            workflow: _preview,
            size: 16,
          ),
        ),
    ];

    final hues = <Widget>[
      if (_hasBase)
        TrackerTypeChoiceCell(
          key: const ValueKey('tracker-type-colour-base'),
          chosen: _hue == null,
          tooltip: words.trackerTypeAsBase,
          act: const Act(
            OwnerAction.colourChoice,
            place: ActOf.type,
            on: false,
          ),
          onPressed: busy ? null : () => setState(() => _hue = null),
          child: Text(words.trackerTypeAsBase, style: small),
        ),
      for (final (each, on) in [
        // With no «as the base's» a colour left out is the one it gives.
        for (final each in trackerTypeHues)
          (each, _hue == each || (_hue == null && !_hasBase && each == hue)),
      ])
        TrackerTypeChoiceCell(
          key: ValueKey('tracker-type-colour-${each.name}'),
          chosen: on,
          tooltip: words.sectionHueName(each.name),
          act: Act(OwnerAction.colourChoice, place: ActOf.type, to: each),
          onPressed: busy ? null : () => setState(() => _hue = each),
          child: AgentMark(
            on ? AgentSign.swatchRing : AgentSign.swatch,
            size: 16,
            color: sectionHueColour(each, brightness),
          ),
        ),
    ];

    return AppDialog(
      title: switch (type) {
        final type? => words.trackerTypeLookTitle(
          trackerTypeName(words, workflow, type),
        ),
        null => words.trackerTypeNewTitle,
      },
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_made ? words.trackerWorkflowClose : words.stopCancel),
        ),
        if (!_made)
          FilledButton(
            key: const ValueKey('tracker-type-save'),
            onPressed: acted(
              Act(
                OwnerAction.workflowPress,
                what: type == null ? ActOf.newType : ActOf.typeLook,
                toType: type,
              ),
              _ready ? () => unawaited(_send()) : null,
            ),
            child: Text(
              type == null ? words.trackerTypeCreate : words.trackerTypeSave,
            ),
          ),
      ],
      children: [
        if (type == null) ...[
          TextField(
            key: const ValueKey('tracker-type-name'),
            controller: _name,
            autofocus: true,
            enabled: !busy,
            decoration: InputDecoration(hintText: words.trackerTypeNameHint),
            onSubmitted: (_) => unawaited(_send()),
          ),
          if (keyLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                keyLine,
                key: const ValueKey('tracker-type-key'),
                style: keyWrong ? error : small,
              ),
            ),
          const SizedBox(height: 8),
          _baseChoice(words, theme, busy),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            children: [
              TrackerTypeGlyph(
                key: const ValueKey('tracker-type-preview'),
                type: _previewKey,
                workflow: _preview,
                size: 28,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(switch (type) {
                  final type? => trackerTypeName(words, workflow, type),
                  null => name,
                }),
              ),
            ],
          ),
        ),
        label(words.trackerTypeSign),
        Wrap(spacing: 2, runSpacing: 2, children: signs),
        if (widget.access.chooseFile != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('tracker-type-icon'),
              onPressed: acted(
                const Act(OwnerAction.workflowPress, what: ActOf.chooseFile),
                busy ? null : () => unawaited(_pickIcon()),
              ),
              child: Text(words.trackerTypeOwnIcon),
            ),
          ),
        label(words.trackerTypeColour),
        Wrap(spacing: 2, runSpacing: 2, children: hues),
        if (_refused case final refused?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              refused,
              key: const ValueKey('tracker-type-refused'),
              style: error,
            ),
          ),
      ],
    );
  }

  /// «Base: … ▾» of a new type: from scratch, or one of the types its
  /// project offers, each with its sign.
  Widget _baseChoice(AppLocalizations words, ThemeData theme, bool busy) {
    final workflow = widget.workflow;
    final base = _base;
    void take(TrackerTypeKey? key) => setState(() {
      _base = key;
      // With no base a colour is the file's own.
      if (key == null) _hue ??= SectionHue.grey;
    });
    return Align(
      alignment: Alignment.centerLeft,
      child: MenuAnchor(
        controller: _baseMenu,
        style: panelMenuStyle(theme),
        menuChildren: WindowSized.all([
          MenuItemButton(
            key: const ValueKey('tracker-type-base-none'),
            style: panelMenuItemStyle(theme),
            onPressed: acted(
              const Act(OwnerAction.workflowPress, what: ActOf.typeBase),
              () => take(null),
            ),
            child: Text(words.trackerTypeBaseNone),
          ),
          for (final key in trackerTypeChoices(workflow))
            MenuItemButton(
              key: ValueKey('tracker-type-base-${key.key}'),
              style: panelMenuItemStyle(theme),
              leadingIcon: SignBeside(
                child: TrackerTypeGlyph(
                  type: key,
                  workflow: workflow,
                  size: 12,
                ),
              ),
              onPressed: acted(
                Act(
                  OwnerAction.workflowPress,
                  what: ActOf.typeBase,
                  toType: key,
                ),
                () => take(key),
              ),
              child: Text(trackerTypeName(words, workflow, key)),
            ),
        ]),
        builder: (context, menu, _) => TextButton(
          key: const ValueKey('tracker-type-base'),
          onPressed: busy
              ? null
              : () => menu.isOpen ? menu.close() : menu.open(),
          child: Text(
            words.trackerTypeBaseOf(switch (base) {
              final base? => trackerTypeName(words, workflow, base),
              null => words.trackerTypeBaseNone,
            }),
          ),
        ),
      ),
    );
  }
}

/// The key [TrackerTypeDialog]'s preview draws its look under.
final _previewKey = TrackerTypeKey.fromWire('preview')!;

/// The word of the set [sign] is named by; none for the default circle.
String? _wordOf(AgentSign sign) {
  for (final MapEntry(:key, :value) in trackerTypeSigns.entries) {
    if (value == sign) return key;
  }
  return null;
}

/// A choice of the dialog of a type: a sign, a colour, «As the base's»,
/// on a ground while it is [chosen]; [child] in a cell of its own, words
/// as wide as they are.
class TrackerTypeChoiceCell extends StatelessWidget {
  const TrackerTypeChoiceCell({
    super.key,
    required this.chosen,
    required this.tooltip,
    required this.act,
    required this.onPressed,
    required this.child,
  });

  final bool chosen;
  final String tooltip;

  /// What a press is in the journal ([acted]).
  final Act? act;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: acted(act, onPressed),
        borderRadius: smallButtonCorners,
        child: Container(
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: chosen
                ? theme.colorScheme.primary.withValues(alpha: 0.2)
                : null,
            borderRadius: smallButtonCorners,
            border: Border.all(
              color: chosen ? theme.colorScheme.primary : Colors.transparent,
            ),
          ),
          // As wide as its sign: an `alignment` would take the whole row.
          child: Align(widthFactor: 1, heightFactor: 1, child: child),
        ),
      ),
    );
  }
}
