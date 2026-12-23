// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0
//
// The shell's layer surfaces. In compositor mode there is one *panel* per
// output:
//   - the primary panel is the runner's window and the engine's implicit
//     view (the whole shell: taskbar, overlays, notifications);
//   - every other output gets a secondary panel, an extra FlView of the same
//     engine in its own transparent top-layer surface (a taskbar with the
//     windows on that output).
// Each panel has an exclusive-zone "reserver" on the bottom layer.

#include "shell_surface.h"

#include <cairo.h>
#include <math.h>
#include <string.h>

#ifdef HAVE_GTK_LAYER_SHELL
#include <gtk-layer-shell.h>
#endif

#if defined(HAVE_FOREIGN_TOPLEVEL)
#include <gdk/gdk.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#include <wayland-client.h>
#define TARSIER_OUTPUT_IDS 1
#endif
#endif

static const char kChannelName[] = "io.tarsier/shell_surface";
static const char kNamespace[] = "tarsier-shell";

// The output edge the taskbar sits on (setExclusiveZone's "edge").
typedef enum { ZONE_BOTTOM, ZONE_TOP, ZONE_LEFT, ZONE_RIGHT } ZoneEdge;

typedef struct {
  GtkWindow* window;
  FlView* view;
  // Invisible bottom-layer surface that only reserves screen space for the
  // taskbar: a surface anchored to all four edges (the panel) cannot have an
  // exclusive zone itself (wlr-layer-shell spec).
  GtkWindow* reserver;
  // Compared by address, never dereferenced after the monitor is removed.
  GdkMonitor* monitor;
} Panel;

typedef struct {
  Panel primary;
  GPtrArray* secondary;  // Panel*, owned
  gboolean layer_shell;
  gboolean multi_panel;
  FlEngine* engine;
  FlMethodChannel* channel;
  int exclusive_zone;  // -1 until the shell asks for one
  int zone_edge;       // ZoneEdge: the output edge the taskbar is on
  GPtrArray* closed;   // GtkWidget* refs the compositor closed
  guint remap_source;
  guint sync_source;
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

// A full-output, transparent, top-layer surface that takes no keyboard.
static void setup_panel_surface(GtkWindow* window) {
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
  setup_panel_surface(window);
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

gboolean tarsier_desktop_surface_init_window(GtkWindow* window) {
#ifdef HAVE_GTK_LAYER_SHELL
  if (!tarsier_shell_surface_wants_layer_shell() || !gtk_layer_is_supported()) {
    return FALSE;
  }
  make_transparent(window);
  gtk_layer_init_for_window(window);
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_BOTTOM);
  gtk_layer_set_namespace(window, "tarsier-desktop");
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_TOP, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
  gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
  // 0: placed inside the area other surfaces leave free (not under the
  // taskbar).
  gtk_layer_set_exclusive_zone(window, 0);
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND);
  return TRUE;
#else
  (void)window;
  return FALSE;
#endif
}

void tarsier_desktop_surface_set_view(FlView* view) {
  GdkRGBA transparent = {0, 0, 0, 0};
  fl_view_set_background_color(view, &transparent);
}

// --- panel identity ---------------------------------------------------------

// The wl_output protocol id of [monitor] in this client, which is also what
// foreign-toplevel output_enter events carry (see toplevels.cc); -1 if
// unknown.
static int64_t output_id(GdkMonitor* monitor) {
#ifdef TARSIER_OUTPUT_IDS
  if (monitor != nullptr && GDK_IS_WAYLAND_MONITOR(monitor)) {
    wl_output* output = gdk_wayland_monitor_get_wl_output(monitor);
    if (output != nullptr) {
      return wl_proxy_get_id(reinterpret_cast<wl_proxy*>(output));
    }
  }
#endif
  (void)monitor;
  return -1;
}

