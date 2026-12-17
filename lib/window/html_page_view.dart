import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../console/console_link.dart' show pathExists;
import '../console/project_files.dart' show checkoutOf;

/// An html file in a tab of the centre, as Safari shows it: the system's
/// `WKWebView`, made on the native side by `HtmlPageFactory`
/// (`macos/Runner/HtmlPage.swift`) and shown here as an [AppKitView]. The
/// owner's word of 2026-12-16, task 394: «можем мы сделать просмотр html
/// файлов внутри saqlume?», then «html во вкладке через WKWebView, сначала
/// проба».
///
/// Give it a key of its [path]: an [AppKitView] makes its native view again
/// only for another view type, not for other parameters, and without the key
/// the tab of B.html would go on showing A.html.
class HtmlPageView extends StatefulWidget {
  const HtmlPageView({
    super.key,
    required this.path,
    this.onDismiss,
    this.exists = pathExists,
  });

  /// The view type the native side makes pages under.
  static const viewType = 'saqlume/html-page';

  /// The file's absolute path.
  final String path;

  /// Esc the page did not take: closes a fleeting tab, as a Markdown file's
  /// Esc does. None while the tab is not fleeting.
  final VoidCallback? onDismiss;

  /// Whether anything is at a path; the disk's unless a case gives its own.
  final bool Function(String path) exists;

  /// What the native side is given: the file, and the folder the page may
  /// read — the root of its git checkout, or its own folder outside one.
  /// A page in `deck/local/` reads `../assets/…`, not the whole disk.
  static Map<String, String> arguments(
    String path, {
    bool Function(String path) exists = pathExists,
  }) {
    final cut = path.lastIndexOf('/');
    final folder = cut <= 0 ? '/' : path.substring(0, cut);
    return {'path': path, 'root': checkoutOf(folder, exists: exists) ?? folder};
  }

  @override
  State<HtmlPageView> createState() => _HtmlPageViewState();
}

class _HtmlPageViewState extends State<HtmlPageView> {
  /// Flutter's focus while the page is shown: on the page's node, not on the
  /// console under the tab. A press the page did not take comes up to it;
  /// it takes Esc alone.
  final _keys = FocusNode(debugLabel: 'html-page');

  @override
  void dispose() {
    _keys.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final dismiss = widget.onDismiss;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        dismiss == null ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    dismiss();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _keys,
    autofocus: true,
    onKeyEvent: _key,
    child: AppKitView(
      viewType: HtmlPageView.viewType,
      creationParams: HtmlPageView.arguments(
        widget.path,
        exists: widget.exists,
      ),
      creationParamsCodec: const StandardMessageCodec(),
    ),
  );
}
