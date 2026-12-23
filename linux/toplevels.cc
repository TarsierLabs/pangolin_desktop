// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0

#include "toplevels.h"

#include <string.h>

#include <map>
#include <set>
#include <string>

#ifdef HAVE_FOREIGN_TOPLEVEL
#include <gdk/gdk.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#include <wayland-client.h>

#include "wlr-foreign-toplevel-management-unstable-v1-client-protocol.h"
#define TARSIER_TOPLEVELS_ENABLED 1
#endif
#endif

static const char kChannelName[] = "io.tarsier/toplevels";

#ifdef TARSIER_TOPLEVELS_ENABLED

struct Toplevels;

struct Toplevel {
  Toplevels* owner;
  int64_t id;
  zwlr_foreign_toplevel_handle_v1* handle;
  std::string title;
  std::string app_id;
  bool maximized = false;
  bool minimized = false;
  bool activated = false;
  bool fullscreen = false;
  int64_t parent = -1;
  // wl_output protocol ids (the same ids shell_surface.cc reports).
  std::set<uint32_t> outputs;
};

struct Toplevels {
  FlMethodChannel* channel = nullptr;
  wl_display* display = nullptr;
  wl_seat* seat = nullptr;
  zwlr_foreign_toplevel_manager_v1* manager = nullptr;
  bool started = false;
  int64_t next_id = 1;
  std::map<int64_t, Toplevel*> by_id;
  std::map<zwlr_foreign_toplevel_handle_v1*, Toplevel*> by_handle;
};

static void send(Toplevels* self, const char* method, FlValue* args) {
  fl_method_channel_invoke_method(self->channel, method, args, nullptr,
                                  nullptr, nullptr);
}

// --- zwlr_foreign_toplevel_handle_v1 events -------------------------------

static void handle_title(void* data,
                         zwlr_foreign_toplevel_handle_v1* handle,
                         const char* title) {
  static_cast<Toplevel*>(data)->title = title != nullptr ? title : "";
}

static void handle_app_id(void* data,
                          zwlr_foreign_toplevel_handle_v1* handle,
                          const char* app_id) {
  static_cast<Toplevel*>(data)->app_id = app_id != nullptr ? app_id : "";
}

static void handle_output_enter(void* data,
                                zwlr_foreign_toplevel_handle_v1* handle,
                                wl_output* output) {
  if (output == nullptr) return;
  static_cast<Toplevel*>(data)->outputs.insert(
      wl_proxy_get_id(reinterpret_cast<wl_proxy*>(output)));
}

static void handle_output_leave(void* data,
                                zwlr_foreign_toplevel_handle_v1* handle,
                                wl_output* output) {
  if (output == nullptr) return;
  static_cast<Toplevel*>(data)->outputs.erase(
      wl_proxy_get_id(reinterpret_cast<wl_proxy*>(output)));
}

static void handle_state(void* data,
                         zwlr_foreign_toplevel_handle_v1* handle,
                         wl_array* state) {
  Toplevel* t = static_cast<Toplevel*>(data);
  t->maximized = t->minimized = t->activated = t->fullscreen = false;
  const uint32_t* values = static_cast<const uint32_t*>(state->data);
  const size_t count = state->size / sizeof(uint32_t);
  for (size_t i = 0; i < count; i++) {
    switch (values[i]) {
      case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MAXIMIZED:
        t->maximized = true;
        break;
      case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_MINIMIZED:
        t->minimized = true;
        break;
      case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_ACTIVATED:
        t->activated = true;
        break;
      case ZWLR_FOREIGN_TOPLEVEL_HANDLE_V1_STATE_FULLSCREEN:
        t->fullscreen = true;
        break;
      default:
        break;
    }
  }
}

static void handle_done(void* data, zwlr_foreign_toplevel_handle_v1* handle) {
  Toplevel* t = static_cast<Toplevel*>(data);
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "id", fl_value_new_int(t->id));
  fl_value_set_string_take(map, "title", fl_value_new_string(t->title.c_str()));
  fl_value_set_string_take(map, "appId",
                           fl_value_new_string(t->app_id.c_str()));
  fl_value_set_string_take(map, "maximized", fl_value_new_bool(t->maximized));
  fl_value_set_string_take(map, "minimized", fl_value_new_bool(t->minimized));
  fl_value_set_string_take(map, "activated", fl_value_new_bool(t->activated));
  fl_value_set_string_take(map, "fullscreen",
                           fl_value_new_bool(t->fullscreen));
  fl_value_set_string_take(
      map, "parent",
      t->parent >= 0 ? fl_value_new_int(t->parent) : fl_value_new_null());
  FlValue* outputs = fl_value_new_list();
  for (uint32_t output : t->outputs) {
    fl_value_append_take(outputs, fl_value_new_int(output));
  }
  fl_value_set_string_take(map, "outputs", outputs);
  send(t->owner, "changed", map);
}

