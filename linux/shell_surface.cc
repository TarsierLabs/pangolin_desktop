// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0

#include "shell_surface.h"

#include <cairo.h>
#include <math.h>
#include <string.h>

#ifdef HAVE_GTK_LAYER_SHELL
#include <gtk-layer-shell.h>
#endif

static const char kChannelName[] = "io.tarsier/shell_surface";
static const char kNamespace[] = "tarsier-shell";

typedef struct {
  GtkWindow* window;
  gboolean layer_shell;
  // Invisible bottom-layer surface that only reserves screen space for the
  // taskbar: a surface anchored to all four edges (the shell) cannot have an
  // exclusive zone itself (wlr-layer-shell spec).
  GtkWindow* reserver;
  FlMethodChannel* channel;
  // The output both surfaces are on; null lets the compositor choose (only
  // while no output exists). Compared by address, never dereferenced after
  // removal.
  GdkMonitor* monitor;
  guint remap_source;
} ShellSurface;

gboolean tarsier_shell_surface_wants_layer_shell(void) {
  const gchar* backend = g_getenv("TARSIER_BACKEND");
  if (backend == nullptr) return FALSE;
  return g_strcmp0(backend, "labwc") == 0 ||
         g_strcmp0(backend, "layer-shell") == 0;
}

#ifdef HAVE_GTK_LAYER_SHELL
static void make_transparent(GtkWindow* window) {
  GtkWidget* widget = GTK_WIDGET(window);
  GdkScreen* screen = gtk_widget_get_screen(widget);
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) gtk_widget_set_visual(widget, visual);
  gtk_widget_set_app_paintable(widget, TRUE);
}

static void set_empty_input_region(GtkWindow* window) {
  cairo_region_t* empty = cairo_region_create();
  gtk_widget_input_shape_combine_region(GTK_WIDGET(window), empty);
  cairo_region_destroy(empty);
}

static gboolean draw_clear(GtkWidget* widget, cairo_t* cr, gpointer data) {
  cairo_set_operator(cr, CAIRO_OPERATOR_CLEAR);
  cairo_paint(cr);
  return TRUE;
}

// --- outputs ---------------------------------------------------------------
//
// GTK 3 does not expose connector names (eDP-1) on Wayland, so
// TARSIER_OUTPUT matches the monitor's model, or "manufacturer model".

static gboolean monitor_matches(GdkMonitor* monitor, const gchar* wanted) {
  const gchar* model = gdk_monitor_get_model(monitor);
  const gchar* maker = gdk_monitor_get_manufacturer(monitor);
  if (model == nullptr) return FALSE;
  if (g_ascii_strcasecmp(model, wanted) == 0) return TRUE;
  if (maker == nullptr) return FALSE;
  g_autofree gchar* full = g_strdup_printf("%s %s", maker, model);
  return g_ascii_strcasecmp(full, wanted) == 0;
}

// TARSIER_OUTPUT, else the primary monitor, else the first one; never
// `removed`.
static GdkMonitor* pick_monitor(GdkDisplay* display, GdkMonitor* removed) {
  const int n = gdk_display_get_n_monitors(display);
  const gchar* wanted = g_getenv("TARSIER_OUTPUT");
  if (wanted != nullptr && *wanted != '\0') {
    for (int i = 0; i < n; i++) {
      GdkMonitor* m = gdk_display_get_monitor(display, i);
      if (m != removed && monitor_matches(m, wanted)) return m;
    }
  }
  GdkMonitor* primary = gdk_display_get_primary_monitor(display);
  if (primary != nullptr && primary != removed) return primary;
  for (int i = 0; i < n; i++) {
    GdkMonitor* m = gdk_display_get_monitor(display, i);
    if (m != removed) return m;
  }
  return nullptr;
}

static void place(ShellSurface* self, GdkMonitor* removed) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->window));
  GdkMonitor* monitor = pick_monitor(display, removed);
  if (monitor == self->monitor) return;
  self->monitor = monitor;
  g_message("shell_surface: using output %s",
            monitor != nullptr && gdk_monitor_get_model(monitor) != nullptr
                ? gdk_monitor_get_model(monitor)
                : "(compositor's choice)");
  gtk_layer_set_monitor(self->window, monitor);
  if (self->reserver != nullptr) gtk_layer_set_monitor(self->reserver, monitor);
}

static void on_monitor_added(GdkDisplay* display,
                             GdkMonitor* monitor,
                             gpointer data) {
  place(static_cast<ShellSurface*>(data), nullptr);
}