static FlValue* panel_info(Panel* panel, gboolean primary) {
  FlValue* info = fl_value_new_map();
  fl_value_set_string_take(info, "view",
                           fl_value_new_int(fl_view_get_id(panel->view)));
  fl_value_set_string_take(info, "primary", fl_value_new_bool(primary));
  const int64_t id = output_id(panel->monitor);
  fl_value_set_string_take(
      info, "output", id >= 0 ? fl_value_new_int(id) : fl_value_new_null());
  const gchar* model =
      panel->monitor != nullptr ? gdk_monitor_get_model(panel->monitor) : nullptr;
  fl_value_set_string_take(
      info, "model",
      model != nullptr ? fl_value_new_string(model) : fl_value_new_null());
  return info;
}

static FlValue* panels_info(ShellSurface* self) {
  FlValue* list = fl_value_new_list();
  fl_value_append_take(list, panel_info(&self->primary, TRUE));
  if (self->secondary != nullptr) {
    for (guint i = 0; i < self->secondary->len; i++) {
      fl_value_append_take(
          list,
          panel_info(static_cast<Panel*>(g_ptr_array_index(self->secondary, i)),
                     FALSE));
    }
  }
  return list;
}

static Panel* find_panel(ShellSurface* self, int64_t view_id) {
  if (fl_view_get_id(self->primary.view) == view_id) return &self->primary;
  if (self->secondary == nullptr) return nullptr;
  for (guint i = 0; i < self->secondary->len; i++) {
    Panel* p = static_cast<Panel*>(g_ptr_array_index(self->secondary, i));
    if (fl_view_get_id(p->view) == view_id) return p;
  }
  return nullptr;
}

#ifdef HAVE_GTK_LAYER_SHELL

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

static gboolean monitor_present(GdkDisplay* display, GdkMonitor* monitor) {
  const int n = gdk_display_get_n_monitors(display);
  for (int i = 0; i < n; i++) {
    if (gdk_display_get_monitor(display, i) == monitor) return TRUE;
  }
  return FALSE;
}

static gboolean on_delete(GtkWidget* widget, GdkEvent* event, gpointer data);

