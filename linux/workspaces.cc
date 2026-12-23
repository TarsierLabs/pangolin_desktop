// Copyright 2026 The Tarsier Desktop Authors
// SPDX-License-Identifier: Apache-2.0

#include "workspaces.h"

#include <string.h>

#include <map>
#include <string>
#include <vector>

#ifdef HAVE_EXT_WORKSPACE
#include <gdk/gdk.h>
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#include <wayland-client.h>

#include "ext-workspace-v1-client-protocol.h"
#define TARSIER_WORKSPACES_ENABLED 1
#endif
#endif

static const char kChannelName[] = "io.tarsier/workspaces";

#ifdef TARSIER_WORKSPACES_ENABLED

struct Workspaces;

struct Workspace {
  Workspaces* owner;
  int64_t id;  // ours; stable for the handle's life
  ext_workspace_handle_v1* handle;
  std::string name;
  std::vector<uint32_t> coordinates;
  uint32_t state = 0;
  uint32_t capabilities = 0;
};

struct Workspaces {
  FlMethodChannel* channel = nullptr;
  wl_display* display = nullptr;
  ext_workspace_manager_v1* manager = nullptr;
  bool started = false;
  int64_t next_id = 1;
  // In the order the compositor announced them.
  std::vector<Workspace*> list;
  std::vector<ext_workspace_group_handle_v1*> groups;
};

static void send(Workspaces* self, const char* method, FlValue* args) {
  fl_method_channel_invoke_method(self->channel, method, args, nullptr,
                                  nullptr, nullptr);
}

// --- ext_workspace_handle_v1 events ---------------------------------------

static void ws_id(void* data, ext_workspace_handle_v1* handle, const char* id) {}

static void ws_name(void* data,
                    ext_workspace_handle_v1* handle,
                    const char* name) {
  static_cast<Workspace*>(data)->name = name != nullptr ? name : "";
}

static void ws_coordinates(void* data,
                           ext_workspace_handle_v1* handle,
                           wl_array* coordinates) {
  Workspace* w = static_cast<Workspace*>(data);
  w->coordinates.clear();
  const uint32_t* values = static_cast<const uint32_t*>(coordinates->data);
  const size_t count = coordinates->size / sizeof(uint32_t);
  for (size_t i = 0; i < count; i++) w->coordinates.push_back(values[i]);
}

static void ws_state(void* data, ext_workspace_handle_v1* handle,
                     uint32_t state) {
  static_cast<Workspace*>(data)->state = state;
}

static void ws_capabilities(void* data,
                            ext_workspace_handle_v1* handle,
                            uint32_t capabilities) {
  static_cast<Workspace*>(data)->capabilities = capabilities;
}

static void ws_removed(void* data, ext_workspace_handle_v1* handle) {
  Workspace* w = static_cast<Workspace*>(data);
  Workspaces* self = w->owner;
  for (auto it = self->list.begin(); it != self->list.end(); ++it) {
    if (*it == w) {
      self->list.erase(it);
      break;
    }
  }
  ext_workspace_handle_v1_destroy(handle);
  delete w;
  // The manager's done event follows and sends the new list.
}

static const ext_workspace_handle_v1_listener kWorkspaceListener = {
    ws_id, ws_name, ws_coordinates, ws_state, ws_capabilities, ws_removed,
};

// --- ext_workspace_group_handle_v1 events (only kept to be destroyed) ------

static void group_capabilities(void*, ext_workspace_group_handle_v1*,
                               uint32_t) {}
static void group_output_enter(void*, ext_workspace_group_handle_v1*,
                               wl_output*) {}
static void group_output_leave(void*, ext_workspace_group_handle_v1*,
                               wl_output*) {}
static void group_workspace_enter(void*, ext_workspace_group_handle_v1*,
                                  ext_workspace_handle_v1*) {}
static void group_workspace_leave(void*, ext_workspace_group_handle_v1*,
                                  ext_workspace_handle_v1*) {}
