#ifndef RUNNER_NATIVE_CONTROL_LINUX_H_
#define RUNNER_NATIVE_CONTROL_LINUX_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// What only GTK can do for the window on Linux (task 111, design §3): the
// file choosers, the clipboard, dropped files, the window's title, size,
// state and theme, the double click's interval, and the quit that asks Dart
// first. The rest of `com.saqlume/native_control` Dart answers itself
// (`LinuxHost`); a method this runner does not know is not implemented.
//
// Talks back to Dart on `saqlume/window`: `windowState`, `windowInSight`,
// `windowResized`, `dropFiles`, and the quit's `quitQuestion`, `quitAsk` and
// `beforeQuit`, as the Mac host does.
// Before the view is realized: Flutter's view takes the window's
// delete-event when it is, ends it and exits without asking Dart; the
// handler connected first runs first and asks the quit question instead.
void saqlume_native_control_watch_close(GtkWindow* window);

void saqlume_native_control_attach(GtkApplication* application,
                                   GtkWindow* window,
                                   FlView* view);

#endif  // RUNNER_NATIVE_CONTROL_LINUX_H_