static void on_monitor_removed(GdkDisplay* display,
                               GdkMonitor* monitor,
                               gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  if (self->monitor == monitor) self->monitor = nullptr;
  place(self, monitor);
}

static void remap(GtkWidget* widget) {
  if (widget == nullptr) return;
  gtk_widget_hide(widget);
  gtk_widget_show(widget);
}

static gboolean remap_cb(gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  self->remap_source = 0;
  self->monitor = nullptr;
  place(self, nullptr);
  remap(GTK_WIDGET(self->window));
  remap(self->reserver != nullptr ? GTK_WIDGET(self->reserver) : nullptr);
  return G_SOURCE_REMOVE;
}

// gtk-layer-shell turns the compositor's `closed` event (sent when the
// surface's output goes away) into a window close. The shell must outlive
// its outputs: put the surfaces back on another output instead.
static gboolean on_delete(GtkWidget* widget, GdkEvent* event, gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  g_message("shell_surface: the compositor closed a layer surface; remapping");
  if (self->remap_source == 0) self->remap_source = g_idle_add(remap_cb, self);
  return TRUE;
}

static GtkWindow* create_reserver(ShellSurface* self) {
  GtkWindow* reserver = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  make_transparent(reserver);
  g_signal_connect(reserver, "draw", G_CALLBACK(draw_clear), nullptr);
  g_signal_connect(reserver, "delete-event", G_CALLBACK(on_delete), self);
  gtk_layer_init_for_window(reserver);
  gtk_layer_set_monitor(reserver, self->monitor);
  gtk_layer_set_layer(reserver, GTK_LAYER_SHELL_LAYER_BOTTOM);
  gtk_layer_set_namespace(reserver, "tarsier-shell-reserve");
  gtk_layer_set_keyboard_mode(reserver, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_layer_set_anchor(reserver, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
  gtk_layer_set_anchor(reserver, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
  gtk_layer_set_anchor(reserver, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  gtk_widget_show(GTK_WIDGET(reserver));
  set_empty_input_region(reserver);
  return reserver;
}
#endif

gboolean tarsier_shell_surface_init_window(GtkWindow* window) {
#ifdef HAVE_GTK_LAYER_SHELL
  if (!tarsier_shell_surface_wants_layer_shell()) return FALSE;
  if (!gtk_layer_is_supported()) {
    g_warning("TARSIER_BACKEND=%s but the compositor has no wlr-layer-shell; "
              "running as a normal window",
              g_getenv("TARSIER_BACKEND"));
    return FALSE;
  }
  make_transparent(window);
  gtk_layer_init_for_window(window);
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_TOP);
  gtk_layer_set_namespace(window, kNamespace);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  // -1: cover the whole output, ignoring other surfaces' exclusive zones
  // (including our own taskbar reservation).
  gtk_layer_set_exclusive_zone(window, -1);
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  return TRUE;
#else
  if (tarsier_shell_surface_wants_layer_shell()) {
    g_warning("TARSIER_BACKEND=%s but this build has no gtk-layer-shell; "
              "running as a normal window",
              g_getenv("TARSIER_BACKEND"));
  }
  (void)window;
  return FALSE;
#endif
}

// Reads a number that the standard codec may send as int or double.
static gboolean read_number(FlValue* value, double* out) {
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_INT:
      *out = (double)fl_value_get_int(value);
      return TRUE;
    case FL_VALUE_TYPE_FLOAT:
      *out = fl_value_get_float(value);
      return TRUE;
    default:
      return FALSE;
  }
}

// args: null (whole surface) or a list of [x, y, width, height] in logical
// pixels.
static FlMethodResponse* set_input_region(ShellSurface* self, FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) == FL_VALUE_TYPE_NULL) {
    gtk_widget_input_shape_combine_region(GTK_WIDGET(self->window), nullptr);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (fl_value_get_type(args) != FL_VALUE_TYPE_LIST) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected null or a list of rectangles", nullptr));
  }

  cairo_region_t* region = cairo_region_create();
  const size_t count = fl_value_get_length(args);
  for (size_t i = 0; i < count; i++) {
    FlValue* rect = fl_value_get_list_value(args, i);
    double v[4];
    gboolean ok = fl_value_get_type(rect) == FL_VALUE_TYPE_LIST &&
                  fl_value_get_length(rect) == 4;
    for (size_t j = 0; ok && j < 4; j++) {
      ok = read_number(fl_value_get_list_value(rect, j), &v[j]);
    }
    if (!ok) {
      cairo_region_destroy(region);
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad-args", "each rectangle is [x, y, width, height]", nullptr));
    }
    // Round outwards so no interactive pixel is left out.
    const int x = (int)floor(v[0]);
    const int y = (int)floor(v[1]);
    cairo_rectangle_int_t r = {
        x, y, (int)ceil(v[0] + v[2]) - x, (int)ceil(v[1] + v[3]) - y};
    if (r.width > 0 && r.height > 0) cairo_region_union_rectangle(region, &r);
  }
  gtk_widget_input_shape_combine_region(GTK_WIDGET(self->window), region);
  cairo_region_destroy(region);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static FlMethodResponse* set_keyboard_mode(ShellSurface* self, FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected none, on_demand or exclusive", nullptr));
  }
#ifdef HAVE_GTK_LAYER_SHELL
  if (self->layer_shell) {
    const gchar* mode = fl_value_get_string(args);
    GtkLayerShellKeyboardMode m;
    if (strcmp(mode, "none") == 0) {
      m = GTK_LAYER_SHELL_KEYBOARD_MODE_NONE;
    } else if (strcmp(mode, "on_demand") == 0) {
      m = GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND;
    } else if (strcmp(mode, "exclusive") == 0) {
      m = GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE;
    } else {
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad-args", "expected none, on_demand or exclusive", nullptr));
    }
    gtk_layer_set_keyboard_mode(self->window, m);
  }
#endif
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static FlMethodResponse* set_exclusive_zone(ShellSurface* self, FlValue* args) {
  double zone = 0;
  if (args == nullptr || !read_number(args, &zone) || zone < 0 || zone > 4096) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected a size in logical pixels", nullptr));
  }
#ifdef HAVE_GTK_LAYER_SHELL
  if (self->layer_shell) {
    if (self->reserver == nullptr) self->reserver = create_reserver(self);
    const int size = (int)ceil(zone);
    gtk_widget_set_size_request(GTK_WIDGET(self->reserver), -1,
                                size > 0 ? size : 1);
    gtk_layer_set_exclusive_zone(self->reserver, size);
  }
#endif
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  ShellSurface* self = static_cast<ShellSurface*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "getInfo") == 0) {
    g_autoptr(FlValue) info = fl_value_new_map();
    fl_value_set_string_take(
        info, "backend",
        fl_value_new_string(self->layer_shell ? "layer-shell" : "window"));
    const gchar* model = self->monitor != nullptr
                             ? gdk_monitor_get_model(self->monitor)
                             : nullptr;
    fl_value_set_string_take(
        info, "output",
        model != nullptr ? fl_value_new_string(model) : fl_value_new_null());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(info));
  } else if (strcmp(method, "setInputRegion") == 0) {
    response = set_input_region(self, args);
  } else if (strcmp(method, "setKeyboardMode") == 0) {
    response = set_keyboard_mode(self, args);
  } else if (strcmp(method, "setExclusiveZone") == 0) {
    response = set_exclusive_zone(self, args);
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("shell_surface: failed to respond: %s", error->message);
  }
}

