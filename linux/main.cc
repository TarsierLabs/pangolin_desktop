#include "my_application.h"

// `pangolin_desktop --settings` runs Tarsier Settings,
// `pangolin_desktop --system-monitor` the System Monitor,
// `pangolin_desktop --files [PATH]` the file manager,
// `pangolin_desktop --text-editor [FILE...]` the text editor,
// `pangolin_desktop --software` the software center,
// `pangolin_desktop --desktop` the desktop icons (a bottom-layer surface) and
// `pangolin_desktop --greeter` the login screen (run by greetd): the same bundle as
// the shell, but ordinary application windows (own app id, no layer shell,
// no compositor protocols). The flag is also passed on to Dart.
int main(int argc, char** argv) {
  const MyApplicationMode mode = my_application_mode_from_args(argc, argv);
  const char* app_id = my_application_app_id(mode);
  if (app_id != nullptr) {
    // Matches the desktop file, so docks and the taskbar group the window.
    g_set_prgname(app_id);
  }
  g_autoptr(MyApplication) app = my_application_new(mode);
  return g_application_run(G_APPLICATION(app), argc, argv);
}