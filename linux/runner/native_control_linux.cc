#include "native_control_linux.h"

#include <gdk/gdkwayland.h>
#include <glib/gstdio.h>
#include <sys/stat.h>

#include <cstring>

namespace {

// The picture the tracker takes, as on the Mac (`ClipboardImageTooLarge`).
constexpr goffset kPictureLimit = 20 * 1024 * 1024;
// Cmd-Q on the Mac waits for `beforeQuit` this long, and so does the close.
constexpr guint kBeforeQuitSeconds = 3;
// A window that does not answer the quit's question within this asks none.
constexpr guint kQuestionSeconds = 5;
// The size is told once it stops changing, not at every step of a drag.
constexpr guint kResizeQuietMs = 400;
// The desktop's notification server and its interface (task 112).
constexpr gchar kNotifications[] = "org.freedesktop.Notifications";
constexpr gchar kNotificationsPath[] = "/org/freedesktop/Notifications";
// The token a press on a banner brings is the window's to raise itself
// with only so long: KWin's tokens are for the moment of the press.
constexpr gint64 kTokenMicroseconds = 30 * G_USEC_PER_SEC;
// The desktop portal, through which KDE's dialog takes a picture.
constexpr gchar kPortal[] = "org.freedesktop.portal.Desktop";
constexpr gchar kPortalPath[] = "/org/freedesktop/portal/desktop";
// Plasma's keyboard layouts (task 410): the html tab's page types in them.
constexpr gchar kKeyboard[] = "org.kde.keyboard";
constexpr gchar kKeyboardPath[] = "/Layouts";
constexpr gchar kKeyboardInterface[] = "org.kde.KeyboardLayouts";
// Where KWin takes the layouts from when Plasma's settings name none.
constexpr gchar kLocale[] = "org.freedesktop.locale1";
constexpr gchar kLocalePath[] = "/org/freedesktop/locale1";
// A question to the bus about the keyboard waits this long at most.
constexpr gint kKeyboardAskMs = 500;

struct NativeControl {
  GtkApplication* application;
  GtkWindow* window;
  FlView* view;
  FlMethodChannel* control;
  FlMethodChannel* to_window;
  // The quit asked Dart and may close the window now.
  gboolean may_close;
  // A quit is under way: a second close or `quit` waits for it.
  gboolean quitting;
  // The quit's current step answered or timed out: the other one is late.
  guint quit_step;
  guint resize_source;
  gboolean iconified;
  // KWin said that nobody sees the window ([visibility_changed]).
  gboolean obscured;
  gboolean fullscreen;
  // The room a maximized window had, which Wayland tells no program
  // otherwise: a window out of maximized is kept inside it. 0 while
  // unknown.
  gint bound_width;
  gint bound_height;
  // The size of the monitor that room was on: another has other room.
  gint bound_screen_width;
  gint bound_screen_height;
  // The least size of the window as Dart last said it, before the screen
  // limits it; 0 before that.
  gint least_width;
  gint least_height;
  // The window opened maximized on Wayland and asks for its size once more
  // when it first becomes active ([maximize_anew]).
  gboolean ask_size_again;
  // What Dart last heard of [window_in_sight], asked or told: the window
  // shows only at Flutter's first frame, after Dart asked.
  gboolean told_in_sight;
  // The session bus, for the notification server and the portal; null
  // when there is none.
  GDBusConnection* bus;
  // The activation token each banner's press brought, by its number.
  GHashTable* tokens;
  // The picture being taken through the portal, one at a time.
  struct Shot* shot;
};

NativeControl* control_state = nullptr;

// MARK: Answers

void respond(FlMethodCall* call, FlValue* value) {
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_success(call, value, &error)) {
    g_warning("native_control: %s", error->message);
  }
}

void respond_error(FlMethodCall* call, const gchar* code,
                   const gchar* message) {
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_error(call, code, message, nullptr, &error)) {
    g_warning("native_control: %s", error->message);
  }
}

const gchar* string_argument(FlValue* arguments, const gchar* name) {
  if (arguments == nullptr ||
      fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(arguments, name);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

gboolean bool_argument(FlValue* arguments, const gchar* name) {
  if (arguments == nullptr ||
      fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
    return FALSE;
  }
  FlValue* value = fl_value_lookup_string(arguments, name);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL &&
         fl_value_get_bool(value);
}

gdouble number_argument(FlValue* arguments, const gchar* name) {
  if (arguments == nullptr ||
      fl_value_get_type(arguments) != FL_VALUE_TYPE_MAP) {
    return -1;
  }
  FlValue* value = fl_value_lookup_string(arguments, name);
  if (value == nullptr) return -1;
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_FLOAT:
      return fl_value_get_float(value);
    case FL_VALUE_TYPE_INT:
      return static_cast<gdouble>(fl_value_get_int(value));
    default:
      return -1;
  }
}

void tell_window(const gchar* method, FlValue* arguments) {
  fl_method_channel_invoke_method(control_state->to_window, method, arguments,
                                  nullptr, nullptr, nullptr);
}

// MARK: Keyboard layouts

// A property of systemd-localed's as a string, or an empty one. It is on
// the system bus, not the session's.
gchar* locale_property(const gchar* name) {
  static GDBusConnection* system = nullptr;
  if (system == nullptr) {
    system = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, nullptr);
  }
  if (system == nullptr) return g_strdup("");
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      system, kLocale, kLocalePath, "org.freedesktop.DBus.Properties",
      "Get", g_variant_new("(ss)", kLocale, name), G_VARIANT_TYPE("(v)"),
      G_DBUS_CALL_FLAGS_NONE, kKeyboardAskMs, nullptr, nullptr);
  if (reply == nullptr) return g_strdup("");
  g_autoptr(GVariant) value = nullptr;
  g_variant_get(reply, "(v)", &value);
  if (!g_variant_is_of_type(value, G_VARIANT_TYPE_STRING)) return g_strdup("");
  return g_variant_dup_string(value, nullptr);
}

