import Cocoa

/// The signs of «View → Signs»'s two choices, in the panel's own hand: the
/// strokes and the 256-unit square of `AgentMark` in
/// `lib/panel/blocks/agent_marks.dart`. macOS 26 gives menu items glyphs of its
/// own, and an item with an image of ours wears ours instead.
///
/// The robot at work in outline, and the cup with the prompt and the steam.
/// One under the other in the menu, their ink weighs the same about the
/// square's middle: the robot is drawn so already, the cup is set so by
/// [cupBody] and [cupScale] (the owner's «роботы и чашки в меню сейчас
/// не симметричны» of 2026-11-02, and the fourth of the sheet that followed).
enum MenuSign {
  case robot, cup

  /// A template, so AppKit colours it as the item's text, highlighted or not.
  var image: NSImage {
    let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
      draw(in: rect.insetBy(dx: 1, dy: 1))
      return true
    }
    image.isTemplate = true
    return image
  }

  /// The square every sign is drawn into, as in `AgentMark`.
  private static let frame = CGRect(x: 56, y: 37, width: 168, height: 168)

  /// Where the middle of the cup's bottom stands, and how much smaller than
  /// the panel's the cup is drawn, its lines as thick as the robot's.
  ///
  /// The panel's cup leans left of the square's middle, its handle thin
  /// beside its body. Set by its edges, 54 to 218 moved to the middle, the
  /// body still stood left of the robot's head to the owner's eye: «визуально
  /// нет ощущения, что чашка ровно под роботом». Its ink now weighs as much
  /// left of 140 as right of it, the robot's middle, and it is a tenth
  /// smaller, nearer the robot's size: the owner's pick off the sheet.
  static let cupBody = CGPoint(x: 130.5, y: 196)
  static let cupScale: CGFloat = 0.9

  private func draw(in rect: CGRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    defer { context.restoreGState() }
    let frame = Self.frame
    context.translateBy(x: rect.minX, y: rect.minY)
    context.scaleBy(x: rect.width / frame.width, y: rect.height / frame.height)
    context.translateBy(x: -frame.minX, y: -frame.minY)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setStrokeColor(NSColor.black.cgColor)
    context.setFillColor(NSColor.black.cgColor)
    switch self {
    case .robot:
      context.addPath(
        CGPath(
          roundedRect: CGRect(x: 74, y: 92, width: 132, height: 104), cornerWidth: 28,
          cornerHeight: 28, transform: nil))
      context.move(to: CGPoint(x: 140, y: 92))
      context.addLine(to: CGPoint(x: 140, y: 68))
      context.setLineWidth(12)
      context.strokePath()
      for dot in [CGPoint(x: 140, y: 56), CGPoint(x: 113, y: 140), CGPoint(x: 167, y: 140)] {
        context.fillEllipse(in: CGRect(x: dot.x - 13, y: dot.y - 13, width: 26, height: 26))
      }
    case .cup:
      context.translateBy(x: Self.cupBody.x, y: Self.cupBody.y)
      context.scaleBy(x: Self.cupScale, y: Self.cupScale)
      context.translateBy(x: -116.5, y: -196)
      let body = CGMutablePath()
      body.move(to: CGPoint(x: 60, y: 92))
      body.addLine(to: CGPoint(x: 173, y: 92))
      body.addLine(to: CGPoint(x: 173, y: 171))
      body.addArc(
        tangent1End: CGPoint(x: 173, y: 196), tangent2End: CGPoint(x: 148, y: 196), radius: 25)
      body.addLine(to: CGPoint(x: 85, y: 196))
      body.addArc(
        tangent1End: CGPoint(x: 60, y: 196), tangent2End: CGPoint(x: 60, y: 171), radius: 25)
      body.closeSubpath()
      context.addPath(body)
      context.move(to: CGPoint(x: 173, y: 105))
      context.addLine(to: CGPoint(x: 185, y: 105))
      context.addArc(
        center: CGPoint(x: 185, y: 132), radius: 27, startAngle: -.pi / 2, endAngle: .pi / 2,
        clockwise: false)
      context.addLine(to: CGPoint(x: 173, y: 159))
      context.move(to: CGPoint(x: 84, y: 122))
      context.addLine(to: CGPoint(x: 103, y: 139))
      context.addLine(to: CGPoint(x: 84, y: 156))
      for (from, to) in [
        (CGPoint(x: 122, y: 158), CGPoint(x: 146, y: 158)),
        (CGPoint(x: 100, y: 52), CGPoint(x: 100, y: 72)),
        (CGPoint(x: 132, y: 52), CGPoint(x: 132, y: 72)),
      ] {
        context.move(to: from)
        context.addLine(to: to)
      }
      context.setLineWidth(12 / Self.cupScale)
      context.strokePath()
    }
  }
}
