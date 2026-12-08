/// A beat that never comes.
///
/// The controller keeps a clock of its own only while the data on screen is
/// going stale, so any case whose helper goes away starts one — and a widget
/// case with a live periodic timer fails the binding's «no pending timers»
/// check before its teardown can dispose the controller. None of those cases is
/// about how long a second is; the one that is about the beat holds it in its
/// own hand instead of passing this.
void Function() noTicker(Duration period, void Function() tick) => () {};