static void group_removed(void* data, ext_workspace_group_handle_v1* group) {
  Workspaces* self = static_cast<Workspaces*>(data);
  for (auto it = self->groups.begin(); it != self->groups.end(); ++it) {
    if (*it == group) {
      self->groups.erase(it);
      break;
    }
  }
  ext_workspace_group_handle_v1_destroy(group);
}

static const ext_workspace_group_handle_v1_listener kGroupListener = {
    group_capabilities,    group_output_enter,    group_output_leave,
    group_workspace_enter, group_workspace_leave, group_removed,
};

// --- ext_workspace_manager_v1 events ---------------------------------------

static void manager_workspace_group(void* data,
                                    ext_workspace_manager_v1* manager,
                                    ext_workspace_group_handle_v1* group) {
  Workspaces* self = static_cast<Workspaces*>(data);
  self->groups.push_back(group);
  ext_workspace_group_handle_v1_add_listener(group, &kGroupListener, self);
}

static void manager_workspace(void* data,
                              ext_workspace_manager_v1* manager,
                              ext_workspace_handle_v1* handle) {
  Workspaces* self = static_cast<Workspaces*>(data);
  Workspace* w = new Workspace();
  w->owner = self;
  w->id = self->next_id++;
  w->handle = handle;
  self->list.push_back(w);
  ext_workspace_handle_v1_add_listener(handle, &kWorkspaceListener, w);
}

// All changes of one update have arrived: send the whole list.
static void manager_done(void* data, ext_workspace_manager_v1* manager) {
  Workspaces* self = static_cast<Workspaces*>(data);
  g_autoptr(FlValue) list = fl_value_new_list();
  for (Workspace* w : self->list) {
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "id", fl_value_new_int(w->id));
    fl_value_set_string_take(map, "name", fl_value_new_string(w->name.c_str()));
    fl_value_set_string_take(
        map, "active",
        fl_value_new_bool(w->state & EXT_WORKSPACE_HANDLE_V1_STATE_ACTIVE));
    fl_value_set_string_take(
        map, "urgent",
        fl_value_new_bool(w->state & EXT_WORKSPACE_HANDLE_V1_STATE_URGENT));
    fl_value_set_string_take(
        map, "hidden",
        fl_value_new_bool(w->state & EXT_WORKSPACE_HANDLE_V1_STATE_HIDDEN));
    fl_value_set_string_take(
        map, "canActivate",
        fl_value_new_bool(w->capabilities &
                          EXT_WORKSPACE_HANDLE_V1_WORKSPACE_CAPABILITIES_ACTIVATE));
    FlValue* coordinates = fl_value_new_list();
    for (uint32_t c : w->coordinates) {
      fl_value_append_take(coordinates, fl_value_new_int(c));
    }
    fl_value_set_string_take(map, "coordinates", coordinates);
    fl_value_append_take(list, map);
  }
  send(self, "workspaces", list);
}

static void manager_finished(void* data, ext_workspace_manager_v1* manager) {
  Workspaces* self = static_cast<Workspaces*>(data);
  ext_workspace_manager_v1_destroy(manager);
  self->manager = nullptr;
  send(self, "finished", nullptr);
}

static const ext_workspace_manager_v1_listener kManagerListener = {
    manager_workspace_group,
    manager_workspace,
    manager_done,
    manager_finished,
};

// --- registry (bound once, on a private queue) -----------------------------

static void registry_global(void* data,
                            wl_registry* registry,
                            uint32_t name,
                            const char* interface,
                            uint32_t version) {
  Workspaces* self = static_cast<Workspaces*>(data);
  if (self->manager != nullptr ||
      strcmp(interface, ext_workspace_manager_v1_interface.name) != 0) {
    return;
  }
  self->manager = static_cast<ext_workspace_manager_v1*>(
      wl_registry_bind(registry, name, &ext_workspace_manager_v1_interface, 1));
  // Its events (and those of the handles it creates) go to the default
  // queue, which GDK dispatches from the GLib main loop.
  wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(self->manager), nullptr);
  ext_workspace_manager_v1_add_listener(self->manager, &kManagerListener,
                                        self);
}

