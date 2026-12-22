#include "my_application.h"

// `pangolin_desktop --settings` runs Tarsier Settings: the same bundle as
// the shell, but an ordinary application window (own app id, no layer
// shell, no compositor protocols). The flag is also passed on to Dart.
static gboolean is_settings_mode(int argc, char** argv) {
  for (int i = 1; i < argc; i++) {
    if (g_strcmp0(argv[i], "--settings") == 0) return TRUE;
  }
  return FALSE;
}

int main(int argc, char** argv) {
  const gboolean settings = is_settings_mode(argc, argv);
  if (settings) {
    // Matches the desktop file, so docks and the taskbar group the window.
    g_set_prgname(MY_APPLICATION_SETTINGS_ID);
  }
  g_autoptr(MyApplication) app = my_application_new(settings);
  return g_application_run(G_APPLICATION(app), argc, argv);
}
