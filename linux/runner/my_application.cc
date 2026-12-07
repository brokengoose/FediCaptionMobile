#include "my_application.h"

#include <cmath>
#include <cstdint>
#include <cstring>

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  FlMethodChannel* system_colors_channel;
  GtkWidget* main_window;
  GDBusConnection* session_bus;
  guint portal_signal_id;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static int64_t RgbaToArgb(double r, double g, double b) {
  auto clamp_byte = [](double v) -> uint32_t {
    if (v < 0.0) v = 0.0;
    if (v > 1.0) v = 1.0;
    return static_cast<uint32_t>(std::lround(v * 255.0)) & 0xFFu;
  };
  uint32_t argb =
      0xFF000000u | (clamp_byte(r) << 16) | (clamp_byte(g) << 8) | clamp_byte(b);
  return static_cast<int64_t>(argb);
}

static bool ReadPortalAccentColor(GDBusConnection* bus, int64_t* out_argb) {
  if (bus == nullptr || out_argb == nullptr) return false;
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
      "org.freedesktop.portal.Settings", "Read",
      g_variant_new("(ss)", "org.freedesktop.appearance", "accent-color"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 250, nullptr, &error);
  if (reply == nullptr) return false;

  g_autoptr(GVariant) outer = nullptr;
  g_variant_get(reply, "(v)", &outer);
  if (outer == nullptr) return false;

  g_autoptr(GVariant) inner = nullptr;
  if (g_variant_is_of_type(outer, G_VARIANT_TYPE_VARIANT)) {
    inner = g_variant_get_variant(outer);
  } else {
    inner = g_variant_ref(outer);
  }
  if (inner == nullptr || !g_variant_is_of_type(inner, G_VARIANT_TYPE("(ddd)"))) {
    return false;
  }

  double r = 0.0, g = 0.0, b = 0.0;
  g_variant_get(inner, "(ddd)", &r, &g, &b);
  // Portal spec: values outside [0, 1] mean "no preference / unset".
  if (r < 0.0 || r > 1.0 || g < 0.0 || g > 1.0 || b < 0.0 || b > 1.0) {
    return false;
  }
  *out_argb = RgbaToArgb(r, g, b);
  return true;
}

static bool ReadGtkAccentColor(GtkWidget* widget, int64_t* out_argb) {
  if (widget == nullptr || out_argb == nullptr) return false;
  GtkStyleContext* ctx = gtk_widget_get_style_context(widget);
  if (ctx == nullptr) return false;
  GdkRGBA rgba;
  if (gtk_style_context_lookup_color(ctx, "accent_bg_color", &rgba) ||
      gtk_style_context_lookup_color(ctx, "theme_selected_bg_color", &rgba)) {
    if (rgba.alpha > 0.0) {
      *out_argb = RgbaToArgb(rgba.red, rgba.green, rgba.blue);
      return true;
    }
  }
  return false;
}

static FlValue* BuildLinuxSystemColors(MyApplication* self) {
  int64_t argb = 0;
  bool found = ReadPortalAccentColor(self->session_bus, &argb) ||
               ReadGtkAccentColor(self->main_window, &argb);
  if (!found) {
    return fl_value_new_null();
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "accentColor", fl_value_new_int(argb));
  return map;
}

static void system_colors_method_call_cb(FlMethodChannel* channel,
                                         FlMethodCall* method_call,
                                         gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "getSystemColors") == 0) {
    g_autoptr(FlValue) value = BuildLinuxSystemColors(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

static void push_linux_system_colors(MyApplication* self) {
  if (self->system_colors_channel == nullptr) return;
  g_autoptr(FlValue) value = BuildLinuxSystemColors(self);
  fl_method_channel_invoke_method(self->system_colors_channel,
                                  "systemColorsChanged", value, nullptr,
                                  nullptr, nullptr);
}

static void portal_setting_changed_cb(GDBusConnection* connection,
                                      const gchar* sender_name,
                                      const gchar* object_path,
                                      const gchar* interface_name,
                                      const gchar* signal_name,
                                      GVariant* parameters,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (parameters == nullptr ||
      !g_variant_is_of_type(parameters, G_VARIANT_TYPE("(ssv)"))) {
    return;
  }
  const gchar* ns = nullptr;
  const gchar* key = nullptr;
  g_autoptr(GVariant) val = nullptr;
  g_variant_get(parameters, "(&s&sv)", &ns, &key, &val);
  if (ns != nullptr && key != nullptr &&
      strcmp(ns, "org.freedesktop.appearance") == 0 &&
      strcmp(key, "accent-color") == 0) {
    push_linux_system_colors(self);
  }
}

static void gtk_theme_changed_cb(GObject* object,
                                 GParamSpec* pspec,
                                 gpointer user_data) {
  push_linux_system_colors(MY_APPLICATION(user_data));
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1160, 820);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_title(header_bar, "FediCaption");
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "FediCaption");

  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path = g_build_filename(
        exe_dir, "data", "flutter_assets", "assets", "icon", "app_icon.png",
        nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_IS_REGULAR)) {
      gtk_window_set_icon_from_file(window, icon_path, nullptr);
    }
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  self->main_window = GTK_WIDGET(window);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->system_colors_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "io.github.brokengoose.fedicaption/system_colors",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->system_colors_channel, system_colors_method_call_cb, self, nullptr);

  self->session_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
  if (self->session_bus != nullptr) {
    self->portal_signal_id = g_dbus_connection_signal_subscribe(
        self->session_bus, "org.freedesktop.portal.Desktop",
        "org.freedesktop.portal.Settings", "SettingChanged",
        "/org/freedesktop/portal/desktop", nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
        portal_setting_changed_cb, self, nullptr);
  }
  GtkSettings* gtk_settings = gtk_settings_get_default();
  if (gtk_settings != nullptr) {
    g_signal_connect_object(gtk_settings, "notify::gtk-theme-name",
                            G_CALLBACK(gtk_theme_changed_cb), self,
                            static_cast<GConnectFlags>(0));
  }

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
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
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->session_bus != nullptr && self->portal_signal_id != 0) {
    g_dbus_connection_signal_unsubscribe(self->session_bus,
                                         self->portal_signal_id);
    self->portal_signal_id = 0;
  }
  g_clear_object(&self->session_bus);
  g_clear_object(&self->system_colors_channel);
  self->main_window = nullptr;
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
