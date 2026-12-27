import '../core/native/native_control.dart';

/// The family the consoles' default is drawn in: `consoleTextStyle` asks for
/// `monospace`, which the Mac does not have, and its fallbacks land on Menlo.
const standardConsoleFont = 'Menlo';

/// The upright faces of [family] among [fonts], or regular alone, unnamed,
/// where the host named none.
List<({int weight, String name})> facesOfFont(
  List<MonospaceFont> fonts,
  String family,
) {
  for (final font in fonts) {
    if (font.family == family && font.faces.isNotEmpty) return font.faces;
  }
  return const [(weight: 400, name: '')];
}
