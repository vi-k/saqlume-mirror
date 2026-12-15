/// How the window itself went out of sight or came back, as the host tells it
/// (`windowState`): AppKit's own buttons and keys do it, and the window hears
/// of it only so. The names are the host's (`WindowStates` in Swift).
enum WindowChange {
  closed,

  /// Called back from a close by the Dock's icon.
  shown,
  minimized,
  restored,
  fullScreen,
  fullScreenLeft,
  hidden,
  unhidden,
}

/// The items of the menu bar the host answers without the window, told under
/// `menuPress`.
enum HostMenuItem { saveLog, revealLog, about }