static GtkWindow* create_reserver(ShellSurface* self, GdkMonitor* monitor) {
  GtkWindow* reserver = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  make_transparent(reserver);
  g_signal_connect(reserver, "draw", G_CALLBACK(draw_clear), nullptr);
  g_signal_connect(reserver, "delete-event", G_CALLBACK(on_delete), self);
  gtk_layer_init_for_window(reserver);
  gtk_layer_set_monitor(reserver, monitor);
  gtk_layer_set_layer(reserver, GTK_LAYER_SHELL_LAYER_BOTTOM);
  gtk_layer_set_namespace(reserver, "tarsier-shell-reserve");
  gtk_layer_set_keyboard_mode(reserver, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
  gtk_widget_show(GTK_WIDGET(reserver));
  set_empty_input_region(reserver);
  return reserver;
}

static void panel_apply_zone(ShellSurface* self, Panel* panel) {
  if (self->exclusive_zone < 0) return;
  if (panel->reserver == nullptr) {
    panel->reserver = create_reserver(self, panel->monitor);
  }
  // Anchored to the taskbar's edge and stretched along it.
  const int edge = self->zone_edge;
  const gboolean vertical = edge == ZONE_LEFT || edge == ZONE_RIGHT;
  GtkWindow* r = panel->reserver;
  gtk_layer_set_anchor(r, GTK_LAYER_SHELL_EDGE_BOTTOM, edge != ZONE_TOP);
  gtk_layer_set_anchor(r, GTK_LAYER_SHELL_EDGE_TOP, edge != ZONE_BOTTOM);
  gtk_layer_set_anchor(r, GTK_LAYER_SHELL_EDGE_LEFT, edge != ZONE_RIGHT);
  gtk_layer_set_anchor(r, GTK_LAYER_SHELL_EDGE_RIGHT, edge != ZONE_LEFT);
  const int thickness = self->exclusive_zone > 0 ? self->exclusive_zone : 1;
  gtk_widget_set_size_request(GTK_WIDGET(r), vertical ? thickness : -1,
                              vertical ? -1 : thickness);
  gtk_window_resize(r, 1, 1);  // shrink back after a change of edge
  gtk_layer_set_exclusive_zone(r, self->exclusive_zone);
}

static void panel_set_monitor(Panel* panel, GdkMonitor* monitor) {
  panel->monitor = monitor;
  gtk_layer_set_monitor(panel->window, monitor);
  if (panel->reserver != nullptr) gtk_layer_set_monitor(panel->reserver, monitor);
}

static Panel* secondary_panel_new(ShellSurface* self, GdkMonitor* monitor) {
  Panel* panel = g_new0(Panel, 1);
  panel->monitor = monitor;
  panel->window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  gtk_window_set_title(panel->window, "Tarsier panel");
  setup_panel_surface(panel->window);
  gtk_layer_set_monitor(panel->window, monitor);
  g_signal_connect(panel->window, "delete-event", G_CALLBACK(on_delete), self);
  gtk_widget_show(GTK_WIDGET(panel->window));
  // Nothing takes input until the Dart side sends this view's region.
  set_empty_input_region(panel->window);

  panel->view = fl_view_new_for_engine(self->engine);
  GdkRGBA transparent = {0, 0, 0, 0};
  fl_view_set_background_color(panel->view, &transparent);
  gtk_widget_show(GTK_WIDGET(panel->view));
  gtk_container_add(GTK_CONTAINER(panel->window), GTK_WIDGET(panel->view));

  panel_apply_zone(self, panel);
  g_message("shell_surface: secondary panel (view %" G_GINT64_FORMAT ") on %s",
            (gint64)fl_view_get_id(panel->view),
            gdk_monitor_get_model(monitor) != nullptr
                ? gdk_monitor_get_model(monitor)
                : "(unnamed output)");
  return panel;
}

// GPtrArray free function. Destroying the window destroys its FlView, which
// removes the view from the engine.
static void secondary_panel_free(gpointer data) {
  Panel* panel = static_cast<Panel*>(data);
  if (panel->reserver != nullptr) gtk_widget_destroy(GTK_WIDGET(panel->reserver));
  gtk_widget_destroy(GTK_WIDGET(panel->window));
  g_free(panel);
}

static void notify_panels(ShellSurface* self) {
  g_autoptr(FlValue) panels = panels_info(self);
  fl_method_channel_invoke_method(self->channel, "panelsChanged", panels,
                                  nullptr, nullptr, nullptr);
}

// Puts the primary panel on its output and one secondary panel on each other
// output. `removed` is a monitor being removed (excluded everywhere).
static void sync_panels(ShellSurface* self, GdkMonitor* removed) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->primary.window));
  gboolean changed = FALSE;

  GdkMonitor* primary = pick_monitor(display, removed);
  if (primary != self->primary.monitor) {
    panel_set_monitor(&self->primary, primary);
    g_message("shell_surface: primary panel on %s",
              primary != nullptr && gdk_monitor_get_model(primary) != nullptr
                  ? gdk_monitor_get_model(primary)
                  : "(compositor's choice)");
    changed = TRUE;
  }

  // Drop panels whose output is gone or now has the primary panel.
  for (gint i = (gint)self->secondary->len - 1; i >= 0; i--) {
    Panel* p = static_cast<Panel*>(g_ptr_array_index(self->secondary, i));
    if (!self->multi_panel || p->monitor == removed || p->monitor == primary ||
        !monitor_present(display, p->monitor)) {
      g_ptr_array_remove_index(self->secondary, i);
      changed = TRUE;
    }
  }

  if (self->multi_panel && self->engine != nullptr) {
    const int n = gdk_display_get_n_monitors(display);
    for (int i = 0; i < n; i++) {
      GdkMonitor* m = gdk_display_get_monitor(display, i);
      if (m == removed || m == primary) continue;
      gboolean has_panel = FALSE;
      for (guint j = 0; j < self->secondary->len && !has_panel; j++) {
        has_panel =
            static_cast<Panel*>(g_ptr_array_index(self->secondary, j))->monitor == m;
      }
      if (!has_panel) {
        g_ptr_array_add(self->secondary, secondary_panel_new(self, m));
        changed = TRUE;
      }
    }
  }

  if (changed) notify_panels(self);
}

