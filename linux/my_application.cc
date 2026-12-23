#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "shell_surface.h"
#include "toplevels.h"
#include "window_guard.h"
#include "workspaces.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  MyApplicationMode mode;
  GtkWindow* app_window;  // Not owned; cleared when destroyed.
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

typedef struct {
  const char* flag;
  const char* id;
  const char* title;
  const char* icon;
  int width;
  int height;
  // A unique app raises its open window on a second launch; otherwise
  // every launch opens its own window (and process).
  gboolean unique;
  // Fills the output (the greeter); the others are normal windows.
  gboolean fullscreen;
} AppInfo;

static const AppInfo kSettings = {"--settings",         MY_APPLICATION_SETTINGS_ID,
                                  "Settings",           "preferences-system",
                                  1000,                 680,
                                  TRUE,                 FALSE};
static const AppInfo kSystemMonitor = {"--system-monitor",
                                       MY_APPLICATION_SYSTEM_MONITOR_ID,
                                       "System Monitor",
                                       "utilities-system-monitor",
                                       960,
                                       660,
                                       TRUE,
                                       FALSE};
static const AppInfo kFiles = {"--files",
                               MY_APPLICATION_FILES_ID,
                               "Files",
                               "system-file-manager",
                               1000,
                               680,
                               FALSE,
                               FALSE};
static const AppInfo kTextEditor = {"--text-editor",
                                    MY_APPLICATION_TEXT_EDITOR_ID,
                                    "Text Editor",
                                    "accessories-text-editor",
                                    900,
                                    680,
                                    FALSE,
                                    FALSE};
static const AppInfo kSoftware = {"--software",
                                  MY_APPLICATION_SOFTWARE_ID,
                                  "Software",
                                  "system-software-install",
                                  1000,
                                  700,
                                  TRUE,
                                  FALSE};
// The login screen. greetd runs it in cage, which also makes it full
// screen; asking for it keeps the greeter right under other compositors.
static const AppInfo kGreeter = {"--greeter",
                                 MY_APPLICATION_GREETER_ID,
                                 "Tarsier",
                                 "system-users",
                                 1280,
                                 800,
                                 FALSE,
                                 TRUE};

// The desktop icons. A layer surface in the session (see
// activate_desktop), a normal window elsewhere.
static const AppInfo kDesktop = {"--desktop",
                                 MY_APPLICATION_DESKTOP_ID,
                                 "Desktop",
                                 "user-desktop",
                                 1280,
                                 800,
                                 TRUE,
                                 FALSE};

static const AppInfo* app_info(MyApplicationMode mode) {
  switch (mode) {
    case MY_APPLICATION_SETTINGS:
      return &kSettings;
    case MY_APPLICATION_SYSTEM_MONITOR:
      return &kSystemMonitor;
    case MY_APPLICATION_FILES:
      return &kFiles;
    case MY_APPLICATION_TEXT_EDITOR:
      return &kTextEditor;
    case MY_APPLICATION_SOFTWARE:
      return &kSoftware;
    case MY_APPLICATION_GREETER:
      return &kGreeter;
    case MY_APPLICATION_DESKTOP:
      return &kDesktop;
    case MY_APPLICATION_SHELL:
      break;
  }
  return nullptr;
}

MyApplicationMode my_application_mode_from_args(int argc, char** argv) {
  for (int i = 1; i < argc; i++) {
    if (g_strcmp0(argv[i], kSettings.flag) == 0) return MY_APPLICATION_SETTINGS;
    if (g_strcmp0(argv[i], kSystemMonitor.flag) == 0) {
      return MY_APPLICATION_SYSTEM_MONITOR;
    }
    if (g_strcmp0(argv[i], kFiles.flag) == 0) return MY_APPLICATION_FILES;
    if (g_strcmp0(argv[i], kTextEditor.flag) == 0) {
      return MY_APPLICATION_TEXT_EDITOR;
    }
    if (g_strcmp0(argv[i], kSoftware.flag) == 0) return MY_APPLICATION_SOFTWARE;
    if (g_strcmp0(argv[i], kGreeter.flag) == 0) return MY_APPLICATION_GREETER;
    if (g_strcmp0(argv[i], kDesktop.flag) == 0) return MY_APPLICATION_DESKTOP;
  }
  return MY_APPLICATION_SHELL;
}

const char* my_application_app_id(MyApplicationMode mode) {
  const AppInfo* info = app_info(mode);
  return info == nullptr ? nullptr : info->id;
}

