import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../console/console_link.dart';
import '../core/native/native_control.dart';
import '../shared/dialogs/code_editor_dialog.dart';
import 'window_controller.dart';
import 'window_layout.dart';

/// The code editors this Mac has, and the one a folder or a file is opened
/// with: the owner's word of 2026-10-24, «если редакторов несколько можно
/// запускать окно выбора с кнопкой "Запомнить выбор". в настройках можно
/// сменить».
///
/// None, and there is nothing to open with. One is opened with straight
/// away. Of several, the one remembered in the window's layout, while it is
/// still on the Mac; otherwise the owner is asked, and his choice is
/// remembered when he ticks it.
final class CodeEditors extends ChangeNotifier {
  CodeEditors({
    required this._remembered,
    required this._remember,
    required this._find,
    required this._open,
    this._ask = showCodeEditorChoice,
  });

  /// Through the host's `CodeEditors`.
  factory CodeEditors.native(WindowController window, NativeControl native) {
    final editors = CodeEditors(
      remembered: () => window.layout.codeEditor,
      remember: window.setCodeEditor,
      find: native.codeEditors,
      open: (editor, path, {line, column}) =>
          native.openInCodeEditor(editor, path, line: line, column: column),
    );
    // A session or a hand in the settings file may choose it too (task 561).
    window
        .watch((layout) => layout.codeEditor)
        .addListener(editors._chosenElsewhere);
    return editors;
  }

  void _chosenElsewhere() {
    if (!_gone) notifyListeners();
  }

  var _gone = false;

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }

  /// No editor at all: where nothing asks the host, as in a case that does
  /// not look at editors.
  static final none = CodeEditors(
    remembered: () => null,
    remember: (_) {},
    find: () async => const [],
    open: (_, _, {line, column}) async => false,
  );

  /// The editor the window's layout remembers, by its scheme
  /// ([WindowLayout.codeEditor]), and the way to change it.
  final String? Function() _remembered;
  final void Function(String? id) _remember;
  final Future<List<CodeEditor>> Function() _find;
  final Future<bool> Function(
    CodeEditor editor,
    String path, {
    int? line,
    int? column,
  })
  _open;
  final Future<CodeEditorChoice?> Function(
    BuildContext context,
    List<CodeEditor> editors,
  )
  _ask;

  List<CodeEditor> _installed = const [];

  /// The editors the host last found, in the order it offers them.
  List<CodeEditor> get installed => _installed;

  /// The remembered editor, while the Mac still has it.
  CodeEditor? get chosen {
    final id = _remembered();
    return _installed.where((editor) => editor.id == id).firstOrNull;
  }

  /// What a press opens with without asking: the remembered editor, or the
  /// only one there is. Nothing when the owner would be asked, or when there
  /// is no editor at all.
  CodeEditor? get without =>
      chosen ?? (_installed.length == 1 ? _installed.single : null);

  /// [id] to open with from now on, or nothing to be asked: Settings.
  void choose(String? id) {
    _remember(id);
    notifyListeners();
  }

  /// Asks the host again. An editor installed or removed while the app runs
  /// is found at the next press, and on the next look at Settings.
  Future<void> refresh() async {
    final found = await _find().catchError((Object _) => _installed);
    if (listEquals(found, _installed)) return;
    _installed = List.unmodifiable(found);
    notifyListeners();
  }

  /// Opens [path], absolute, at [line] and [column] when given: with the
  /// editor that needs no asking, or with the one the owner picks. False
  /// when nothing was opened — no editor, the choice put aside, or the host
  /// could not.
  Future<bool> open(
    BuildContext context,
    String path, {
    int? line,
    int? column,
  }) async {
    await refresh();
    var editor = without;
    if (editor == null && _installed.length > 1) {
      if (!context.mounted) return false;
      final choice = await _ask(context, _installed);
      if (choice == null) return false;
      if (choice.remember) choose(choice.editor.id);
      editor = choice.editor;
    }
    if (editor == null) return false;
    return _open(editor, path, line: line, column: column);
  }
}

/// The code editor of a Cmd-click on a file in a console: the window's
/// [CodeEditors], its questions over the window's [_context]. See
/// `docs/records/2026-10-24-open-in-editor-design.md`.
final class CodeEditorForConsole implements ConsoleFileEditor {
  CodeEditorForConsole(
    this._editors, {
    required this._isText,
    required this._context,
    this._ask = showOutsideFileQuestion,
  });

  final CodeEditors _editors;
  final Future<bool> Function(String path) _isText;

  /// The window's, while it is up.
  final BuildContext? Function() _context;
  final Future<bool?> Function(BuildContext context, String path) _ask;

  /// The Mac is asked for its editors first: with none, the file is not
  /// read at all.
  @override
  Future<bool> takes(String path) async {
    await _editors.refresh();
    return _editors.installed.isNotEmpty && await _isText(path);
  }

  @override
  Future<void> edit(String path, {int? line, int? column}) async {
    final context = _context();
    if (context == null || !context.mounted) return;
    await _editors.open(context, path, line: line, column: column);
  }

  @override
  Future<bool?> askOutside(String path) async {
    final context = _context();
    if (context == null || !context.mounted) return null;
    return _ask(context, path);
  }
}