static void handle_closed(void* data,
                          zwlr_foreign_toplevel_handle_v1* handle) {
  Toplevel* t = static_cast<Toplevel*>(data);
  Toplevels* self = t->owner;
  g_autoptr(FlValue) id = fl_value_new_int(t->id);
  send(self, "closed", id);
  self->by_id.erase(t->id);
  self->by_handle.erase(handle);
  zwlr_foreign_toplevel_handle_v1_destroy(handle);
  delete t;
}

static void handle_parent(void* data,
                          zwlr_foreign_toplevel_handle_v1* handle,
                          zwlr_foreign_toplevel_handle_v1* parent) {
  Toplevel* t = static_cast<Toplevel*>(data);
  t->parent = -1;
  if (parent == nullptr) return;
  auto it = t->owner->by_handle.find(parent);
  if (it != t->owner->by_handle.end()) t->parent = it->second->id;
}

static const zwlr_foreign_toplevel_handle_v1_listener kHandleListener = {
    handle_title,  handle_app_id, handle_output_enter, handle_output_leave,
    handle_state,  handle_done,   handle_closed,       handle_parent,
};

// --- zwlr_foreign_toplevel_manager_v1 events ------------------------------

static void manager_toplevel(void* data,
                             zwlr_foreign_toplevel_manager_v1* manager,
                             zwlr_foreign_toplevel_handle_v1* handle) {
  Toplevels* self = static_cast<Toplevels*>(data);
  Toplevel* t = new Toplevel();
  t->owner = self;
  t->id = self->next_id++;
  t->handle = handle;
  self->by_id[t->id] = t;
  self->by_handle[handle] = t;
  zwlr_foreign_toplevel_handle_v1_add_listener(handle, &kHandleListener, t);
}

static void manager_finished(void* data,
                             zwlr_foreign_toplevel_manager_v1* manager) {
  Toplevels* self = static_cast<Toplevels*>(data);
  zwlr_foreign_toplevel_manager_v1_destroy(manager);
  self->manager = nullptr;
  send(self, "finished", nullptr);
}

static const zwlr_foreign_toplevel_manager_v1_listener kManagerListener = {
    manager_toplevel,
    manager_finished,
};

// --- registry (bound once, on a private queue) -----------------------------

static void registry_global(void* data,
                            wl_registry* registry,
                            uint32_t name,
                            const char* interface,
                            uint32_t version) {
  Toplevels* self = static_cast<Toplevels*>(data);
  if (self->manager != nullptr ||
      strcmp(interface, zwlr_foreign_toplevel_manager_v1_interface.name) != 0) {
    return;
  }
  const uint32_t bind_version = version < 3 ? version : 3;
  self->manager = static_cast<zwlr_foreign_toplevel_manager_v1*>(
      wl_registry_bind(registry, name,
                       &zwlr_foreign_toplevel_manager_v1_interface,
                       bind_version));
  // Events for the manager and its handles go to the default queue, which
  // GDK dispatches from the GLib main loop (on this thread).
  wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(self->manager), nullptr);
  zwlr_foreign_toplevel_manager_v1_add_listener(self->manager,
                                                &kManagerListener, self);
}

static void registry_global_remove(void* data,
                                   wl_registry* registry,
                                   uint32_t name) {}

static const wl_registry_listener kRegistryListener = {
    registry_global,
    registry_global_remove,
};

// Binds the manager. Uses a private queue for the registry round trip so no
// GDK event is dispatched re-entrantly.
static gboolean start(Toplevels* self) {
  if (self->started) return self->manager != nullptr;
  self->started = true;

  GdkDisplay* gdk_display = gdk_display_get_default();
  if (gdk_display == nullptr || !GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
    return FALSE;
  }
  self->display = gdk_wayland_display_get_wl_display(gdk_display);
  GdkSeat* gdk_seat = gdk_display_get_default_seat(gdk_display);
  if (gdk_seat != nullptr) self->seat = gdk_wayland_seat_get_wl_seat(gdk_seat);

  wl_event_queue* queue = wl_display_create_queue(self->display);
  wl_registry* registry = wl_display_get_registry(self->display);
  wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(registry), queue);
  wl_registry_add_listener(registry, &kRegistryListener, self);
  wl_display_roundtrip_queue(self->display, queue);
  wl_registry_destroy(registry);
  wl_event_queue_destroy(queue);

  if (self->manager == nullptr) {
    g_message("toplevels: compositor has no wlr-foreign-toplevel-management");
    return FALSE;
  }
  wl_display_flush(self->display);
  return TRUE;
}

static Toplevel* lookup(Toplevels* self, FlValue* id_value) {
  if (id_value == nullptr || fl_value_get_type(id_value) != FL_VALUE_TYPE_INT) {
    return nullptr;
  }
  auto it = self->by_id.find(fl_value_get_int(id_value));
  return it == self->by_id.end() ? nullptr : it->second;
}