static void shell_surface_free(gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  if (self->remap_source != 0) g_source_remove(self->remap_source);
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) g_signal_handlers_disconnect_by_data(display, self);
  if (self->reserver != nullptr) {
    g_signal_handlers_disconnect_by_data(self->reserver, self);
    gtk_widget_destroy(GTK_WIDGET(self->reserver));
  }
  g_clear_object(&self->channel);
  g_free(self);
}

void tarsier_shell_surface_register(GtkWindow* window,
                                    FlView* view,
                                    gboolean layer_shell) {
  ShellSurface* self = g_new0(ShellSurface, 1);
  self->window = window;
  self->layer_shell = layer_shell;

  if (layer_shell) {
    // Let the compositor show the apps below wherever the shell draws
    // nothing (the desktop area).
    GdkRGBA transparent = {0, 0, 0, 0};
    fl_view_set_background_color(view, &transparent);

#ifdef HAVE_GTK_LAYER_SHELL
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    place(self, nullptr);
    g_signal_connect(display, "monitor-added", G_CALLBACK(on_monitor_added),
                     self);
    g_signal_connect(display, "monitor-removed",
                     G_CALLBACK(on_monitor_removed), self);
    g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), self);
#endif
  }

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel =
      fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                            kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);

  // The state lives as long as the window.
  g_object_set_data_full(G_OBJECT(window), "tarsier-shell-surface", self,
                         shell_surface_free);
}