// The layout Plasma has now, or -1 without Plasma on the bus.
gint64 keyboard_group() {
  if (control_state->bus == nullptr) return -1;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      control_state->bus, kKeyboard, kKeyboardPath, kKeyboardInterface,
      "getLayout", nullptr, G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE,
      kKeyboardAskMs, nullptr, nullptr);
  if (reply == nullptr) return -1;
  guint32 group = 0;
  g_variant_get(reply, "(u)", &group);
  return group;
}

// A key of kxkbrc's [Layout] as a string, or an empty one.
gchar* kxkb_string(GKeyFile* file, const gchar* key) {
  gchar* value = g_key_file_get_string(file, "Layout", key, nullptr);
  return value != nullptr ? value : g_strdup("");
}

// The layouts Plasma's KWin gives the keyboard, as XKB names, and the one it
// has now: Plasma's settings in kxkbrc when they name layouts (`Use`), its
// xkb options there when they replace the system's (`ResetOldOptions`), and
// systemd-localed's otherwise, as KWin does. Without Plasma on the bus the
// group is -1, and the page keeps its own.
FlValue* keyboard_layouts(gint64 group) {
  g_autofree gchar* layout = locale_property("X11Layout");
  g_autofree gchar* variant = locale_property("X11Variant");
  g_autofree gchar* options = locale_property("X11Options");
  g_autofree gchar* model = locale_property("X11Model");
  const gchar* config = g_get_user_config_dir();
  g_autofree gchar* path = g_build_filename(config, "kxkbrc", nullptr);
  g_autoptr(GKeyFile) file = g_key_file_new();
  if (g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, nullptr)) {
    if (g_key_file_get_boolean(file, "Layout", "Use", nullptr)) {
      g_autofree gchar* list = kxkb_string(file, "LayoutList");
      if (*list != '\0') {
        g_free(layout);
        layout = g_strdup(list);
        g_free(variant);
        variant = kxkb_string(file, "VariantList");
      }
    }
    if (g_key_file_get_boolean(file, "Layout", "ResetOldOptions", nullptr)) {
      g_free(options);
      options = kxkb_string(file, "Options");
    }
    g_autofree gchar* own_model = kxkb_string(file, "Model");
    if (*own_model != '\0') {
      g_free(model);
      model = g_strdup(own_model);
    }
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "layout", fl_value_new_string(layout));
  fl_value_set_string_take(map, "variant", fl_value_new_string(variant));
  fl_value_set_string_take(map, "options", fl_value_new_string(options));
  fl_value_set_string_take(map, "model", fl_value_new_string(model));
  fl_value_set_string_take(map, "group", fl_value_new_int(group));
  return map;
}

// Plasma switched the layout, or changed the list: the window hears all of
// it again, the group the signal names.
void keyboard_said(GDBusConnection* connection, const gchar* sender,
                   const gchar* path, const gchar* interface,
                   const gchar* signal, GVariant* parameters, gpointer data) {
  gint64 group = -1;
  if (g_strcmp0(signal, "layoutChanged") == 0 &&
      g_variant_is_of_type(parameters, G_VARIANT_TYPE("(u)"))) {
    guint32 value = 0;
    g_variant_get(parameters, "(u)", &value);
    group = value;
  } else if (g_strcmp0(signal, "layoutListChanged") == 0) {
    group = keyboard_group();
  } else {
    return;
  }
  g_autoptr(FlValue) layouts = keyboard_layouts(group);
  tell_window("keyboardLayouts", layouts);
}

// MARK: Choosers

struct Choice {
  FlMethodCall* call;
  GtkFileChooserNative* chooser;
};

void chosen(GtkNativeDialog* dialog, gint response, gpointer data) {
  auto* choice = static_cast<Choice*>(data);
  g_autofree gchar* path =
      response == GTK_RESPONSE_ACCEPT
          ? gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(choice->chooser))
          : nullptr;
  g_autoptr(FlValue) value =
      path != nullptr ? fl_value_new_string(path) : fl_value_new_null();
  respond(choice->call, value);
  g_object_unref(choice->call);
  g_object_unref(choice->chooser);
  g_free(choice);
}

// The portal's chooser — under Plasma, KDE's own dialog — answered when the
// owner closes it, however long that is; the window goes on meanwhile.
void choose(FlMethodCall* call, GtkFileChooserAction action,
            const gchar* starting_at, gboolean hidden, const gchar* name) {
  GtkFileChooserNative* chooser = gtk_file_chooser_native_new(
      nullptr, control_state->window, action, nullptr, nullptr);
  GtkFileChooser* file_chooser = GTK_FILE_CHOOSER(chooser);
  // Where it opens is a convenience: a folder that is not there is left.
  if (starting_at != nullptr && g_file_test(starting_at, G_FILE_TEST_IS_DIR)) {
    gtk_file_chooser_set_current_folder(file_chooser, starting_at);
  }
  gtk_file_chooser_set_show_hidden(file_chooser, hidden);
  if (action == GTK_FILE_CHOOSER_ACTION_SAVE) {
    gtk_file_chooser_set_do_overwrite_confirmation(file_chooser, TRUE);
    gtk_file_chooser_set_create_folders(file_chooser, TRUE);
    if (name != nullptr) gtk_file_chooser_set_current_name(file_chooser, name);
  }
  auto* choice = g_new0(Choice, 1);
  choice->call = FL_METHOD_CALL(g_object_ref(call));
  choice->chooser = chooser;
  g_signal_connect(chooser, "response", G_CALLBACK(chosen), choice);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(chooser));
}

// MARK: Clipboard