// [id, bool] → toplevel and flag.
static Toplevel* lookup_pair(Toplevels* self, FlValue* args, bool* flag) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_LIST ||
      fl_value_get_length(args) != 2) {
    return nullptr;
  }
  FlValue* b = fl_value_get_list_value(args, 1);
  if (fl_value_get_type(b) != FL_VALUE_TYPE_BOOL) return nullptr;
  *flag = fl_value_get_bool(b);
  return lookup(self, fl_value_get_list_value(args, 0));
}

static FlMethodResponse* handle_call(Toplevels* self,
                                     const gchar* method,
                                     FlValue* args) {
  if (strcmp(method, "start") == 0) {
    g_autoptr(FlValue) ok = fl_value_new_bool(start(self));
    return FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
  }
  if (self->manager == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "unavailable", "foreign-toplevel is not available", nullptr));
  }

  Toplevel* t = nullptr;
  bool flag = false;
  if (strcmp(method, "activate") == 0) {
    t = lookup(self, args);
    if (t != nullptr && self->seat != nullptr) {
      zwlr_foreign_toplevel_handle_v1_activate(t->handle, self->seat);
    }
  } else if (strcmp(method, "close") == 0) {
    t = lookup(self, args);
    if (t != nullptr) zwlr_foreign_toplevel_handle_v1_close(t->handle);
  } else if (strcmp(method, "setMinimized") == 0) {
    t = lookup_pair(self, args, &flag);
    if (t != nullptr) {
      if (flag) {
        zwlr_foreign_toplevel_handle_v1_set_minimized(t->handle);
      } else {
        zwlr_foreign_toplevel_handle_v1_unset_minimized(t->handle);
      }
    }
  } else if (strcmp(method, "setMaximized") == 0) {
    t = lookup_pair(self, args, &flag);
    if (t != nullptr) {
      if (flag) {
        zwlr_foreign_toplevel_handle_v1_set_maximized(t->handle);
      } else {
        zwlr_foreign_toplevel_handle_v1_unset_maximized(t->handle);
      }
    }
  } else if (strcmp(method, "setFullscreen") == 0) {
    t = lookup_pair(self, args, &flag);
    if (t != nullptr) {
      const uint32_t version =
          wl_proxy_get_version(reinterpret_cast<wl_proxy*>(t->handle));
      if (version < 2) {
        return FL_METHOD_RESPONSE(fl_method_error_response_new(
            "unsupported", "fullscreen needs protocol version 2", nullptr));
      }
      if (flag) {
        zwlr_foreign_toplevel_handle_v1_set_fullscreen(t->handle, nullptr);
      } else {
        zwlr_foreign_toplevel_handle_v1_unset_fullscreen(t->handle);
      }
    }
  } else {
    return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  if (t == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "unknown-window", "no such window (closed?)", nullptr));
  }
  wl_display_flush(self->display);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

static void toplevels_free(gpointer data) {
  Toplevels* self = static_cast<Toplevels*>(data);
  for (auto& entry : self->by_id) {
    zwlr_foreign_toplevel_handle_v1_destroy(entry.second->handle);
    delete entry.second;
  }
  if (self->manager != nullptr) {
    zwlr_foreign_toplevel_manager_v1_stop(self->manager);
    zwlr_foreign_toplevel_manager_v1_destroy(self->manager);
  }
  g_clear_object(&self->channel);
  delete self;
}

#else  // !TARSIER_TOPLEVELS_ENABLED

struct Toplevels {
  FlMethodChannel* channel = nullptr;
};

static FlMethodResponse* handle_call(Toplevels* self,
                                     const gchar* method,
                                     FlValue* args) {
  if (strcmp(method, "start") == 0) {
    // Built without Wayland support: the shell uses its in-process windows.
    g_autoptr(FlValue) ok = fl_value_new_bool(FALSE);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
  }
  return FL_METHOD_RESPONSE(fl_method_error_response_new(
      "unavailable", "built without foreign-toplevel support", nullptr));
}

static void toplevels_free(gpointer data) {
  Toplevels* self = static_cast<Toplevels*>(data);
  g_clear_object(&self->channel);
  delete self;
}

#endif  // TARSIER_TOPLEVELS_ENABLED

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  Toplevels* self = static_cast<Toplevels*>(user_data);
  g_autoptr(FlMethodResponse) response =
      handle_call(self, fl_method_call_get_name(method_call),
                  fl_method_call_get_args(method_call));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("toplevels: failed to respond: %s", error->message);
  }
}

void tarsier_toplevels_register(FlView* view) {
  Toplevels* self = new Toplevels();
  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel =
      fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                            kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  g_object_set_data_full(G_OBJECT(view), "tarsier-toplevels", self,
                         toplevels_free);
}
