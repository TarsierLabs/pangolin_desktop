#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication, my_application, MY, APPLICATION,
                     GtkApplication)

// Application ids (and Wayland app_ids) of the apps in this bundle. Each
// must match its desktop file in system/applications/.
#define MY_APPLICATION_SETTINGS_ID "io.tarsier.Settings"
#define MY_APPLICATION_SYSTEM_MONITOR_ID "io.tarsier.SystemMonitor"
#define MY_APPLICATION_FILES_ID "io.tarsier.Files"
#define MY_APPLICATION_TEXT_EDITOR_ID "io.tarsier.TextEditor"
#define MY_APPLICATION_SOFTWARE_ID "io.tarsier.Software"
#define MY_APPLICATION_GREETER_ID "io.tarsier.Greeter"
#define MY_APPLICATION_DESKTOP_ID "io.tarsier.Desktop"

// What this process runs. The shell is the default; the others are
// ordinary application windows selected by a command-line flag.
typedef enum {
  MY_APPLICATION_SHELL,
  MY_APPLICATION_SETTINGS,        // --settings (unique)
  MY_APPLICATION_SYSTEM_MONITOR,  // --system-monitor (unique)
  MY_APPLICATION_FILES,           // --files [PATH] (a window per launch)
  MY_APPLICATION_TEXT_EDITOR,     // --text-editor [FILE...] (a window per launch)
  MY_APPLICATION_SOFTWARE,        // --software (unique)
  MY_APPLICATION_GREETER,         // --greeter (full screen, run by greetd)
  MY_APPLICATION_DESKTOP,         // --desktop (icons; a bottom-layer surface)
} MyApplicationMode;

/**
 * my_application_mode_from_args:
 *
 * Returns: the mode selected by @argv (the shell when no flag is given).
 */
MyApplicationMode my_application_mode_from_args(int argc, char** argv);

/**
 * my_application_app_id:
 *
 * Returns: the application id for @mode, or %NULL for the shell.
 */
const char* my_application_app_id(MyApplicationMode mode);

/**
 * my_application_new:
 * @mode: the shell, or one of the bundled apps.
 *
 * Creates a new Flutter-based application.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new(MyApplicationMode mode);

#endif  // FLUTTER_MY_APPLICATION_H_