void files_received(GtkClipboard* clipboard, gchar** uris, gpointer data) {
  auto* call = static_cast<FlMethodCall*>(data);
  g_autoptr(FlValue) paths = fl_value_new_list();
  for (gchar** uri = uris; uri != nullptr && *uri != nullptr; uri++) {
    g_autofree gchar* path = g_filename_from_uri(*uri, nullptr, nullptr);
    if (path != nullptr) fl_value_append_take(paths, fl_value_new_string(path));
  }
  respond(call, paths);
  g_object_unref(call);
}

struct PictureRequest {
  FlMethodCall* call;
  gchar* folder;
  // Written whatever its size: the window makes it smaller.
  gboolean whole;
};

void picture_received(GtkClipboard* clipboard, GdkPixbuf* pixbuf,
                      gpointer data) {
  auto* request = static_cast<PictureRequest*>(data);
  if (pixbuf == nullptr) {
    g_autoptr(FlValue) none = fl_value_new_null();
    respond(request->call, none);
  } else if (g_mkdir_with_parents(request->folder, 0700) != 0) {
    respond_error(request->call, "paste_failed", "no folder for the picture");
  } else {
    g_autofree gchar* path = g_strdup_printf(
        "%s/paste-%08x%08x%08x%08x.png", request->folder, g_random_int(),
        g_random_int(), g_random_int(), g_random_int());
    g_autoptr(GError) error = nullptr;
    GStatBuf info;
    if (!gdk_pixbuf_save(pixbuf, path, "png", &error, nullptr)) {
      g_unlink(path);
      respond_error(request->call, "paste_failed", error->message);
    } else if (!request->whole && g_stat(path, &info) == 0 &&
               info.st_size > kPictureLimit) {
      // Kept under one name for «Make smaller», which takes this picture
      // and not whatever the clipboard holds by then (LinuxHost.tooLarge).
      g_autofree gchar* kept =
          g_build_filename(request->folder, "too-large.png", nullptr);
      if (g_rename(path, kept) != 0) g_unlink(path);
      respond_error(request->call, "image_too_large", nullptr);
    } else {
      g_autoptr(FlValue) value = fl_value_new_string(path);
      respond(request->call, value);
    }
  }
  g_object_unref(request->call);
  g_free(request->folder);
  g_free(request);
}

// MARK: The window

gboolean window_in_sight() {
  return gtk_widget_get_visible(GTK_WIDGET(control_state->window)) &&
         !control_state->iconified && !control_state->obscured;
}

// The monitor the window is on, or the first one before it is on any; null
// with none.
GdkMonitor* window_monitor() {
  GtkWidget* widget = GTK_WIDGET(control_state->window);
  GdkDisplay* display = gtk_widget_get_display(widget);
  GdkWindow* surface = gtk_widget_get_window(widget);
  GdkMonitor* monitor =
      surface != nullptr ? gdk_display_get_monitor_at_window(display, surface)
                         : gdk_display_get_primary_monitor(display);
  if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
    monitor = gdk_display_get_monitor(display, 0);
  }
  return monitor;
}

// Keeps the room a maximized window has, with the size of the monitor it is
// on.
void keep_bound(gint width, gint height) {
  control_state->bound_width = width;
  control_state->bound_height = height;
  GdkRectangle screen = {0, 0, 0, 0};
  GdkMonitor* monitor = window_monitor();
  if (monitor != nullptr) gdk_monitor_get_geometry(monitor, &screen);
  control_state->bound_screen_width = screen.width;
  control_state->bound_screen_height = screen.height;
}

// Narrows width × height to what the window may take: the room a maximized
// window had, on a monitor of that size alone, and the monitor's work area,
// which X11 tells (on Wayland it is the whole monitor).
void fit(gint* width, gint* height) {
  GdkRectangle screen = {0, 0, 0, 0};
  GdkMonitor* monitor = window_monitor();
  if (monitor != nullptr) gdk_monitor_get_geometry(monitor, &screen);
  if (control_state->bound_width > 0 &&
      screen.width == control_state->bound_screen_width &&
      screen.height == control_state->bound_screen_height) {
    *width = MIN(*width, control_state->bound_width);
    *height = MIN(*height, control_state->bound_height);
  }
  if (monitor == nullptr) return;
  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  if (area.width > 0) *width = MIN(*width, area.width);
  if (area.height > 0) *height = MIN(*height, area.height);
}

// Asks for the least size Dart said, but no more than the screen has: the
// least widths of the three areas together may be wider than a laptop.
void limit_least_size() {
  if (control_state->least_width <= 0) return;
  gint room_width = G_MAXINT;
  gint room_height = G_MAXINT;
  fit(&room_width, &room_height);
  // Of the window's height the title bar GTK draws is not the view's.
  GtkWidget* view = GTK_WIDGET(control_state->view);
  gint window_height = 0;
  gtk_window_get_size(control_state->window, nullptr, &window_height);
  const gint view_height = gtk_widget_get_allocated_height(view);
  const gint bar = view_height > 1 ? MAX(0, window_height - view_height) : 0;
  const gint width = MIN(control_state->least_width, room_width);
  const gint height = MIN(control_state->least_height, room_height - bar);
  gint asked_width = 0;
  gint asked_height = 0;
  gtk_widget_get_size_request(view, &asked_width, &asked_height);
  if (asked_width == width && asked_height == height) return;
  gtk_widget_set_size_request(view, width, height);
}

gboolean resized_quietly(gpointer data) {
  control_state->resize_source = 0;
  // The window may have come to another screen.
  limit_least_size();
  if (control_state->fullscreen) return G_SOURCE_REMOVE;
  const gboolean maximized = gtk_window_is_maximized(control_state->window);
  gint width = 0;
  gint height = 0;
  gtk_window_get_size(control_state->window, &width, &height);
  if (maximized) {
    keep_bound(width, height);
  } else {
    // Out of maximized GTK gives back the size before it, the first
    // launch's too, which may stand under the panels.
    gint fitted_width = width;
    gint fitted_height = height;
    fit(&fitted_width, &fitted_height);
    if (fitted_width != width || fitted_height != height) {
      gtk_window_resize(control_state->window, fitted_width, fitted_height);
      return G_SOURCE_REMOVE;  // The next configure tells the size.
    }
  }
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "width", fl_value_new_int(width));
  fl_value_set_string_take(arguments, "height", fl_value_new_int(height));
  fl_value_set_string_take(arguments, "maximized",
                           fl_value_new_bool(maximized));
  tell_window("windowResized", arguments);
  return G_SOURCE_REMOVE;
}