// Lets the shell re-apply the saved display layout, also in single-panel
// mode where the panels may not change.
static void notify_outputs(ShellSurface* self) {
  fl_method_channel_invoke_method(self->channel, "outputsChanged", nullptr,
                                  nullptr, nullptr, nullptr);
}

static gboolean sync_cb(gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  self->sync_source = 0;
  sync_panels(self, nullptr);
  return G_SOURCE_REMOVE;
}

static void on_monitor_added(GdkDisplay* display,
                             GdkMonitor* monitor,
                             gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  sync_panels(self, nullptr);
  notify_outputs(self);
}

static void on_monitor_removed(GdkDisplay* display,
                               GdkMonitor* monitor,
                               gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  if (self->primary.monitor == monitor) self->primary.monitor = nullptr;
  sync_panels(self, monitor);
  notify_outputs(self);
}

static gboolean panel_owns(Panel* panel, GtkWidget* widget) {
  return GTK_WIDGET(panel->window) == widget ||
         (panel->reserver != nullptr && GTK_WIDGET(panel->reserver) == widget);
}

static void remap(GtkWidget* widget) {
  gtk_widget_hide(widget);
  gtk_widget_show(widget);
}

static gboolean remap_cb(gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  self->remap_source = 0;

  // A closed primary surface must be placed again even on the same output.
  for (guint i = 0; i < self->closed->len; i++) {
    if (panel_owns(&self->primary,
                   static_cast<GtkWidget*>(g_ptr_array_index(self->closed, i)))) {
      self->primary.monitor = nullptr;
    }
  }
  // Drops panels of vanished outputs (destroying their closed surfaces).
  sync_panels(self, nullptr);

  // Remap closed surfaces that still belong to a live panel.
  for (guint i = 0; i < self->closed->len; i++) {
    GtkWidget* widget = static_cast<GtkWidget*>(g_ptr_array_index(self->closed, i));
    gboolean live = panel_owns(&self->primary, widget);
    for (guint j = 0; j < self->secondary->len && !live; j++) {
      live = panel_owns(static_cast<Panel*>(g_ptr_array_index(self->secondary, j)),
                        widget);
    }
    if (live) remap(widget);
  }
  g_ptr_array_set_size(self->closed, 0);
  return G_SOURCE_REMOVE;
}

// gtk-layer-shell turns the compositor's `closed` event (sent when the
// surface's output goes away) into a window close. The shell must outlive
// its outputs: put the surfaces back instead.
static gboolean on_delete(GtkWidget* widget, GdkEvent* event, gpointer data) {
  ShellSurface* self = static_cast<ShellSurface*>(data);
  g_message("shell_surface: the compositor closed a layer surface; remapping");
  g_ptr_array_add(self->closed, g_object_ref(widget));
  if (self->remap_source == 0) self->remap_source = g_idle_add(remap_cb, self);
  return TRUE;
}

#endif  // HAVE_GTK_LAYER_SHELL

// --- method channel ---------------------------------------------------------

// Reads a number that the standard codec may send as int or double.
static gboolean read_number(FlValue* value, double* out) {
  if (value == nullptr) return FALSE;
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

// `args` is either the value itself (for the primary panel) or a map
// {"view": id, key: value}. Returns the target panel and the value.
static Panel* target_panel(ShellSurface* self,
                           FlValue* args,
                           const char* key,
                           FlValue** value) {
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* view = fl_value_lookup_string(args, "view");
    *value = fl_value_lookup_string(args, key);
    if (view == nullptr || fl_value_get_type(view) != FL_VALUE_TYPE_INT) {
      return nullptr;
    }
    return find_panel(self, fl_value_get_int(view));
  }
  *value = args;
  return &self->primary;
}

