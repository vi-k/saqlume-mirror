#include "native_control_linux.h"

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
  gboolean fullscreen;
  // The room a maximized window had, which Wayland tells no program
  // otherwise: a window out of maximized is kept inside it. 0 while
  // unknown.
  gint bound_width;
  gint bound_height;
  // What Dart last heard of [window_in_sight], asked or told: the window
  // shows only at Flutter's first frame, after Dart asked.
  gboolean told_in_sight;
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
            const gchar* starting_at, gboolean hidden, const gchar* name,
            gboolean tasks) {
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
  if (tasks) {
    // A task file is `md`, `markdown`, `txt` or has no extension, as on the
    // Mac; a pattern cannot say «no extension», so all files stay a choice.
    GtkFileFilter* filter = gtk_file_filter_new();
    gtk_file_filter_set_name(filter, "Markdown, text");
    gtk_file_filter_add_pattern(filter, "*.md");
    gtk_file_filter_add_pattern(filter, "*.markdown");
    gtk_file_filter_add_pattern(filter, "*.txt");
    gtk_file_chooser_add_filter(file_chooser, filter);
    GtkFileFilter* all = gtk_file_filter_new();
    gtk_file_filter_set_name(all, "*");
    gtk_file_filter_add_pattern(all, "*");
    gtk_file_chooser_add_filter(file_chooser, all);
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
         !control_state->iconified;
}

// Narrows width × height to what the window may take: the bound a
// maximized window had, and the monitor's work area, which X11 tells
// (on Wayland it is the whole monitor).
void fit(gint* width, gint* height) {
  if (control_state->bound_width > 0) {
    *width = MIN(*width, control_state->bound_width);
    *height = MIN(*height, control_state->bound_height);
  }
  GtkWidget* widget = GTK_WIDGET(control_state->window);
  GdkDisplay* display = gtk_widget_get_display(widget);
  GdkWindow* surface = gtk_widget_get_window(widget);
  GdkMonitor* monitor =
      surface != nullptr ? gdk_display_get_monitor_at_window(display, surface)
                         : gdk_display_get_primary_monitor(display);
  if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
    monitor = gdk_display_get_monitor(display, 0);
  }
  if (monitor == nullptr) return;
  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  if (area.width > 0) *width = MIN(*width, area.width);
  if (area.height > 0) *height = MIN(*height, area.height);
}

gboolean resized_quietly(gpointer data) {
  control_state->resize_source = 0;
  if (control_state->fullscreen) return G_SOURCE_REMOVE;
  const gboolean maximized = gtk_window_is_maximized(control_state->window);
  gint width = 0;
  gint height = 0;
  gtk_window_get_size(control_state->window, &width, &height);
  if (maximized) {
    control_state->bound_width = width;
    control_state->bound_height = height;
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

// The window became the one the keys go to, or stopped being it: the
// console it shows is where the owner looks only while it is (design §5).
void activity_changed(GObject* window, GParamSpec* spec, gpointer data) {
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

// Dart writes the world, the drafts and the journal; the window goes when it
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

// MARK: The channel

void method_called(FlMethodChannel* channel, FlMethodCall* call,
                   gpointer data) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);

  if (strcmp(method, "chooseFolder") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER,
           string_argument(arguments, "startingAt"),
           bool_argument(arguments, "hidden"), nullptr, FALSE);
  } else if (strcmp(method, "chooseTodoFile") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_OPEN,
           string_argument(arguments, "startingAt"), FALSE, nullptr, TRUE);
  } else if (strcmp(method, "chooseCommandFile") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_OPEN,
           string_argument(arguments, "startingAt"), FALSE, nullptr, FALSE);
  } else if (strcmp(method, "chooseNewTodoFile") == 0) {
    choose(call, GTK_FILE_CHOOSER_ACTION_SAVE,
           string_argument(arguments, "startingAt"), FALSE,
           string_argument(arguments, "name"), FALSE);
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
  } else if (strcmp(method, "setMinimumWindowWidth") == 0) {
    const gdouble width = number_argument(arguments, "width");
    if (width > 0) {
      gtk_widget_set_size_request(GTK_WIDGET(control_state->view),
                                  static_cast<gint>(width), -1);
    }
    respond(call, nullptr);
  } else if (strcmp(method, "openWindow") == 0) {
    const gdouble bound_width = number_argument(arguments, "boundWidth");
    const gdouble bound_height = number_argument(arguments, "boundHeight");
    if (bound_width > 0 && bound_height > 0) {
      control_state->bound_width = static_cast<gint>(bound_width);
      control_state->bound_height = static_cast<gint>(bound_height);
    }
    if (bool_argument(arguments, "maximized")) {
      gtk_window_maximize(control_state->window);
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
  g_signal_connect(window, "configure-event", G_CALLBACK(configured), nullptr);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(activity_changed),
                   nullptr);

  static const GtkTargetEntry uri_list[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_dest_set(GTK_WIDGET(view), GTK_DEST_DEFAULT_ALL, uri_list, 1,
                    GDK_ACTION_COPY);
  g_signal_connect(view, "drag-data-received", G_CALLBACK(dropped), nullptr);
}
