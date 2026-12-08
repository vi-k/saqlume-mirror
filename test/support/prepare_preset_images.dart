import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/world/view/preset_preview.dart';

/// Warms the real cache before testWidgets starts its fake clock. Cold loads
/// and scale changes are exercised separately with controlled rasterization.
Future<void> preparePresetImages({double? pixelRatio}) async {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final images = presetPreviews.acquireImages(
    pixelRatio ?? binding.platformDispatcher.views.first.devicePixelRatio,
  );
  try {
    await images.prepare();
  } finally {
    images.release();
  }
}
