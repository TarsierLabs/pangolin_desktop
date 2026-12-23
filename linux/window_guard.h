#ifndef FLUTTER_WINDOW_GUARD_H_
#define FLUTTER_WINDOW_GUARD_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

/**
 * tarsier_window_guard_register:
 * @window: a bundled app's toplevel.
 * @view: the Flutter view in @window.
 *
 * Adds the `io.tarsier/window` channel for @view. Dart can set the window
 * title (`setTitle`, a string), ask to be asked before the window closes
 * (`setCloseGuard`, a bool) and close it (`close`). While the guard is on,
 * closing the window from the compositor calls `closeRequested` in Dart
 * instead, so an editor can offer to save first.
 */
void tarsier_window_guard_register(GtkWindow* window, FlView* view);

/**
 * tarsier_window_guard_send_arguments:
 * @window: a window passed to tarsier_window_guard_register().
 * @args: (array zero-terminated=1): command-line arguments.
 *
 * Calls `arguments` in Dart with @args as a list of strings: the arguments
 * of a second launch of a unique app (e.g. Settings' `--page=updates`).
 * Does nothing for a window without the channel.
 */
void tarsier_window_guard_send_arguments(GtkWindow* window,
                                         const gchar* const* args);
#endif  // FLUTTER_WINDOW_GUARD_H_