gboolean configured(GtkWidget* widget, GdkEvent* event, gpointer data) {
  if (control_state->resize_source != 0) {
    g_source_remove(control_state->resize_source);
  }
  control_state->resize_source =
      g_timeout_add(kResizeQuietMs, resized_quietly, nullptr);
  return FALSE;
}

void tell_state(const gchar* state) {
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "state", fl_value_new_string(state));
  tell_window("windowState", arguments);
}

// Tells Dart whether the window is in sight when that changed since it
// last heard.
void tell_in_sight() {
  const gboolean in_sight = window_in_sight();
  if (in_sight == control_state->told_in_sight) return;
  control_state->told_in_sight = in_sight;
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(arguments, "shown", fl_value_new_bool(in_sight));
  tell_window("windowInSight", arguments);
}

void shown_or_hidden(GtkWidget* widget, gpointer data) { tell_in_sight(); }

gboolean state_changed(GtkWidget* widget, GdkEventWindowState* event,
                       gpointer data) {
  if (event->changed_mask & GDK_WINDOW_STATE_ICONIFIED) {
    control_state->iconified =
        (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0;
    tell_state(control_state->iconified ? "minimized" : "restored");
  }
  if (event->changed_mask & GDK_WINDOW_STATE_FULLSCREEN) {
    control_state->fullscreen =
        (event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
    tell_state(control_state->fullscreen ? "fullScreen" : "fullScreenLeft");
  }
  tell_in_sight();
  return FALSE;
}

// Under Wayland GTK 3 never says ICONIFIED: a program is not told that its
// window was minimized. It is told that nobody sees the window, `suspended`
// of xdg-shell, and GTK passes that on as the visibility: measured on Plasma
// 6.8.4 for a window minimized, wholly covered, on another desktop and
// behind the lock screen (task 573). GTK 3.24.41 has it and 3.24.38 has not:
// there the window counts as seen, as before.
gboolean visibility_changed(GtkWidget* widget, GdkEventVisibility* event,
                            gpointer data) {
  if (!GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(widget))) return FALSE;
  control_state->obscured = event->state == GDK_VISIBILITY_FULLY_OBSCURED;
  tell_in_sight();
  return FALSE;
}

// Asks KWin for the maximized size once more (task 470). KWin sizes a
// maximized window as it opens, but counts it among the windows a panel
// makes room in only from its first frame on. After a login Plasma's panel
// may come in between, and the window kept the height of the whole screen,
// its status bar under the panel. KWin gives a new window the keys right
// after it counted it in, so that is the sign. Nothing earlier is: GDK calls
// the window focused as it shows it, and a frame sent is not yet a window
// counted in, for KWin holds it until the picture is drawn. The two requests
// go out together, and KWin answers them with one configure: the window is
// never told to leave maximized, and where the size was right nothing moves.
void maximize_anew() {
  GdkWindow* surface =
      gtk_widget_get_window(GTK_WIDGET(control_state->window));
  // The owner may have taken it out of maximized before.
  if (surface == nullptr ||
      !(gdk_window_get_state(surface) & GDK_WINDOW_STATE_MAXIMIZED)) {
    return;
  }
  // What waits to be sent goes first, or it could part the two.
  gdk_display_flush(gdk_window_get_display(surface));
  gdk_window_unmaximize(surface);
  gdk_window_maximize(surface);
}

// The window became the one the keys go to, or stopped being it: the
// console it shows is where the owner looks only while it is (design §5).
void activity_changed(GObject* window, GParamSpec* spec, gpointer data) {
  if (control_state->ask_size_again &&
      gtk_window_is_active(GTK_WINDOW(window))) {
    control_state->ask_size_again = FALSE;
    maximize_anew();
  }
  g_autoptr(FlValue) arguments = fl_value_new_map();
  fl_value_set_string_take(
      arguments, "focused",
      fl_value_new_bool(gtk_window_is_active(GTK_WINDOW(window))));
  tell_window("windowFocus", arguments);
}

// Files dragged from Dolphin and let go over the window, where the view
// says, as `dropFiles` on the Mac.
void dropped(GtkWidget* widget, GdkDragContext* context, gint x, gint y,
             GtkSelectionData* data, guint info, guint time, gpointer user) {
  g_auto(GStrv) uris = gtk_selection_data_get_uris(data);
  g_autoptr(FlValue) paths = fl_value_new_list();
  for (gchar** uri = uris; uri != nullptr && *uri != nullptr; uri++) {
    g_autofree gchar* path = g_filename_from_uri(*uri, nullptr, nullptr);
    if (path != nullptr) fl_value_append_take(paths, fl_value_new_string(path));
  }
  const gboolean any = fl_value_get_length(paths) > 0;
  if (any) {
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string(arguments, "paths", paths);
    fl_value_set_string_take(arguments, "x", fl_value_new_float(x));
    fl_value_set_string_take(arguments, "y", fl_value_new_float(y));
    tell_window("dropFiles", arguments);
  }
  // GTK_DEST_DEFAULT_DROP finishes the drag itself.
}

// MARK: The quit

void close_now() {
  control_state->may_close = TRUE;
  control_state->quit_step++;
  gtk_widget_destroy(GTK_WIDGET(control_state->window));
}

void before_quit_answered(GObject* object, GAsyncResult* result,
                          gpointer data) {
  if (GPOINTER_TO_UINT(data) != control_state->quit_step) return;
  close_now();
}

gboolean before_quit_late(gpointer data) {
  if (GPOINTER_TO_UINT(data) == control_state->quit_step) close_now();
  return G_SOURCE_REMOVE;
}

// Dart writes the drafts and the journal; the window goes when it
// says so, or after three seconds.
void ask_before_quit() {
  const guint step = ++control_state->quit_step;
  fl_method_channel_invoke_method(control_state->to_window, "beforeQuit",
                                  nullptr, nullptr, before_quit_answered,
                                  GUINT_TO_POINTER(step));
  g_timeout_add_seconds(kBeforeQuitSeconds, before_quit_late,
                        GUINT_TO_POINTER(step));
}

void quit_asked(GObject* object, GAsyncResult* result, gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(object), result, &error);
  FlValue* answer =
      response != nullptr ? fl_method_response_get_result(response, nullptr)
                          : nullptr;
  if (answer != nullptr && fl_value_get_type(answer) == FL_VALUE_TYPE_BOOL &&
      fl_value_get_bool(answer)) {
    ask_before_quit();
    return;
  }
  // Called off, or a window that cannot ask: the window stays.
  control_state->quitting = FALSE;
}