static FlMethodResponse* unknown_view(void) {
  return FL_METHOD_RESPONSE(fl_method_error_response_new(
      "unknown-view", "no panel has this view (output removed?)", nullptr));
}

// region: null (whole surface) or a list of [x, y, width, height] in logical
// pixels.
static FlMethodResponse* set_input_region(ShellSurface* self, FlValue* args) {
  FlValue* region = nullptr;
  Panel* panel = target_panel(self, args, "region", &region);
  if (panel == nullptr) return unknown_view();

  if (region == nullptr || fl_value_get_type(region) == FL_VALUE_TYPE_NULL) {
    gtk_widget_input_shape_combine_region(GTK_WIDGET(panel->window), nullptr);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (fl_value_get_type(region) != FL_VALUE_TYPE_LIST) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected null or a list of rectangles", nullptr));
  }

  cairo_region_t* shape = cairo_region_create();
  const size_t count = fl_value_get_length(region);
  for (size_t i = 0; i < count; i++) {
    FlValue* rect = fl_value_get_list_value(region, i);
    double v[4];
    gboolean ok = fl_value_get_type(rect) == FL_VALUE_TYPE_LIST &&
                  fl_value_get_length(rect) == 4;
    for (size_t j = 0; ok && j < 4; j++) {
      ok = read_number(fl_value_get_list_value(rect, j), &v[j]);
    }
    if (!ok) {
      cairo_region_destroy(shape);
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad-args", "each rectangle is [x, y, width, height]", nullptr));
    }
    // Round outwards so no interactive pixel is left out.
    const int x = (int)floor(v[0]);
    const int y = (int)floor(v[1]);
    cairo_rectangle_int_t r = {
        x, y, (int)ceil(v[0] + v[2]) - x, (int)ceil(v[1] + v[3]) - y};
    if (r.width > 0 && r.height > 0) cairo_region_union_rectangle(shape, &r);
  }
  gtk_widget_input_shape_combine_region(GTK_WIDGET(panel->window), shape);
  cairo_region_destroy(shape);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static FlMethodResponse* set_keyboard_mode(ShellSurface* self, FlValue* args) {
  FlValue* mode_value = nullptr;
  Panel* panel = target_panel(self, args, "mode", &mode_value);
  if (panel == nullptr) return unknown_view();
  if (mode_value == nullptr ||
      fl_value_get_type(mode_value) != FL_VALUE_TYPE_STRING) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected none, on_demand or exclusive", nullptr));
  }
  const gchar* mode = fl_value_get_string(mode_value);
  if (strcmp(mode, "none") != 0 && strcmp(mode, "on_demand") != 0 &&
      strcmp(mode, "exclusive") != 0) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected none, on_demand or exclusive", nullptr));
  }
#ifdef HAVE_GTK_LAYER_SHELL
  if (self->layer_shell) {
    GtkLayerShellKeyboardMode m = GTK_LAYER_SHELL_KEYBOARD_MODE_NONE;
    if (strcmp(mode, "on_demand") == 0) {
      m = GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND;
    } else if (strcmp(mode, "exclusive") == 0) {
      m = GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE;
    }
    gtk_layer_set_keyboard_mode(panel->window, m);
  }
#endif
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

