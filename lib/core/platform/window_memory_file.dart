import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What the window remembers between launches on Linux, where macOS keeps it
/// in `UserDefaults`: the layout, launches, bottom terminals, the theme,
/// «Made-up charts» and the window's size, one JSON object in
/// `$XDG_CONFIG_HOME/saqlume/window.json` (task 111, design §3).
///
/// Only this class writes the file, and one write at a time: each takes the
/// latest value of every key, writes the whole file beside it and renames
/// it into place, and the next waits for it. Two quick changes then never
/// leave the file with the older one, nor half written. The runner never
/// reads it: Dart hands it the window's size before the first frame.
class WindowMemoryFile {
  WindowMemoryFile(this.path) : _values = _read(path);

  /// The file of the user [environment] describes.
  factory WindowMemoryFile.of(Map<String, String> environment) {
    final named = environment['XDG_CONFIG_HOME'];
    final config = named != null && named.startsWith('/')
        ? named
        : '${environment['HOME'] ?? ''}/.config';
    return WindowMemoryFile('$config/saqlume/window.json');
  }

  final String path;
  final Map<String, Object?> _values;
  Future<void> _writing = Future.value();

  /// The key names, one place for both readers.
  static const layout = 'windowLayout';
  static const launches = 'launchMemory';
  static const bottomTerminals = 'bottomTerminals';
  static const theme = 'theme';
  static const madeUpCharts = 'madeUpCharts';

  /// `{"width": …, "height": …}` in logical pixels: the size of the window
  /// the last time it was neither maximized nor full screen.
  static const size = 'windowSize';

  /// The same of the window the last time it was maximized: the room KWin
  /// leaves it beside the panels, which Wayland tells no program. A window
  /// left smaller never grows past it (the owner's word of 2026-12-18,
  /// task 111, question 12, «A — первый запуск развёрнутым»).
  static const bound = 'windowBound';

  /// Whether the window was left maximized.
  static const maximized = 'windowMaximized';

  String? string(String key) => switch (_values[key]) {
    final String value => value,
    _ => null,
  };

  bool flag(String key) => _values[key] == true;

  /// The window's size as [size] holds it: both sides, each at least 200.
  ({double width, double height})? get windowSize => sizeAt(size);

  /// A size as [key] holds it: both sides, each at least 200.
  ({double width, double height})? sizeAt(String key) {
    if (_values[key] case {'width': final num width, 'height': final num height}
        when width >= 200 && height >= 200) {
      return (width: width.toDouble(), height: height.toDouble());
    }
    return null;
  }

  /// Sets [key] and writes the file in turn; the future ends once this
  /// value, or a later one, is on the disk. A write the disk refused is
  /// lost for this launch and tried again with the next change.
  Future<void> set(String key, Object? value) {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    return _writing = _writing.then((_) => _write()).catchError((Object _) {});
  }

  Future<void> _write() async {
    final file = File(path);
    final staged = File('$path.$pid.tmp');
    await file.parent.create(recursive: true);
    await staged.writeAsString(jsonEncode(_values), flush: true);
    await staged.rename(path);
  }

  static Map<String, Object?> _read(String path) {
    try {
      final file = File(path);
      // The file holds a few kilobytes of layout; a larger one is not ours.
      if (!file.existsSync() || file.lengthSync() > 1 << 20) return {};
      final json = jsonDecode(file.readAsStringSync());
      return json is Map<String, Object?> ? Map.of(json) : {};
    } on FileSystemException {
      return {};
    } on FormatException {
      return {};
    }
  }
}