void question_answered(GObject* object, GAsyncResult* result, gpointer data) {
  if (GPOINTER_TO_UINT(data) != control_state->quit_step) return;
  control_state->quit_step++;
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(object), result, &error);
  FlValue* question =
      response != nullptr ? fl_method_response_get_result(response, nullptr)
                          : nullptr;
  if (question == nullptr || fl_value_get_type(question) != FL_VALUE_TYPE_MAP) {
    ask_before_quit();
    return;
  }
  // Something runs in the bottom terminals: the window's own plaque asks
  // the owner, the window brought forward to show it.
  gtk_window_present(control_state->window);
  fl_method_channel_invoke_method(control_state->to_window, "quitAsk", nullptr,
                                  nullptr, quit_asked, nullptr);
}

gboolean question_late(gpointer data) {
  if (GPOINTER_TO_UINT(data) == control_state->quit_step) ask_before_quit();
  return G_SOURCE_REMOVE;
}

// The close button, Ctrl+Q and `quit` alike, as Cmd-Q on the Mac: what the
// bottom terminals run is asked first, then Dart keeps what it holds.
void begin_quit() {
  if (control_state->quitting) return;
  control_state->quitting = TRUE;
  const guint step = ++control_state->quit_step;
  fl_method_channel_invoke_method(control_state->to_window, "quitQuestion",
                                  nullptr, nullptr, question_answered,
                                  GUINT_TO_POINTER(step));
  g_timeout_add_seconds(kQuestionSeconds, question_late,
                        GUINT_TO_POINTER(step));
}

gboolean delete_asked(GtkWidget* widget, GdkEvent* event, gpointer data) {
  if (control_state == nullptr) return FALSE;  // Not attached yet.
  if (control_state->may_close) return FALSE;
  begin_quit();
  return TRUE;
}

// MARK: Banners

struct Token {
  gchar* token;
  gint64 at;
};

void token_free(gpointer data) {
  auto* token = static_cast<Token*>(data);
  g_free(token->token);
  g_free(token);
}

void notified(GObject* source, GAsyncResult* result, gpointer data) {
  auto* call = static_cast<FlMethodCall*>(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
  if (reply == nullptr) {
    respond_error(call, "notify_failed", error->message);
  } else {
    guint32 number = 0;
    g_variant_get(reply, "(u)", &number);
    g_autoptr(FlValue) value = fl_value_new_int(number);
    respond(call, value);
  }
  g_object_unref(call);
}

// A banner in the desktop's centre, in place of the one numbered `replaces`:
// a press on it is the action `default`, its buttons the actions after.
void notify(FlMethodCall* call, FlValue* arguments) {
  if (control_state->bus == nullptr) {
    respond_error(call, "notify_failed", "no session bus");
    return;
  }
  const gdouble replaces = number_argument(arguments, "replaces");
  const gchar* title = string_argument(arguments, "title");
  const gchar* body = string_argument(arguments, "body");
  GVariantBuilder actions;
  g_variant_builder_init(&actions, G_VARIANT_TYPE("as"));
  g_variant_builder_add(&actions, "s", "default");
  g_variant_builder_add(&actions, "s", "");
  FlValue* buttons = fl_value_lookup_string(arguments, "actions");
  if (buttons != nullptr && fl_value_get_type(buttons) == FL_VALUE_TYPE_LIST) {
    for (size_t i = 0; i < fl_value_get_length(buttons); i++) {
      FlValue* word = fl_value_get_list_value(buttons, i);
      if (fl_value_get_type(word) == FL_VALUE_TYPE_STRING) {
        g_variant_builder_add(&actions, "s", fl_value_get_string(word));
      }
    }
  }
  GVariantBuilder hints;
  g_variant_builder_init(&hints, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&hints, "{sv}", "desktop-entry",
                        g_variant_new_string(APPLICATION_ID));
  // A critical one stays on the screen until it is pressed, closed or taken
  // away.
  g_variant_builder_add(
      &hints, "{sv}", "urgency",
      g_variant_new_byte(bool_argument(arguments, "stays") ? 2 : 1));
  if (bool_argument(arguments, "quiet")) {
    g_variant_builder_add(&hints, "{sv}", "suppress-sound",
                          g_variant_new_boolean(TRUE));
  }
  g_dbus_connection_call(
      control_state->bus, kNotifications, kNotificationsPath, kNotifications,
      "Notify",
      g_variant_new("(susssasa{sv}i)", "saqlume",
                    replaces > 0 ? static_cast<guint32>(replaces) : 0u, "",
                    title != nullptr ? title : "", body != nullptr ? body : "",
                    &actions, &hints, -1),
      G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, notified,
      g_object_ref(call));
}

void close_notification(FlMethodCall* call, FlValue* arguments) {
  const gdouble number = number_argument(arguments, "id");
  if (control_state->bus != nullptr && number > 0) {
    g_dbus_connection_call(control_state->bus, kNotifications,
                           kNotificationsPath, kNotifications,
                           "CloseNotification",
                           g_variant_new("(u)", static_cast<guint32>(number)),
                           nullptr, G_DBUS_CALL_FLAGS_NONE, -1, nullptr,
                           nullptr, nullptr);
  }
  respond(call, nullptr);
}

void server_named(GObject* source, GAsyncResult* result, gpointer data) {
  auto* call = static_cast<FlMethodCall*>(data);
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, nullptr);
  const gchar* owner = nullptr;
  if (reply != nullptr) g_variant_get(reply, "(&s)", &owner);
  g_autoptr(FlValue) value =
      owner != nullptr ? fl_value_new_string(owner) : fl_value_new_null();
  respond(call, value);
  g_object_unref(call);
}

