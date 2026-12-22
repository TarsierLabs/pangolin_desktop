#include "window_guard.h"

#include <cstring>

static const char kChannelName[] = "io.tarsier/window";

typedef struct {
  GtkWindow* window;  // Not owned: the guard lives as long as the window.
  FlMethodChannel* channel;
  gboolean guarded;
  gboolean closing;
} WindowGuard;

static gboolean on_delete(GtkWidget* widget, GdkEvent* event,
                          gpointer user_data) {
  WindowGuard* self = static_cast<WindowGuard*>(user_data);
  if (!self->guarded || self->closing) return FALSE;  // close normally
  fl_method_channel_invoke_method(self->channel, "closeRequested", nullptr,
                                  nullptr, nullptr, nullptr);
  return TRUE;  // Dart decides, and calls "close" if it may go.
}

// Closing destroys the view and its engine, so it must not happen inside
// the engine's method-call callback.
static gboolean close_idle(gpointer data) {
  gtk_window_close(GTK_WINDOW(data));
  return G_SOURCE_REMOVE;
}

static FlMethodResponse* bad_args(const char* message) {
  return FL_METHOD_RESPONSE(
      fl_method_error_response_new("bad-args", message, nullptr));
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  WindowGuard* self = static_cast<WindowGuard*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "setCloseGuard") == 0) {
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_BOOL) {
      response = bad_args("expected a bool");
    } else {
      self->guarded = fl_value_get_bool(args);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else if (strcmp(method, "setTitle") == 0) {
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
      response = bad_args("expected a string");
    } else {
      gtk_window_set_title(self->window, fl_value_get_string(args));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else if (strcmp(method, "close") == 0) {
    self->closing = TRUE;
    g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, close_idle,
                    g_object_ref(self->window), g_object_unref);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("window_guard: failed to respond: %s", error->message);
  }
}

static void window_guard_free(gpointer data) {
  WindowGuard* self = static_cast<WindowGuard*>(data);
  g_clear_object(&self->channel);
  g_free(self);
}

void tarsier_window_guard_register(GtkWindow* window, FlView* view) {
  WindowGuard* self = g_new0(WindowGuard, 1);
  self->window = window;

  FlEngine* engine = fl_view_get_engine(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                                        kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  g_signal_connect(window, "delete-event", G_CALLBACK(on_delete), self);

  g_object_set_data_full(G_OBJECT(window), "tarsier-window-guard", self,
                         window_guard_free);
}

void tarsier_window_guard_send_arguments(GtkWindow* window,
                                         const gchar* const* args) {
  WindowGuard* self = static_cast<WindowGuard*>(
      g_object_get_data(G_OBJECT(window), "tarsier-window-guard"));
  if (self == nullptr) return;
  g_autoptr(FlValue) list = fl_value_new_list();
  for (const gchar* const* a = args; a != nullptr && *a != nullptr; a++) {
    fl_value_append_take(list, fl_value_new_string(*a));
  }
  fl_method_channel_invoke_method(self->channel, "arguments", list, nullptr,
                                  nullptr, nullptr);
}