static void registry_global_remove(void*, wl_registry*, uint32_t) {}

static const wl_registry_listener kRegistryListener = {
    registry_global,
    registry_global_remove,
};

static gboolean start(Workspaces* self) {
  if (self->started) return self->manager != nullptr;
  self->started = true;

  GdkDisplay* gdk_display = gdk_display_get_default();
  if (gdk_display == nullptr || !GDK_IS_WAYLAND_DISPLAY(gdk_display)) {
    return FALSE;
  }
  self->display = gdk_wayland_display_get_wl_display(gdk_display);

  wl_event_queue* queue = wl_display_create_queue(self->display);
  wl_registry* registry = wl_display_get_registry(self->display);
  wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(registry), queue);
  wl_registry_add_listener(registry, &kRegistryListener, self);
  wl_display_roundtrip_queue(self->display, queue);
  wl_registry_destroy(registry);
  wl_event_queue_destroy(queue);

  if (self->manager == nullptr) {
    g_message("workspaces: compositor has no ext-workspace-v1");
    return FALSE;
  }
  wl_display_flush(self->display);
  return TRUE;
}

static FlMethodResponse* handle_call(Workspaces* self,
                                     const gchar* method,
                                     FlValue* args) {
  if (strcmp(method, "start") == 0) {
    g_autoptr(FlValue) ok = fl_value_new_bool(start(self));
    return FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
  }
  if (self->manager == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "unavailable", "ext-workspace is not available", nullptr));
  }
  if (strcmp(method, "activate") == 0) {
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_INT) {
      return FL_METHOD_RESPONSE(
          fl_method_error_response_new("bad-args", "expected an id", nullptr));
    }
    const int64_t id = fl_value_get_int(args);
    for (Workspace* w : self->list) {
      if (w->id != id) continue;
      ext_workspace_handle_v1_activate(w->handle);
      // Requests take effect together on commit.
      ext_workspace_manager_v1_commit(self->manager);
      wl_display_flush(self->display);
      return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "unknown-workspace", "no such workspace (removed?)", nullptr));
  }
  return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
}

static void workspaces_free(gpointer data) {
  Workspaces* self = static_cast<Workspaces*>(data);
  for (Workspace* w : self->list) {
    ext_workspace_handle_v1_destroy(w->handle);
    delete w;
  }
  for (ext_workspace_group_handle_v1* g : self->groups) {
    ext_workspace_group_handle_v1_destroy(g);
  }
  if (self->manager != nullptr) {
    ext_workspace_manager_v1_stop(self->manager);
    ext_workspace_manager_v1_destroy(self->manager);
  }
  g_clear_object(&self->channel);
  delete self;
}

#else  // !TARSIER_WORKSPACES_ENABLED

struct Workspaces {
  FlMethodChannel* channel = nullptr;
};

static FlMethodResponse* handle_call(Workspaces* self,
                                     const gchar* method,
                                     FlValue* args) {
  if (strcmp(method, "start") == 0) {
    // Built without Wayland support: no workspace switcher.
    g_autoptr(FlValue) ok = fl_value_new_bool(FALSE);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
  }
  return FL_METHOD_RESPONSE(fl_method_error_response_new(
      "unavailable", "built without ext-workspace support", nullptr));
}

static void workspaces_free(gpointer data) {
  Workspaces* self = static_cast<Workspaces*>(data);
  g_clear_object(&self->channel);
  delete self;
}

#endif  // TARSIER_WORKSPACES_ENABLED

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  Workspaces* self = static_cast<Workspaces*>(user_data);
  g_autoptr(FlMethodResponse) response =
      handle_call(self, fl_method_call_get_name(method_call),
                  fl_method_call_get_args(method_call));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("workspaces: failed to respond: %s", error->message);
  }
}

void tarsier_workspaces_register(FlView* view) {
  Workspaces* self = new Workspaces();
  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel =
      fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                            kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  g_object_set_data_full(G_OBJECT(view), "tarsier-workspaces", self,
                         workspaces_free);
}
