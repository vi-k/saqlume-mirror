import 'package:flutter/foundation.dart';

import '../model/sign_style.dart';
import 'native_control.dart' show MenuBarWords, ViewMenuLabels;

/// What the menu bar of the Mac shows, as the window tells it: on Linux the
/// window draws the bar itself from this (task 111, design §4). The calls
/// that set it are the ones the Mac host takes, `setMenuWords`,
/// `setTerminalMenuAvailable` and the rest; the host keeps an NSMenu there
/// and this model is not drawn.
class HostMenuState extends ChangeNotifier {
  String quit = '';
  ViewMenuLabels? view;
  MenuBarWords? bar;
  bool world = false;
  bool changes = false;
  bool terminal = false;
  SignStyle signStyle = SignStyle.robots;
  String? tracker;
  bool editor = false;
  bool finder = false;
  List<({String path, String title})> recent = const [];
  List<String> about = const [];

  void setWords({
    required String quit,
    required ViewMenuLabels view,
    MenuBarWords? bar,
  }) {
    this.quit = quit;
    this.view = view;
    if (bar != null) this.bar = bar;
    notifyListeners();
  }

  void setWorld(bool available) => _set(() => world = available);
  void setChanges(bool available) => _set(() => changes = available);
  void setTerminal(bool available) => _set(() => terminal = available);
  void setSignStyle(SignStyle style) => _set(() => signStyle = style);
  void setTracker(String? title) => _set(() => tracker = title);
  void setFolder({required bool editor, required bool finder}) => _set(() {
    this.editor = editor;
    this.finder = finder;
  });
  void setRecent(List<({String path, String title})> folders) =>
      _set(() => recent = List.unmodifiable(folders));
  void setAbout(List<String> lines) =>
      _set(() => about = List.unmodifiable(lines));

  void _set(VoidCallback change) {
    change();
    notifyListeners();
  }
}
