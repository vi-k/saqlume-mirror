import Cocoa

/// The Dock icon the choice of signs asks for.
///
/// The bundle's own icon is the robot. Under the cups the Dock shows the
/// app's old cup icon for the length of the run: the choice is not written
/// into the bundle, so a quit puts the robot back by itself, and a switch back
/// to the robots hands the Dock to the bundle again by clearing the override.
enum DockIcon {
  /// The icon the Dock is asked to wear for [style]: the cup under the cups,
  /// nothing under the robots, which clears the override.
  static func image(for style: SignStyle) -> NSImage? {
    style == .cups ? NSImage(named: "CupAppIcon") : nil
  }

  /// [set] is what hands the image to the app; a case swaps it, because the
  /// app answers with an icon of its own once the override is cleared.
  static func apply(
    _ style: SignStyle, set: (NSImage?) -> Void = { NSApp.applicationIconImage = $0 }
  ) {
    set(image(for: style))
  }
}
