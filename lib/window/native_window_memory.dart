import '../core/native/native_control.dart';
import 'window_controller.dart';

/// The window's layout kept in the app's defaults, through the host. A
/// refusal is let through: [WindowController.load] is where it is caught.
final class NativeWindowMemory implements WindowMemory {
  const NativeWindowMemory([this._native = const NativeControl()]);

  final NativeControl _native;

  @override
  Future<String?> read() => _native.windowLayout();

  @override
  Future<void> write(String layout) => _native.rememberWindowLayout(layout);
}