// A bundled app (Settings, System Monitor, Files, Text Editor, Software, the greeter): an ordinary toplevel the
// compositor decorates and manages. It never touches layer shell or the
// toplevel-list protocol.
static void activate_app(MyApplication* self, const AppInfo* info) {
  if (self->app_window != nullptr) {
    // Unique application: a second launch just raises the window.
    gtk_window_present(self->app_window);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(self)));
  self->app_window = window;
  g_object_add_weak_pointer(G_OBJECT(window),
                            reinterpret_cast<gpointer*>(&self->app_window));
  gtk_window_set_title(window, info->title);
  gtk_window_set_icon_name(window, info->icon);
  gtk_window_set_default_size(window, info->width, info->height);
  if (info->fullscreen) gtk_window_fullscreen(window);
  // The desktop lives on the compositor's bottom layer when it can.
  const gboolean desktop_layer =
      info == &kDesktop && tarsier_desktop_surface_init_window(window);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  FlView* view = fl_view_new(project);
  if (desktop_layer) tarsier_desktop_surface_set_view(view);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  tarsier_window_guard_register(window, view);
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// The "arguments" action: a second launch of a unique app passes its
// arguments to the running window (Dart decides what they mean).
static void arguments_activated(GSimpleAction* action, GVariant* parameter,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->app_window == nullptr || parameter == nullptr) return;
  const gchar** args = g_variant_get_strv(parameter, nullptr);
  tarsier_window_guard_send_arguments(self->app_window, args);
  g_free(args);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  const AppInfo* info = app_info(self->mode);
  if (info != nullptr) {
    activate_app(self, info);
    return;
  }
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Under the Tarsier session the shell is a layer surface on the
  // compositor (see shell_surface.cc), not a decorated window.
  const gboolean layer_shell = tarsier_shell_surface_init_window(window);
  if (layer_shell) {
    gtk_widget_show(GTK_WIDGET(window));
    g_autoptr(FlDartProject) project = fl_dart_project_new();
    fl_dart_project_set_dart_entrypoint_arguments(
        project, self->dart_entrypoint_arguments);
    FlView* view = fl_view_new(project);
    gtk_widget_show(GTK_WIDGET(view));
    gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
    tarsier_shell_surface_register(window, view, TRUE);
    tarsier_toplevels_register(view);
    tarsier_workspaces_register(view);
    fl_register_plugins(FL_PLUGIN_REGISTRY(view));
    gtk_widget_grab_focus(GTK_WIDGET(view));
    return;
  }

  // Development mode: a normal window on any desktop.
  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "pangolin_desktop");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "pangolin_desktop");
  }

  gtk_window_set_default_size(window, 1280, 720);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  tarsier_shell_surface_register(window, view, FALSE);
  tarsier_toplevels_register(view);
  tarsier_workspaces_register(view);
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application, gchar*** arguments, int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
     g_warning("Failed to register: %s", error->message);
     *exit_status = 1;
     return TRUE;
  }

  g_application_activate(application);
  if (g_application_get_is_remote(application) &&
      app_info(self->mode) != nullptr) {
    // Unique app already running: it raised its window; hand over the
    // arguments too.
    g_action_group_activate_action(
        G_ACTION_GROUP(application), "arguments",
        g_variant_new_strv(self->dart_entrypoint_arguments, -1));
  }
  *exit_status = 0;

  return TRUE;
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  if (self->app_window != nullptr) {
    g_object_remove_weak_pointer(
        G_OBJECT(self->app_window),
        reinterpret_cast<gpointer*>(&self->app_window));
    self->app_window = nullptr;
  }
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line = my_application_local_command_line;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {
  g_autoptr(GSimpleAction) action =
      g_simple_action_new("arguments", G_VARIANT_TYPE_STRING_ARRAY);
  g_signal_connect(action, "activate", G_CALLBACK(arguments_activated), self);
  g_action_map_add_action(G_ACTION_MAP(self), G_ACTION(action));
}

MyApplication* my_application_new(MyApplicationMode mode) {
  // The shell is never unique (each session runs its own); unique apps
  // raise their open window when launched again. (GApplicationFlags)0 is
  // G_APPLICATION_DEFAULT_FLAGS without needing GLib 2.74.
  const AppInfo* info = app_info(mode);
  MyApplication* self = MY_APPLICATION(g_object_new(
      my_application_get_type(), "application-id",
      info != nullptr ? info->id : APPLICATION_ID, "flags",
      info != nullptr && info->unique ? static_cast<GApplicationFlags>(0)
                                      : G_APPLICATION_NON_UNIQUE,
      nullptr));
  self->mode = mode;
  return self;
}