// The server's own name on the bus: another once plasmashell started again,
// and its numbers are then nobody's.
void notification_server(FlMethodCall* call) {
  if (control_state->bus == nullptr) {
    g_autoptr(FlValue) none = fl_value_new_null();
    respond(call, none);
    return;
  }
  g_dbus_connection_call(control_state->bus, "org.freedesktop.DBus",
                         "/org/freedesktop/DBus", "org.freedesktop.DBus",
                         "GetNameOwner", g_variant_new("(s)", kNotifications),
                         G_VARIANT_TYPE("(s)"), G_DBUS_CALL_FLAGS_NONE, -1,
                         nullptr, server_named, g_object_ref(call));
}

void press_answered(GObject* object, GAsyncResult* result, gpointer data) {
  const guint32 number = GPOINTER_TO_UINT(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response = fl_method_channel_invoke_method_finish(
      FL_METHOD_CHANNEL(object), result, &error);
  FlValue* answer =
      response != nullptr ? fl_method_response_get_result(response, nullptr)
                          : nullptr;
  if (answer == nullptr || fl_value_get_type(answer) != FL_VALUE_TYPE_BOOL ||
      !fl_value_get_bool(answer)) {
    return;  // Another program's banner, or a button.
  }
  // KWin raises a window only with the token of the press: without it the
  // window's button in the panel merely lights up.
  auto* token = static_cast<Token*>(
      g_hash_table_lookup(control_state->tokens, GUINT_TO_POINTER(number)));
  if (token != nullptr &&
      g_get_monotonic_time() - token->at < kTokenMicroseconds) {
    gtk_window_set_startup_id(control_state->window, token->token);
  }
  gtk_window_present(control_state->window);
  g_hash_table_remove(control_state->tokens, GUINT_TO_POINTER(number));
}

gboolean old_token(gpointer key, gpointer value, gpointer data) {
  return g_get_monotonic_time() - static_cast<Token*>(value)->at >=
         kTokenMicroseconds;
}

// What the server says of banners, those of other programs among them:
// Dart knows which numbers are the window's.
void server_said(GDBusConnection* connection, const gchar* sender,
                 const gchar* path, const gchar* interface,
                 const gchar* signal, GVariant* parameters, gpointer data) {
  if (g_strcmp0(signal, "ActivationToken") == 0 &&
      g_variant_is_of_type(parameters, G_VARIANT_TYPE("(us)"))) {
    guint32 number = 0;
    const gchar* word = nullptr;
    g_variant_get(parameters, "(u&s)", &number, &word);
    g_hash_table_foreach_remove(control_state->tokens, old_token, nullptr);
    auto* token = g_new0(Token, 1);
    token->token = g_strdup(word);
    token->at = g_get_monotonic_time();
    g_hash_table_replace(control_state->tokens, GUINT_TO_POINTER(number),
                         token);
  } else if (g_strcmp0(signal, "ActionInvoked") == 0 &&
             g_variant_is_of_type(parameters, G_VARIANT_TYPE("(us)"))) {
    guint32 number = 0;
    const gchar* action = nullptr;
    g_variant_get(parameters, "(u&s)", &number, &action);
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "id", fl_value_new_int(number));
    fl_value_set_string_take(arguments, "action", fl_value_new_string(action));
    fl_method_channel_invoke_method(control_state->to_window, "bannerPressed",
                                    arguments, nullptr, press_answered,
                                    GUINT_TO_POINTER(number));
  } else if (g_strcmp0(signal, "NotificationClosed") == 0 &&
             g_variant_is_of_type(parameters, G_VARIANT_TYPE("(uu)"))) {
    guint32 number = 0;
    guint32 reason = 0;
    g_variant_get(parameters, "(uu)", &number, &reason);
    g_autoptr(FlValue) arguments = fl_value_new_map();
    fl_value_set_string_take(arguments, "id", fl_value_new_int(number));
    tell_window("bannerClosed", arguments);
  }
}

// MARK: The screenshot portal

// A picture asked of KDE's dialog through the portal: the call waits for the
// dialog's answer on the request's own object.
struct Shot {
  FlMethodCall* call;
  gchar* handle;
  guint subscription;
};

void shot_answer(const gchar* result, const gchar* uri, const gchar* reason) {
  Shot* shot = control_state->shot;
  if (shot == nullptr) return;
  control_state->shot = nullptr;
  if (shot->subscription != 0) {
    g_dbus_connection_signal_unsubscribe(control_state->bus,
                                         shot->subscription);
  }
  g_autoptr(FlValue) value = fl_value_new_map();
  fl_value_set_string_take(value, "result", fl_value_new_string(result));
  if (uri != nullptr) {
    fl_value_set_string_take(value, "uri", fl_value_new_string(uri));
  }
  if (reason != nullptr) {
    fl_value_set_string_take(value, "reason", fl_value_new_string(reason));
  }
  respond(shot->call, value);
  g_object_unref(shot->call);
  g_free(shot->handle);
  g_free(shot);
}