// Applies to every panel: each output reserves room for its taskbar.
// Arguments: a size (bottom edge), or {"size": n, "edge": "bottom" | "top" |
// "left" | "right"}. A size of 0 reserves nothing (auto-hide).
static FlMethodResponse* set_exclusive_zone(ShellSurface* self, FlValue* args) {
  double zone = 0;
  int edge = ZONE_BOTTOM;
  FlValue* size = args;
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    size = fl_value_lookup_string(args, "size");
    FlValue* e = fl_value_lookup_string(args, "edge");
    if (e == nullptr || fl_value_get_type(e) != FL_VALUE_TYPE_STRING) {
      edge = -1;
    } else {
      const gchar* name = fl_value_get_string(e);
      edge = strcmp(name, "bottom") == 0  ? ZONE_BOTTOM
             : strcmp(name, "top") == 0   ? ZONE_TOP
             : strcmp(name, "left") == 0  ? ZONE_LEFT
             : strcmp(name, "right") == 0 ? ZONE_RIGHT
                                          : -1;
    }
  }
  if (edge < 0 || !read_number(size, &zone) || zone < 0 || zone > 4096) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad-args", "expected a size in logical pixels and an edge", nullptr));
  }
#ifdef HAVE_GTK_LAYER_SHELL
  if (self->layer_shell) {
    self->exclusive_zone = (int)ceil(zone);
    self->zone_edge = edge;
    panel_apply_zone(self, &self->primary);
    for (guint i = 0; i < self->secondary->len; i++) {
      panel_apply_zone(self,
                       static_cast<Panel*>(g_ptr_array_index(self->secondary, i)));
    }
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
    fl_value_set_string_take(info, "multiPanel",
                             fl_value_new_bool(self->multi_panel));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(info));
  } else if (strcmp(method, "getPanels") == 0) {
    g_autoptr(FlValue) panels = panels_info(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(panels));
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
  if (self->sync_source != 0) g_source_remove(self->sync_source);
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) g_signal_handlers_disconnect_by_data(display, self);
  if (self->primary.reserver != nullptr) {
    g_signal_handlers_disconnect_by_data(self->primary.reserver, self);
    gtk_widget_destroy(GTK_WIDGET(self->primary.reserver));
  }
  g_ptr_array_unref(self->secondary);
  g_ptr_array_unref(self->closed);
  g_clear_object(&self->channel);
  g_free(self);
}

void tarsier_shell_surface_register(GtkWindow* window,
                                    FlView* view,
                                    gboolean layer_shell) {
  ShellSurface* self = g_new0(ShellSurface, 1);
  self->primary.window = window;
  self->primary.view = view;
  self->layer_shell = layer_shell;
  self->exclusive_zone = -1;
  self->engine = fl_view_get_engine(view);
  // TARSIER_MULTI_PANEL=0 keeps a single panel.
  self->multi_panel =
      layer_shell && g_strcmp0(g_getenv("TARSIER_MULTI_PANEL"), "0") != 0;
#ifdef HAVE_GTK_LAYER_SHELL
  self->secondary = g_ptr_array_new_with_free_func(secondary_panel_free);
#else
  self->secondary = g_ptr_array_new();
#endif
  self->closed = g_ptr_array_new_with_free_func(g_object_unref);

  if (layer_shell) {
    // Let the compositor show the apps below wherever the shell draws
    // nothing (the desktop area).
    GdkRGBA transparent = {0, 0, 0, 0};
    fl_view_set_background_color(view, &transparent);
  }

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel =
      fl_method_channel_new(fl_engine_get_binary_messenger(self->engine),
                            kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);

#ifdef HAVE_GTK_LAYER_SHELL
  if (layer_shell) {
    GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
    // Place the primary panel now; secondary panels once the engine runs.
    GdkMonitor* primary = pick_monitor(display, nullptr);
    panel_set_monitor(&self->primary, primary);
    self->sync_source = g_idle_add(sync_cb, self);
    g_signal_connect(display, "monitor-added", G_CALLBACK(on_monitor_added),
                     self);
    g_signal_connect(display, "monitor-removed",
                     G_CALLBACK(on_monitor_removed), self);
    g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), self);
  }
#endif

  // The state lives as long as the window.
  g_object_set_data_full(G_OBJECT(window), "tarsier-shell-surface", self,
                         shell_surface_free);
}
