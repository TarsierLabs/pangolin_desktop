#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication, my_application, MY, APPLICATION,
                     GtkApplication)

// Application id (and Wayland app_id) of Tarsier Settings. Must match
// system/applications/io.tarsier.Settings.desktop.
#define MY_APPLICATION_SETTINGS_ID "io.tarsier.Settings"

/**
 * my_application_new:
 * @settings: run Tarsier Settings (a unique, ordinary window) instead of
 *   the shell.
 *
 * Creates a new Flutter-based application.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new(gboolean settings);

#endif  // FLUTTER_MY_APPLICATION_H_