// The dialog answered: 0 with the picture's file, 1 when the owner turned it
// down, 2 for anything else.
void shot_responded(GDBusConnection* connection, const gchar* sender,
                    const gchar* path, const gchar* interface,
                    const gchar* signal, GVariant* parameters, gpointer data) {
  if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(ua{sv})"))) return;
  guint32 response = 2;
  g_autoptr(GVariant) results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &response, &results);
  const gchar* uri = nullptr;
  if (response == 0) g_variant_lookup(results, "uri", "&s", &uri);
  if (response == 0 && uri != nullptr) {
    shot_answer("taken", uri, nullptr);
  } else if (response == 1) {
    shot_answer("cancelled", nullptr, nullptr);
  } else {
    shot_answer("failed", nullptr, "portal");
  }
}

void shot_asked(GObject* source, GAsyncResult* result, gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
  // An answer of the call itself, not of the dialog: only a failure ends it.
  if (reply == nullptr && control_state->shot == data) {
    shot_answer("failed", nullptr, error->message);
  }
}

void screenshot(FlMethodCall* call) {
  if (control_state->bus == nullptr) {
    g_autoptr(FlValue) value = fl_value_new_map();
    fl_value_set_string_take(value, "result", fl_value_new_string("failed"));
    fl_value_set_string_take(value, "reason", fl_value_new_string("no bus"));
    respond(call, value);
    return;
  }
  if (control_state->shot != nullptr) {
    g_autoptr(FlValue) value = fl_value_new_map();
    fl_value_set_string_take(value, "result", fl_value_new_string("failed"));
    fl_value_set_string_take(value, "reason", fl_value_new_string("busy"));
    respond(call, value);
    return;
  }
  // The request's object is named by the bus name and a token of ours, so
  // the answer is listened for before it is asked.
  g_autofree gchar* token =
      g_strdup_printf("saqlume%u", g_random_int_range(0, G_MAXINT));
  g_autofree gchar* sender =
      g_strdup(g_dbus_connection_get_unique_name(control_state->bus) + 1);
  for (gchar* c = sender; *c != '\0'; c++) {
    if (*c == '.') *c = '_';
  }
  auto* shot = g_new0(Shot, 1);
  shot->call = FL_METHOD_CALL(g_object_ref(call));
  shot->handle =
      g_strdup_printf("%s/request/%s/%s", kPortalPath, sender, token);
  shot->subscription = g_dbus_connection_signal_subscribe(
      control_state->bus, nullptr, "org.freedesktop.portal.Request",
      "Response", shot->handle, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      shot_responded, nullptr, nullptr);
  control_state->shot = shot;
  GVariantBuilder options;
  g_variant_builder_init(&options, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&options, "{sv}", "handle_token",
                        g_variant_new_string(token));
  g_variant_builder_add(&options, "{sv}", "interactive",
                        g_variant_new_boolean(TRUE));
  g_dbus_connection_call(control_state->bus, kPortal, kPortalPath,
                         "org.freedesktop.portal.Screenshot", "Screenshot",
                         g_variant_new("(sa{sv})", "", &options),
                         G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1,
                         nullptr, shot_asked, shot);
}

// The agent stopped waiting: KDE's dialog goes, and the call is answered.
void cancel_screenshot(FlMethodCall* call) {
  if (Shot* shot = control_state->shot) {
    g_dbus_connection_call(control_state->bus, kPortal, shot->handle,
                           "org.freedesktop.portal.Request", "Close", nullptr,
                           nullptr, G_DBUS_CALL_FLAGS_NONE, -1, nullptr,
                           nullptr, nullptr);
    shot_answer("cancelled", nullptr, nullptr);
  }
  respond(call, nullptr);
}

// MARK: The channel

void method_called(FlMethodChannel* channel, FlMethodCall* call,
                   gpointer data) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);

  if (strcmp(method, "chooseFolder") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER,
           string_argument(arguments, "startingAt"),
           bool_argument(arguments, "hidden"), nullptr);
  } else if (strcmp(method, "keyboardLayouts") == 0) {
    g_autoptr(FlValue) layouts = keyboard_layouts(keyboard_group());
    respond(call, layouts);
  } else if (strcmp(method, "chooseCommandFile") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_OPEN,
           string_argument(arguments, "startingAt"), FALSE, nullptr);
  } else if (strcmp(method, "chooseNewFile") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_SAVE,
           string_argument(arguments, "startingAt"), FALSE,
           string_argument(arguments, "name"));
  } else if (strcmp(method, "clipboardFiles") == 0) {
    gtk_clipboard_request_uris(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD),
                               files_received, g_object_ref(call));
  } else if (strcmp(method, "clipboardImageToFile") == 0) {
    const gchar* folder = string_argument(arguments, "folder");
    if (folder == nullptr) {
      respond_error(call, "bad_arguments", "folder");
      return;
    }
    auto* request = g_new0(PictureRequest, 1);
    request->call = FL_METHOD_CALL(g_object_ref(call));
    request->folder = g_strdup(folder);
    request->whole = g_strcmp0(string_argument(arguments, "whole"), "true") == 0;
    gtk_clipboard_request_image(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD),
                                picture_received, request);
  } else if (strcmp(method, "setWindowTitle") == 0) {
    const gchar* title = string_argument(arguments, "title");
    if (title != nullptr) gtk_window_set_title(control_state->window, title);
    respond(call, nullptr);
  } else if (strcmp(method, "setMinimumWindowSize") == 0) {
    const gdouble width = number_argument(arguments, "width");
    const gdouble height = number_argument(arguments, "height");
    if (width > 0 && height > 0) {
      control_state->least_width = static_cast<gint>(width);
      control_state->least_height = static_cast<gint>(height);
      limit_least_size();
    }
    respond(call, nullptr);
  } else if (strcmp(method, "openWindow") == 0) {
    const gdouble bound_width = number_argument(arguments, "boundWidth");
    const gdouble bound_height = number_argument(arguments, "boundHeight");
    if (bound_width > 0 && bound_height > 0) {
      // Kept from the last run, and taken for this monitor's.
      keep_bound(static_cast<gint>(bound_width),
                 static_cast<gint>(bound_height));
    }
    if (bool_argument(arguments, "maximized")) {
      gtk_window_maximize(control_state->window);
      control_state->ask_size_again = GDK_IS_WAYLAND_DISPLAY(
          gtk_widget_get_display(GTK_WIDGET(control_state->window)));
    } else {
      const gdouble width = number_argument(arguments, "width");
      const gdouble height = number_argument(arguments, "height");
      if (width > 0 && height > 0) {
        gint fitted_width = static_cast<gint>(width);
        gint fitted_height = static_cast<gint>(height);
        fit(&fitted_width, &fitted_height);
        gtk_window_resize(control_state->window, fitted_width, fitted_height);
      }
    }
    respond(call, nullptr);
  } else if (strcmp(method, "windowInSight") == 0) {
    control_state->told_in_sight = window_in_sight();
    g_autoptr(FlValue) value = fl_value_new_bool(control_state->told_in_sight);
    respond(call, value);
  } else if (strcmp(method, "windowFocused") == 0) {
    g_autoptr(FlValue) value =
        fl_value_new_bool(gtk_window_is_active(control_state->window));
    respond(call, value);
  } else if (strcmp(method, "doubleClickInterval") == 0) {
    // Plasma hands its DoubleClickInterval to GTK as this setting.
    gint milliseconds = 0;
    g_object_get(gtk_settings_get_default(), "gtk-double-click-time",
                 &milliseconds, nullptr);
    g_autoptr(FlValue) value =
        milliseconds > 0 ? fl_value_new_float(milliseconds / 1000.0)
                         : fl_value_new_null();
    respond(call, value);
  } else if (strcmp(method, "rememberTheme") == 0) {
    const gchar* theme = string_argument(arguments, "theme");
    GtkSettings* settings = gtk_settings_get_default();
    if (g_strcmp0(theme, "dark") == 0 || g_strcmp0(theme, "light") == 0) {
      g_object_set(settings, "gtk-application-prefer-dark-theme",
                   g_strcmp0(theme, "dark") == 0, nullptr);
    } else {
      gtk_settings_reset_property(settings,
                                  "gtk-application-prefer-dark-theme");
    }
    respond(call, nullptr);
  } else if (strcmp(method, "notify") == 0) {
    notify(call, arguments);
  } else if (strcmp(method, "closeNotification") == 0) {
    close_notification(call, arguments);
  } else if (strcmp(method, "notificationServer") == 0) {
    notification_server(call);
  } else if (strcmp(method, "screenshot") == 0) {
    screenshot(call);
  } else if (strcmp(method, "cancelScreenshot") == 0) {
    cancel_screenshot(call);
  } else if (strcmp(method, "quit") == 0) {
    // Answered first: the quit asks Dart before the window goes.
    respond(call, nullptr);
    begin_quit();
  } else {
    g_autoptr(GError) error = nullptr;
    fl_method_call_respond_not_implemented(call, &error);
  }
}

}  // namespace

void saqlume_native_control_watch_close(GtkWindow* window) {
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_asked), nullptr);
}

void saqlume_native_control_attach(GtkApplication* application,
                                   GtkWindow* window,
                                   FlView* view) {
  control_state = g_new0(NativeControl, 1);
  control_state->application = application;
  control_state->window = window;
  control_state->view = view;

  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  control_state->control = fl_method_channel_new(
      messenger, "com.saqlume/native_control", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(control_state->control,
                                            method_called, nullptr, nullptr);
  control_state->to_window = fl_method_channel_new(
      messenger, "saqlume/window", FL_METHOD_CODEC(codec));

  g_signal_connect(window, "show", G_CALLBACK(shown_or_hidden), nullptr);
  g_signal_connect(window, "hide", G_CALLBACK(shown_or_hidden), nullptr);
  g_signal_connect(window, "window-state-event", G_CALLBACK(state_changed),
                   nullptr);
  gtk_widget_add_events(GTK_WIDGET(window), GDK_VISIBILITY_NOTIFY_MASK);
  g_signal_connect(window, "visibility-notify-event",
                   G_CALLBACK(visibility_changed), nullptr);
  g_signal_connect(window, "configure-event", G_CALLBACK(configured), nullptr);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(activity_changed),
                   nullptr);

  static const GtkTargetEntry uri_list[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_dest_set(GTK_WIDGET(view), GTK_DEST_DEFAULT_ALL, uri_list, 1,
                    GDK_ACTION_COPY);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(dropped), nullptr);

  control_state->tokens =
      g_hash_table_new_full(g_direct_hash, g_direct_equal, nullptr, token_free);
  g_autoptr(GError) error = nullptr;
  control_state->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (control_state->bus == nullptr) {
    g_warning("native_control: no session bus: %s", error->message);
    return;
  }
  // By no sender: a well-known name GDBus compares as it is with the
  // unique one the signal comes from.
  g_dbus_connection_signal_subscribe(
      control_state->bus, nullptr, kNotifications, nullptr,
      kNotificationsPath, nullptr, G_DBUS_SIGNAL_FLAGS_NONE, server_said,
      nullptr, nullptr);
  g_dbus_connection_signal_subscribe(
      control_state->bus, nullptr, kKeyboardInterface, nullptr,
      kKeyboardPath, nullptr, G_DBUS_SIGNAL_FLAGS_NONE, keyboard_said,
      nullptr, nullptr);
}
