#include "CAulaLinuxGTK.h"

#include <gtk/gtk.h>
#include <gio/gio.h>
#include <pulse/pulseaudio.h>
#include <stdint.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <unistd.h>

#ifdef __clang__
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#endif

extern void aula_linux_refresh(char *buffer, int capacity);
extern void aula_linux_query_battery(char *buffer, int capacity, int *percent);
extern void aula_linux_sync_time(char *buffer, int capacity);
extern guint64 aula_linux_reset_target(void);
extern void aula_linux_factory_reset(guint64 target, char *buffer, int capacity);
extern void aula_linux_upload_display(char *buffer, int capacity, const unsigned char *bytes, int length, int slot, void *context);
extern void aula_linux_endpoint_counts(int *wired, int *dongle, int *keymap, int *wireless_configuration);
extern int aula_linux_led_index(int key);
extern void aula_linux_apply_per_key(char *out, int capacity, const uint32_t *colors, int count, int brightness);
extern void *aula_linux_create_music_buffer(void);
extern void aula_linux_append_music(void *buffer, const float *samples, int frames);
extern void aula_linux_release_music_buffer(void *buffer);
extern void aula_linux_run_reactive(char *out, int capacity, int mode, int brightness, int speed,
    int direction, int colorful, int color, void *pcm, int brightness_limit, int wireless, int music_effect, void *context,
    int (*sample)(void *, double *), void (*report_signal)(void *, int));
extern void aula_linux_apply_keymap(char *buffer, int capacity, int layer);
extern void aula_linux_apply_rgb(char *buffer, int capacity, int mode, int brightness, int speed, int direction, int colorful, int color);
extern void aula_linux_apply_performance(char *buffer, int capacity, int level, int sleep_time);
extern void aula_linux_restore_command(char *buffer, int capacity, int level, int sleep_time);
extern void aula_linux_set_game_mode(char *buffer, int capacity, int enabled, int level, int sleep_time);
extern void aula_linux_configure_language(const char *language_code, char *buffer, int capacity);
extern void aula_linux_current_language_code(char *buffer, int capacity);
extern void aula_linux_localized_string(const char *key, char *buffer, int capacity);

#define AULA_LINUX_LANGUAGE_SCHEMA_ID "vitalyart.aula-f75-max-driver"
#define AULA_LINUX_LANGUAGE_KEY "language-code"
#define AULA_LINUX_LANGUAGE_DEFAULT "system"
#define AULA_LINUX_LANGUAGE_DIRECTORY "aula-f75-max-driver"
static void writeCString(const char *message, char *buffer, int capacity) {
    if (buffer == NULL || capacity <= 0) {
        return;
    }

    if (message == NULL) {
        message = "";
    }

    size_t limit = (size_t)capacity > 0 ? (size_t)capacity - 1 : 0;
    size_t length = strlen(message);
    if (length > limit) {
        length = limit;
    }

    memcpy(buffer, message, length);
    buffer[length] = '\0';
}

#define AULA_LINUX_LANGUAGE_FILENAME "language-code"

static GSettings *aula_linux_language_settings(void) {
    static GSettings *settings = NULL;
    static gboolean initialized = FALSE;

    if (!initialized) {
        initialized = TRUE;
        GSettingsSchemaSource *source = g_settings_schema_source_get_default();
        if (source != NULL) {
            GSettingsSchema *schema = g_settings_schema_source_lookup(source, AULA_LINUX_LANGUAGE_SCHEMA_ID, TRUE);
            if (schema != NULL) {
                settings = g_settings_new(AULA_LINUX_LANGUAGE_SCHEMA_ID);
                g_settings_schema_unref(schema);
            }
        }
    }

    return settings;
}

static char *aula_linux_language_fallback_path(void) {
    return g_build_filename(g_get_user_config_dir(), AULA_LINUX_LANGUAGE_DIRECTORY, AULA_LINUX_LANGUAGE_FILENAME, NULL);
}

static char *aula_linux_language_fallback_read(void) {
    char *path = aula_linux_language_fallback_path();
    char *contents = NULL;
    gsize length = 0;
    char *result = NULL;

    if (g_file_get_contents(path, &contents, &length, NULL) && contents != NULL) {
        if (length > 0 && contents[length - 1] == '\n') {
            contents[length - 1] = '\0';
        } else {
            contents[length] = '\0';
        }
        result = g_strdup(g_strstrip(contents));
    }

    g_free(contents);
    g_free(path);
    return result;
}

static void aula_linux_language_fallback_write(const char *language_code) {
    char *path = aula_linux_language_fallback_path();
    char *directory = g_path_get_dirname(path);
    g_mkdir_with_parents(directory, 0755);
    g_file_set_contents(path, language_code, -1, NULL);
    g_free(directory);
    g_free(path);
}

void aula_linux_load_language(char *buffer, int capacity) {
    const char *code = AULA_LINUX_LANGUAGE_DEFAULT;
    GSettings *settings = aula_linux_language_settings();

    if (settings != NULL) {
        char *stored = g_settings_get_string(settings, AULA_LINUX_LANGUAGE_KEY);
        if (stored != NULL && stored[0] != '\0') {
            code = stored;
        }
        writeCString(code, buffer, capacity);
        g_free(stored);
        return;
    }

    char *persisted = aula_linux_language_fallback_read();
    if (persisted != NULL && persisted[0] != '\0') {
        code = persisted;
    }
    writeCString(code, buffer, capacity);
    g_free(persisted);
}

void aula_linux_store_language(const char *language_code) {
    const char *code = (language_code != NULL && language_code[0] != '\0') ? language_code : AULA_LINUX_LANGUAGE_DEFAULT;
    GSettings *settings = aula_linux_language_settings();

    if (settings != NULL && g_settings_set_string(settings, AULA_LINUX_LANGUAGE_KEY, code)) {
        return;
    }

    aula_linux_language_fallback_write(code);
}

typedef struct { int mode, brightness, speed, direction, colorful, color; } LightingState;
typedef struct { double x, y, zoom; } PhotoCrop;
typedef struct { int x, y, side; } CropBounds;
typedef struct LinuxTray LinuxTray;

typedef struct {
    GtkStack *stack;
    GtkListBox *navigation;
    LightingState applied, launch;
    LightingState lighting_before_off;
    gboolean has_lighting_before_off;
    char *tray_lighting_error;
    guint64 reset_target;
    gboolean quit_after_command;
    LinuxTray *tray;
    gboolean has_applied, loading_controls, busy, closed;
    GtkWidget *home_stage, *lighting_stage, *screen_stage, *effect_flow;
    GtkWidget *preview_badge, *revert_button, *profiles_flow, *home_profiles;
    GtkWidget *profile_update, *profile_rename, *profile_delete;
    GtkWidget *frame_strip, *frame_label, *upload_progress, *log_count;
    GtkTextView *log_view;
    GtkWidget *controls[7];
    int selected_profile, profile_count, log_entries;
    GPtrArray *profile_names;
    LightingState selected_profile_settings;
    gboolean has_profile_settings;
    GBytes *display_bytes;
    GPtrArray *display_frames;
    guint preview_generation, animation_timer;
    gint64 animation_start, last_clock_redraw;
    gint64 pose_start;
    double pose_from, pose_target;
    GtkWidget *header_battery;
    int current_frame;
    GtkWidget *page_title;
    GtkWidget *status_message, *status_row, *home_profiles_panel, *stop_reactive;
    GtkWidget *lighting_tabs;
    GtkWidget *upload_bar, *effects_bar, *apply_hint, *keymap_bar, *keymap_scope, *gallery;

    GtkWidget *wired_value;
    GtkWidget *wired_detail;
    GtkWidget *dongle_value;
    GtkWidget *dongle_detail;
    GtkWidget *battery_value;
    GtkWidget *battery_detail;
    GtkWidget *ready_pill;

    GtkWidget *sync_button;
    GtkWidget *factory_reset_button;
    GtkWidget *choose_image_button;
    GtkWidget *upload_image_button;
    GtkWidget *selected_image_label;
    GtkWidget *screen_preview;
    GtkWidget *display_slot;
    GtkWidget *fit_mode, *fit_controls, *crop_button, *clear_crop_button;
    PhotoCrop photo_crop;
    char *selected_image_path;
    GtkWidget *battery_button;
    GtkWidget *apply_rgb_button;
    GtkWidget *apply_performance_button;
    GtkWidget *restore_command_button;
    GtkWidget *game_mode_button;
    GtkWidget *keymap_stage, *keymap_layer, *keymap_key, *keymap_action;
    GtkWidget *keymap_apply, *keymap_restore, *keymap_status, *keymap_note;
    gboolean loading_keymap;
    GtkWidget *macro_new, *macro_edit;
    GtkWidget *per_key_stage, *per_key_color, *per_key_set, *per_key_apply, *per_key_note;
    GtkWidget *reactive_source, *music_effect, *music_effect_row, *music_brightness_row;
    GtkWidget *music_preview, *music_stage;
    GtkWidget *reactive_status, *reactive_toggle, *reactive_note, *cpu_hint;
    int per_key_brightness, reactive_pending_command;
    uint32_t key_colors[96];
    gboolean key_selected[96], quit_after_reactive, reactive_wireless, reactive_music;
    GCancellable *reactive_cancel;
    int ordinary_actions;

    GtkWidget *rgb_mode;
    GtkWidget *rgb_brightness;
    GtkWidget *rgb_speed;
    GtkWidget *rgb_direction;
    GtkWidget *rgb_colorful;
    GtkWidget *rgb_color;
    GtkWidget *response_level;
    GtkWidget *sleep_time;
    GtkWidget *language_combo;
    GtkWindow *window;
    GtkApplication *app;
    int selected_language_index;
    gboolean game_mode_enabled;
    gboolean has_counts;
    int wired_count;
    int dongle_count;
    int keymap_device_count;
    int wireless_configuration_count;
    int battery_percent;
    int battery_socket;
    gboolean bluetooth_connected;
    int bluetooth_battery_percent;
    gint64 last_battery_query_usec;
    guint refresh_timer_id;

    GtkTextBuffer *endpoint_buffer;
    GtkTextBuffer *log_buffer;
} AulaLinuxUI;

static void tray_free(LinuxTray *tray);

#include "LinuxSystemBattery.inc"

static void mark_window_closed(AulaLinuxUI *ui) {
    publish_receiver_battery(ui, -1);
    ui->closed = TRUE;
    g_clear_pointer(&ui->tray, tray_free);
}

static gboolean receiver_connected(const AulaLinuxUI *ui) {
    return !ui->bluetooth_connected && ui->dongle_count > 0;
}

static gboolean can_configure_keyboard(const AulaLinuxUI *ui) {
    return ui->keymap_device_count == 1 || (!ui->bluetooth_connected && ui->wireless_configuration_count == 1);
}

static const char *rgb_modes[] = {
    "LED Off", "Static", "SingleOn", "SingleOff", "Glittering", "Falling", "Colourful", "Breath", "Spectrum", "Outward",
    "Scrolling", "Rolling", "Rotating", "Explode", "Launch", "Ripples", "Flowing", "Pulsating", "Tilt", "Shuttle"
};

static const char *directions[] = { "Right", "Down", "Left", "Up" };
static const char *responses[] = {
    "Level 1 Fastest - 2.4G 5-6 ms",
    "Level 2 Balanced - 2.4G 7-9 ms",
    "Level 3 Stable - 2.4G 10-12 ms",
    "Level 4 Conservative - 2.4G 15-17 ms",
    "Level 5 Max Stability - 2.4G 19-21 ms"
};
static const char *sleep_values[] = { "No Sleep", "1 min", "5 min", "30 min" };
static const char *fit_values[] = { "Fit", "Fill", "Stretch" };

static const char *language_codes[] = { "system", "en", "ru", "es", "uz", "kk", "pt", "zh-Hans" };

static int language_index_for_code(const char *language_code) {
    if (language_code == NULL || *language_code == '\0') {
        return 0;
    }

    for (int i = 0; i < (int)(sizeof(language_codes) / sizeof(language_codes[0])); i++) {
        if (g_ascii_strcasecmp(language_codes[i], language_code) == 0) {
            return i;
        }
    }

    return 0;
}

static const char *language_code_for_index(int index) {
    if (index < 0 || index >= (int)(sizeof(language_codes) / sizeof(language_codes[0]))) {
        return language_codes[0];
    }
    return language_codes[index];
}

static const char *localized(const char *key);

static void append_language_items(GtkComboBoxText *combo) {
    gtk_combo_box_text_append_text(combo, localized("System default"));
    gtk_combo_box_text_append_text(combo, "English");
    gtk_combo_box_text_append_text(combo, "Русский");
    gtk_combo_box_text_append_text(combo, "Español");
    gtk_combo_box_text_append_text(combo, "O'zbekcha");
    gtk_combo_box_text_append_text(combo, "Қазақша");
    gtk_combo_box_text_append_text(combo, "Português");
    gtk_combo_box_text_append_text(combo, "简体中文");
}

static gboolean relaunch_app_idle(gpointer user_data) {
    GtkApplication *app = GTK_APPLICATION(user_data);
    g_application_activate(G_APPLICATION(app));
    g_application_release(G_APPLICATION(app));
    g_object_unref(app);
    return G_SOURCE_REMOVE;
}

static void on_language_changed(GtkComboBox *combo, gpointer user_data) {
    AulaLinuxUI *ui = (AulaLinuxUI *)user_data;
    int index = gtk_combo_box_get_active(combo);
    if (index < 0 || index == ui->selected_language_index) {
        return;
    }

    ui->selected_language_index = index;
    char result[32];
    aula_linux_configure_language(language_code_for_index(index), result, (int)sizeof(result));
    g_application_hold(G_APPLICATION(ui->app));
    g_idle_add(relaunch_app_idle, g_object_ref(ui->app));
    mark_window_closed(ui);
    gtk_window_destroy(ui->window);
}

static const char *localized(const char *key) {
    static _Thread_local char buffers[8][1024];
    static _Thread_local unsigned index;
    char *buffer = buffers[index++ % 8];
    aula_linux_localized_string(key, buffer, 1024);
    return buffer;
}

#define L(key) localized(key)

static void format_localized(char *buffer, size_t capacity, const char *key, ...) {
    char format[1024];
    const char *source = L(key);
    size_t out = 0;
    for (size_t i = 0; source[i] != '\0' && out + 1 < sizeof(format); i++) {
        if (source[i] == '%' && source[i + 1] == '@') {
            if (out + 2 >= sizeof(format)) {
                break;
            }
            format[out++] = '%';
            format[out++] = 's';
            i++;
            continue;
        }
        format[out++] = source[i];
    }
    format[out] = '\0';

    va_list args;
    va_start(args, key);
    vsnprintf(buffer, capacity, format, args);
    va_end(args);
}

static void add_class(GtkWidget *widget, const char *css_class) {
    gtk_widget_add_css_class(widget, css_class);
}

static GtkWidget *label_new(const char *text, const char *css_class) {
    GtkWidget *label = gtk_label_new(L(text));
    gtk_label_set_xalign(GTK_LABEL(label), 0.0f);
    gtk_label_set_wrap(GTK_LABEL(label), TRUE);
    if (css_class != NULL) {
        add_class(label, css_class);
    }
    return label;
}

static GtkWidget *hbox_new(int spacing) {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, spacing);
    gtk_widget_set_hexpand(box, TRUE);
    return box;
}

static GtkWidget *vbox_new(int spacing) {
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, spacing);
    gtk_widget_set_hexpand(box, TRUE);
    return box;
}

static GtkWidget *icon_box(const char *icon_name, const char *css_class) {
    GtkWidget *frame = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_size_request(frame, 38, 38);
    gtk_widget_set_valign(frame, GTK_ALIGN_START);
    add_class(frame, "icon-box");
    if (css_class != NULL) {
        add_class(frame, css_class);
    }

    GtkWidget *image = gtk_image_new_from_icon_name(icon_name);
    gtk_widget_set_halign(image, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(image, GTK_ALIGN_CENTER);
    gtk_box_append(GTK_BOX(frame), image);
    return frame;
}

static GtkWidget *make_button(const char *title, const char *icon_name) {
    GtkWidget *button = gtk_button_new();
    GtkWidget *content = hbox_new(8);
    gtk_widget_set_halign(content, GTK_ALIGN_CENTER);
    gtk_widget_set_hexpand(content, FALSE);
    gtk_box_append(GTK_BOX(content), gtk_image_new_from_icon_name(icon_name));
    gtk_box_append(GTK_BOX(content), gtk_label_new(L(title)));
    gtk_button_set_child(GTK_BUTTON(button), content);
    gtk_widget_set_hexpand(button, TRUE);
    return button;
}

static GtkWidget *make_panel(const char *title, const char *subtitle, const char *icon_name, GtkWidget **content_out) {
    GtkWidget *panel = vbox_new(16);
    add_class(panel, "panel");

    GtkWidget *head = hbox_new(12);
    gtk_box_append(GTK_BOX(head), icon_box(icon_name, "accent-icon"));

    GtkWidget *title_box = vbox_new(2);
    gtk_box_append(GTK_BOX(title_box), label_new(title, "panel-title"));
    if (subtitle[0]) {
        GtkWidget *caption = label_new(subtitle, "muted");
        gtk_label_set_max_width_chars(GTK_LABEL(caption), 30);
        gtk_box_append(GTK_BOX(title_box), caption);
    }
    gtk_box_append(GTK_BOX(head), title_box);
    gtk_box_append(GTK_BOX(panel), head);

    GtkWidget *content = vbox_new(14);
    gtk_box_append(GTK_BOX(panel), content);
    *content_out = content;
    return panel;
}

static GtkWidget *make_status_card(const char *title, const char *icon_name, GtkWidget **value_out, GtkWidget **detail_out) {
    GtkWidget *card = hbox_new(12);
    add_class(card, "status-card");

    gtk_box_append(GTK_BOX(card), icon_box(icon_name, "status-icon"));

    GtkWidget *text = vbox_new(4);
    gtk_box_append(GTK_BOX(text), label_new(title, "eyebrow"));
    GtkWidget *value = label_new("--", "status-value");
    GtkWidget *detail = label_new("Idle", "muted");
    gtk_box_append(GTK_BOX(text), value);
    gtk_box_append(GTK_BOX(text), detail);
    gtk_box_append(GTK_BOX(card), text);

    *value_out = value;
    *detail_out = detail;
    return card;
}

static GtkWidget *make_combo(const char **items, int count, int active) {
    GtkWidget *combo = gtk_combo_box_text_new();
    for (int i = 0; i < count; i++) {
        gtk_combo_box_text_append_text(GTK_COMBO_BOX_TEXT(combo), L(items[i]));
    }
    gtk_combo_box_set_active(GTK_COMBO_BOX(combo), active);
    gtk_widget_set_hexpand(combo, TRUE);
    return combo;
}

static GtkWidget *make_spin(int min, int max, int value) {
    GtkAdjustment *adjustment = gtk_adjustment_new(value, min, max, 1, 1, 0);
    GtkWidget *spin = gtk_spin_button_new(adjustment, 1, 0);
    gtk_widget_set_hexpand(spin, TRUE);
    return spin;
}

static GtkWidget *setting_row(const char *title, GtkWidget *control) {
    GtkWidget *row = hbox_new(12);
    GtkWidget *label = label_new(title, "setting-label");
    gtk_widget_set_size_request(label, 138, -1);
    gtk_box_append(GTK_BOX(row), label);
    gtk_box_append(GTK_BOX(row), control);
    return row;
}

static LightingState current_lighting(AulaLinuxUI *ui);
static void update_lighting_preview(AulaLinuxUI *ui);
static void prepare_screen(AulaLinuxUI *ui);
static void start_command(AulaLinuxUI *ui, int kind);
static void update_keymap_controls(AulaLinuxUI *ui);
static void update_custom_controls(AulaLinuxUI *ui);
static gboolean selected_photo(AulaLinuxUI *ui);
static void confirm_reset(GtkButton *button, gpointer data);
static gboolean tray_available(AulaLinuxUI *ui);
static void tray_refresh(AulaLinuxUI *ui);
static void apply_quick_profile(AulaLinuxUI *ui, int index);
static void tray_read_bluetooth_battery(AulaLinuxUI *ui, gboolean force);

#include "LinuxBattery.inc"

static void append_log(AulaLinuxUI *ui, const char *message) {

    GtkTextIter end;
    gtk_text_buffer_get_end_iter(ui->log_buffer, &end);
    g_autoptr(GDateTime) now = g_date_time_new_now_local();
    g_autofree char *stamp = g_date_time_format(now, "●  %H:%M:%S   ");
    gtk_text_buffer_insert_with_tags_by_name(ui->log_buffer, &end, stamp, -1, "timestamp", NULL);
    gtk_text_buffer_insert(ui->log_buffer, &end, message, -1);
    gtk_text_buffer_insert(ui->log_buffer, &end, "\n", -1);
    ui->log_entries++;
    char count[64];
    format_localized(count, sizeof(count), "%d entries", ui->log_entries);
    if (ui->log_count) gtk_label_set_text(GTK_LABEL(ui->log_count), count);
    if (ui->log_view) {
        GtkTextMark *mark = gtk_text_buffer_get_insert(ui->log_buffer);
        gtk_text_buffer_place_cursor(ui->log_buffer, &end);
        gtk_text_view_scroll_mark_onscreen(ui->log_view, mark);
    }
}

static int selected_index(GtkWidget *combo, int fallback) {
    int active = gtk_combo_box_get_active(GTK_COMBO_BOX(combo));
    return active < 0 ? fallback : active;
}

static int selected_color(GtkWidget *color_button) {
    GdkRGBA color;
    gtk_color_chooser_get_rgba(GTK_COLOR_CHOOSER(color_button), &color);
    int red = (int)round(fmax(0.0, fmin(1.0, color.red)) * 255.0);
    int green = (int)round(fmax(0.0, fmin(1.0, color.green)) * 255.0);
    int blue = (int)round(fmax(0.0, fmin(1.0, color.blue)) * 255.0);
    return (red << 16) | (green << 8) | blue;
}

static void update_status_widgets(AulaLinuxUI *ui) {
    char value[64];
    g_strlcpy(value, L("USB cable connected"), sizeof(value));
    gtk_label_set_text(GTK_LABEL(ui->wired_value), ui->wired_count > 0 ? value : L("Not connected"));
    gtk_label_set_text(GTK_LABEL(ui->wired_detail), ui->wired_count > 0 ? L("Ready for wired operations") : L("Connect the keyboard by USB-C."));

    gboolean receiver = receiver_connected(ui);
    const char *wireless = ui->bluetooth_connected ? L("Bluetooth connected") :
        receiver ? L("2.4G receiver connected") : L("Not connected");
    gtk_label_set_text(GTK_LABEL(ui->dongle_value), wireless);
    gtk_label_set_text(GTK_LABEL(ui->dongle_detail), ui->bluetooth_connected ? L("Bluetooth only reports battery. Use USB-C or switch to 2.4G to edit the keyboard.") :
        receiver ? L("Required for battery and performance.") : L("Plug in the 2.4G receiver."));

    const char *radio = ui->bluetooth_connected ? "Bluetooth" : receiver ? "2.4G" : "";
    g_snprintf(value, sizeof(value), "%s%s%s", ui->wired_count ? "USB-C" : "",
               ui->wired_count && *radio ? " · " : "", radio);
    gtk_label_set_text(GTK_LABEL(ui->ready_pill), *value ? value : L("Not connected"));
    gtk_widget_set_visible(ui->stop_reactive, ui->reactive_cancel != NULL);
    gtk_widget_set_visible(ui->home_profiles_panel, can_configure_keyboard(ui) && ui->profile_count > 0);
    gtk_widget_set_sensitive(ui->home_profiles, !ui->busy && !ui->reactive_cancel);
    gtk_label_set_text(GTK_LABEL(ui->battery_detail), ui->bluetooth_connected ? L("Read over Bluetooth.") :
        receiver ? L("Query over the 2.4G dongle.") : L("No battery data"));
    format_battery_value(value, sizeof(value), displayed_battery(ui));
    gtk_label_set_text(GTK_LABEL(ui->battery_value), value);
    gtk_label_set_text(GTK_LABEL(ui->header_battery), value);

    gtk_widget_set_sensitive(ui->sync_button, ui->wired_count > 0 && !ui->busy);
    gtk_widget_set_sensitive(ui->factory_reset_button, ui->wired_count > 0 && !ui->busy);
    gtk_widget_set_sensitive(ui->upload_image_button, ui->wired_count > 0 && ui->display_bytes != NULL && !ui->busy);
    gtk_widget_set_sensitive(ui->battery_button,
        ui->bluetooth_connected || (receiver && !ui->busy && !ui->reactive_cancel));
    gtk_widget_set_sensitive(ui->apply_rgb_button, can_configure_keyboard(ui) && !ui->busy);
    gtk_widget_set_sensitive(ui->apply_performance_button, receiver && !ui->busy);
    gtk_widget_set_sensitive(ui->restore_command_button, receiver && !ui->busy);
    gtk_widget_set_sensitive(ui->game_mode_button, receiver && !ui->busy);
    if (ui->controls[4]) gtk_widget_set_sensitive(ui->controls[4], receiver && !ui->busy);
    if (ui->controls[5]) gtk_widget_set_sensitive(ui->controls[5], receiver && !ui->busy);
    if (ui->display_slot) gtk_widget_set_sensitive(ui->display_slot, ui->wired_count > 0 && !ui->busy);
    GtkWidget *usb_note = g_object_get_data(G_OBJECT(ui->wired_detail), "requirement-note");
    GtkWidget *effects_note = g_object_get_data(G_OBJECT(ui->dongle_detail), "effects-note");
    GtkWidget *performance_note = g_object_get_data(G_OBJECT(ui->dongle_detail), "performance-note");
    GtkWidget *clock = g_object_get_data(G_OBJECT(ui->sync_button), "screen-clock");
    if (usb_note) gtk_widget_set_visible(usb_note, ui->wired_count == 0);
    if (effects_note) gtk_widget_set_visible(effects_note, !can_configure_keyboard(ui));
    if (performance_note) gtk_widget_set_visible(performance_note, !receiver);
    if (clock) gtk_widget_set_sensitive(clock, ui->wired_count > 0 && !ui->busy);
    update_keymap_controls(ui);
    update_custom_controls(ui);
    tray_refresh(ui);
    if (ui->crop_button) {
        gtk_widget_set_sensitive(ui->crop_button, !ui->busy && selected_photo(ui));
        gtk_widget_set_visible(ui->clear_crop_button, ui->photo_crop.zoom > 0);
        gtk_widget_set_sensitive(ui->fit_controls, ui->photo_crop.zoom == 0);
    }
}

static gboolean refresh_status(AulaLinuxUI *ui) {
    if (ui->busy) return FALSE;
    int previous_wired = ui->wired_count;
    int previous_dongle = ui->dongle_count;
    int wired = 0;
    int dongle = 0;
    aula_linux_endpoint_counts(&wired, &dongle, &ui->keymap_device_count, &ui->wireless_configuration_count);
    if (ui->reactive_cancel &&
        (ui->reactive_wireless ? ui->bluetooth_connected || ui->wireless_configuration_count != 1 :
                                 ui->keymap_device_count != 1))
        g_cancellable_cancel(ui->reactive_cancel);

    gboolean changed = !ui->has_counts || wired != previous_wired || dongle != previous_dongle;
    ui->has_counts = TRUE;
    ui->wired_count = wired;
    ui->dongle_count = dongle;

    if (changed && previous_dongle > 0 && dongle == 0) {
        ui->battery_percent = -1;
        publish_receiver_battery(ui, -1);
    }

    update_status_widgets(ui);
    return changed;
}

static void refresh_endpoints(AulaLinuxUI *ui, gboolean log_result) {
    char buffer[8192];
    memset(buffer, 0, sizeof(buffer));
    aula_linux_refresh(buffer, (int)sizeof(buffer));
    gtk_text_buffer_set_text(ui->endpoint_buffer, buffer[0] == '\0' ? L("No output.") : buffer, -1);
    if (log_result) {
        append_log(ui, buffer[0] == '\0' ? L("Rescan finished.") : buffer);
    }
    refresh_status(ui);
}

static gboolean poll_devices(gpointer user_data) {
    AulaLinuxUI *ui = (AulaLinuxUI *)user_data;
    if (ui->closed) { ui->refresh_timer_id = 0; return G_SOURCE_REMOVE; }
    tray_read_bluetooth_battery(ui, FALSE);
    if (ui->busy) return G_SOURCE_CONTINUE;
    int previous_dongle = ui->dongle_count;
    gboolean changed = refresh_status(ui);

    if (changed) {
        refresh_endpoints(ui, FALSE);
        char message[128];
        snprintf(
            message,
            sizeof(message),
            "Device status changed: wired %d endpoint%s, 2.4G %d endpoint%s.",
            ui->wired_count,
            ui->wired_count == 1 ? "" : "s",
            ui->dongle_count,
            ui->dongle_count == 1 ? "" : "s"
        );
        append_log(ui, message);
    }

    if (receiver_connected(ui) && previous_dongle == 0) {
        query_battery(ui, TRUE);
    } else if (receiver_connected(ui) && g_get_monotonic_time() - ui->last_battery_query_usec > 300 * G_USEC_PER_SEC) {
        query_battery(ui, FALSE);
    }

    return G_SOURCE_CONTINUE;
}

static void on_rescan_clicked(GtkButton *button, gpointer user_data) {
    (void)button;
    AulaLinuxUI *ui = (AulaLinuxUI *)user_data;
    refresh_endpoints(ui, TRUE);
    query_battery(ui, TRUE);
}

static void on_battery_clicked(GtkButton *button, gpointer user_data) {
    (void)button;
    AulaLinuxUI *ui = (AulaLinuxUI *)user_data;
    refresh_status(ui);
    query_battery(ui, TRUE);
}

static unsigned char device_delay_byte(int delay_ms) {
    int normalized = delay_ms <= 0 ? 100 : delay_ms;
    int value = (int)round((double)normalized / 2.0);
    if (value < 1) { return 1; }
    if (value > 255) { return 255; }
    return (unsigned char)value;
}

static gboolean render_pixbuf_to_frame(GdkPixbuf *source, int fit_mode, unsigned char *stream, int frame_index, char *error_buffer, size_t error_capacity) {
    GdkPixbuf *canvas = gdk_pixbuf_new(GDK_COLORSPACE_RGB, FALSE, 8, 128, 128);
    if (canvas == NULL) {
        snprintf(error_buffer, error_capacity, "Failed to allocate 128x128 image canvas.");
        return FALSE;
    }
    gdk_pixbuf_fill(canvas, 0x000000ff);

    int source_width = gdk_pixbuf_get_width(source);
    int source_height = gdk_pixbuf_get_height(source);
    double scale_x = 128.0 / (double)source_width;
    double scale_y = 128.0 / (double)source_height;
    double scale = scale_x < scale_y ? scale_x : scale_y;
    int dest_x = 0;
    int dest_y = 0;
    int dest_width = 128;
    int dest_height = 128;
    double offset_x = 0.0;
    double offset_y = 0.0;

    if (fit_mode == 1) {
        scale = scale_x > scale_y ? scale_x : scale_y;
        dest_width = 128;
        dest_height = 128;
        offset_x = (128.0 - (double)source_width * scale) / 2.0;
        offset_y = (128.0 - (double)source_height * scale) / 2.0;
    } else if (fit_mode == 2) {
        scale = 1.0;
        scale_x = 128.0 / (double)source_width;
        scale_y = 128.0 / (double)source_height;
        gdk_pixbuf_composite(source, canvas, 0, 0, 128, 128, 0.0, 0.0, scale_x, scale_y, GDK_INTERP_BILINEAR, 255);
        goto encode_pixels;
    } else {
        dest_width = (int)round((double)source_width * scale);
        dest_height = (int)round((double)source_height * scale);
        if (dest_width < 1) { dest_width = 1; }
        if (dest_height < 1) { dest_height = 1; }
        dest_x = (128 - dest_width) / 2;
        dest_y = (128 - dest_height) / 2;
        offset_x = (double)dest_x;
        offset_y = (double)dest_y;
    }

    gdk_pixbuf_composite(source, canvas, dest_x, dest_y, dest_width, dest_height, offset_x, offset_y, scale, scale, GDK_INTERP_BILINEAR, 255);

encode_pixels:
    ;
    int rowstride = gdk_pixbuf_get_rowstride(canvas);
    int channels = gdk_pixbuf_get_n_channels(canvas);
    const unsigned char *pixels = gdk_pixbuf_read_pixels(canvas);
    int frame_offset = 256 + frame_index * 128 * 128 * 2;
    for (int y = 0; y < 128; y++) {
        const unsigned char *row = pixels + y * rowstride;
        for (int x = 0; x < 128; x++) {
            const unsigned char *pixel = row + x * channels;
            uint16_t red = (uint16_t)pixel[0] >> 3;
            uint16_t green = (uint16_t)pixel[1] >> 2;
            uint16_t blue = (uint16_t)pixel[2] >> 3;
            uint16_t rgb565 = (uint16_t)((red << 11) | (green << 5) | blue);
            int offset = frame_offset + (y * 128 + x) * 2;
            stream[offset] = (unsigned char)(rgb565 & 0xff);
            stream[offset + 1] = (unsigned char)(rgb565 >> 8);
        }
    }

    g_object_unref(canvas);
    return TRUE;
}

static void add_milliseconds_to_time(GTimeVal *time, int delay_ms) {
    int normalized = delay_ms <= 0 ? 100 : delay_ms;
    time->tv_usec += (glong)(normalized % 1000) * 1000;
    time->tv_sec += normalized / 1000;
    if (time->tv_usec >= 1000000) {
        time->tv_sec += time->tv_usec / 1000000;
        time->tv_usec %= 1000000;
    }
}

static gboolean encoded_frame_matches_first(const unsigned char *stream, int frame_index) {
    if (frame_index <= 0) {
        return FALSE;
    }
    const int frame_bytes = 128 * 128 * 2;
    const unsigned char *first = stream + 256;
    const unsigned char *current = stream + 256 + frame_index * frame_bytes;
    return memcmp(first, current, frame_bytes) == 0;
}

static CropBounds crop_bounds(PhotoCrop crop, GdkPixbuf *photo) {
    int width = gdk_pixbuf_get_width(photo), height = gdk_pixbuf_get_height(photo);
    int side = MAX(1, (int)lround(MIN(width, height) / crop.zoom));
    return (CropBounds){
        CLAMP((int)lround(crop.x * width - side / 2.0), 0, width - side),
        CLAMP((int)lround(crop.y * height - side / 2.0), 0, height - side), side
    };
}

static gboolean encode_display_image(const char *path, int fit_mode, PhotoCrop crop, unsigned char **bytes_out, int *length_out, char *error_buffer, size_t error_capacity) {
    GError *error = NULL;
    GdkPixbufAnimation *animation = gdk_pixbuf_animation_new_from_file(path, &error);
    if (animation == NULL) {
        snprintf(error_buffer, error_capacity, "Failed to load image: %s", error != NULL ? error->message : path);
        if (error != NULL) {
            g_error_free(error);
        }
        return FALSE;
    }

    const int header_length = 256;
    const int frame_bytes = 128 * 128 * 2;
    const int chunk_length = 4096;
    const int max_frames = 255;
    const int max_payload_length = header_length + max_frames * frame_bytes;
    const int max_stream_length = ((max_payload_length + chunk_length - 1) / chunk_length) * chunk_length;
    unsigned char *stream = g_malloc0((gsize)max_stream_length);
    if (stream == NULL) {
        g_object_unref(animation);
        snprintf(error_buffer, error_capacity, "Failed to allocate encoded display stream.");
        return FALSE;
    }

    int frame_count = 0;
    if (gdk_pixbuf_animation_is_static_image(animation)) {
        GdkPixbuf *pixbuf = gdk_pixbuf_animation_get_static_image(animation);
        g_autoptr(GdkPixbuf) oriented = NULL;
        g_autoptr(GdkPixbuf) cropped = NULL;
        if (crop.zoom > 0) {
            oriented = gdk_pixbuf_apply_embedded_orientation(pixbuf);
            if (oriented) {
                CropBounds rect = crop_bounds(crop, oriented);
                cropped = gdk_pixbuf_new_subpixbuf(oriented, rect.x, rect.y, rect.side, rect.side);
            }
            pixbuf = cropped;
            fit_mode = 2;
        }
        if (!pixbuf || !render_pixbuf_to_frame(pixbuf, fit_mode, stream, 0, error_buffer, error_capacity)) {
            g_free(stream);
            g_object_unref(animation);
            return FALSE;
        }
        stream[1] = 50;
        frame_count = 1;
    } else {
        GTimeVal time = { 0, 0 };
        GdkPixbufAnimationIter *iter = gdk_pixbuf_animation_get_iter(animation, &time);
        for (int frame_index = 0; frame_index < max_frames; frame_index++) {
            GdkPixbuf *pixbuf = gdk_pixbuf_animation_iter_get_pixbuf(iter);
            if (pixbuf == NULL) {
                break;
            }
            if (!render_pixbuf_to_frame(pixbuf, fit_mode, stream, frame_index, error_buffer, error_capacity)) {
                g_object_unref(iter);
                g_free(stream);
                g_object_unref(animation);
                return FALSE;
            }
            if (frame_index > 0 && encoded_frame_matches_first(stream, frame_index)) {
                break;
            }

            int delay_ms = gdk_pixbuf_animation_iter_get_delay_time(iter);
            stream[1 + frame_index] = device_delay_byte(delay_ms);
            frame_count++;

            add_milliseconds_to_time(&time, delay_ms);
            if (!gdk_pixbuf_animation_iter_advance(iter, &time) && frame_count > 0) {
                break;
            }
        }
        g_object_unref(iter);
    }

    g_object_unref(animation);
    if (frame_count <= 0) {
        g_free(stream);
        snprintf(error_buffer, error_capacity, "Failed to decode any GIF/image frames.");
        return FALSE;
    }

    stream[0] = (unsigned char)frame_count;
    int payload_length = header_length + frame_count * frame_bytes;
    int stream_length = ((payload_length + chunk_length - 1) / chunk_length) * chunk_length;
    *bytes_out = stream;
    *length_out = stream_length;
    return TRUE;
}

static void on_choose_image_done(GObject *source_object, GAsyncResult *result, gpointer user_data) {
    AulaLinuxUI *ui = (AulaLinuxUI *)user_data;
    GError *error = NULL;
    GFile *file = gtk_file_dialog_open_finish(GTK_FILE_DIALOG(source_object), result, &error);
    if (ui->closed) { g_clear_object(&file); g_clear_error(&error); g_object_unref(ui->window); return; }
    if (file == NULL) {
        if (error != NULL) {
            if (!g_error_matches(error, GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_DISMISSED)) {
                append_log(ui, error->message);
            }
            g_error_free(error);
        }
        g_object_unref(ui->window);
        return;
    }

    char *path = g_file_get_path(file);
    if (path != NULL) {
        g_free(ui->selected_image_path);
        ui->selected_image_path = path;
        ui->photo_crop = (PhotoCrop){0};
        prepare_screen(ui);
        char *basename = g_path_get_basename(path);
        gtk_label_set_text(GTK_LABEL(ui->selected_image_label), basename != NULL ? basename : path);
        char message[512];
        format_localized(message, sizeof(message), "Selected %@.", basename != NULL ? basename : path);
        append_log(ui, message);
        g_free(basename);
        update_status_widgets(ui);
    }
    g_object_unref(file);
    g_object_unref(ui->window);
}

static void on_choose_image_clicked(GtkButton *button, gpointer user_data) {
    (void)button;
    AulaLinuxUI *ui = (AulaLinuxUI *)user_data;
    GtkFileDialog *dialog = gtk_file_dialog_new();
    gtk_file_dialog_set_title(dialog, L("Choose File"));
    g_object_ref(ui->window);
    gtk_file_dialog_open(dialog, ui->window, NULL, on_choose_image_done, ui);
    g_object_unref(dialog);
}

static void on_upload_image_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 1); }
static void on_sync_time_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 2); }
static void on_factory_reset_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 3); }
static void on_apply_rgb_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 4); }

static int current_response_level(AulaLinuxUI *ui) {
    return selected_index(ui->response_level, 0) + 1;
}

static int current_sleep_time(AulaLinuxUI *ui) {
    return selected_index(ui->sleep_time, 1);
}

static void on_apply_performance_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 5); }
static void on_restore_command_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 6); }
static void on_game_mode_clicked(GtkButton *button, gpointer data) { (void)button; start_command(data, 7); }

static void install_icon_search_path(void) {
    char exe_path[PATH_MAX];
    ssize_t length = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
    if (length <= 0) {
        return;
    }
    exe_path[length] = '\0';

    char *last_slash = strrchr(exe_path, '/');
    if (last_slash == NULL) {
        return;
    }
    *last_slash = '\0';

    char icon_path[PATH_MAX];
    int written = snprintf(icon_path, sizeof(icon_path), "%s/share/icons", exe_path);
    if (written <= 0 || written >= (int)sizeof(icon_path)) {
        return;
    }

    GtkIconTheme *theme = gtk_icon_theme_get_for_display(gdk_display_get_default());
    gtk_icon_theme_add_search_path(theme, icon_path);
}

static void install_css(void) {
    g_object_set(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", TRUE, NULL);
    GtkCssProvider *provider = gtk_css_provider_new();
    const char *css =
        "@define-color theme_bg_color #0e0a0b;"
        "@define-color theme_base_color #161112;"
        "@define-color theme_fg_color #fff3e4;"
        "@define-color theme_text_color #fff3e4;"
        "@define-color theme_selected_bg_color #ff791b;"
        "@define-color theme_selected_fg_color #0e0a0b;"
        "window, .aula-window { background: #0e0a0b; color: #fff3e4; }"
        ".sidebar row:selected { background: transparent; box-shadow: inset 3px 0 #ff791b; color: #ff791b; } .segments button:checked { background: #502813; color: #fff3e4; }"
        "button.suggested-action { background: #ff791b; color: #0e0a0b; text-shadow: none; }"
        "button:focus-visible, row:focus-visible { outline: 2px solid #ff791b; }"
        ".sidebar { background: #161112; padding: 32px 0px 12px; }"
        ".connection-title { font-weight: 600; font-size: 24px; padding: 22px 0; }"
        ".model-title { font-size: 66px; font-weight: 800; }"
        ".model-subtitle { font-size: 44px; font-weight: 500; }"
        ".setting-label { font-size: 15px; }"
        "scale slider { background: #ff791b; min-width: 18px; min-height: 18px; }"
        "scale trough { background: #483a37; min-height: 3px; }"
        ".sidebar list { background: transparent; }"
        ".sidebar row { border-radius: 0; padding: 13px 20px; margin: 2px 0; }"
        ".page { padding: 16px 28px 24px; }"
        ".hero-title { font-size: 34px; font-weight: 700; padding: 0px 28px 6px; }"
        ".subtitle, .muted { color: #c9bcb2; font-size: 12px; }"
        ".update-banner { background: alpha(@theme_selected_bg_color, .10); border: 1px solid alpha(@theme_selected_bg_color, .20); border-radius: 12px; padding: 10px 12px; }"
        ".ready-pill { opacity: 0.8; padding: 12px 6px; }"
        ".status-card, .panel { background: transparent; border-top: 1px solid #392e2c; padding: 14px 0; }"
        ".panel-title { font-size: 16px; font-weight: bold; }"
        ".eyebrow { opacity: 0.65; font-size: 11px; }"
        ".status-value { font-size: 24px; font-weight: bold; }"
        ".icon-box { border-radius: 10px; padding: 9px; color: @theme_selected_bg_color; }"
        ".setting-label, .section-title { font-weight: bold; }"
        ".status-bar { border-radius: 999px; margin: 6px 28px 12px; padding: 8px 14px; background: alpha(@theme_base_color, 0.8); box-shadow: 0 3px 10px alpha(black, 0.12); }"
        "button { border-radius: 8px; padding: 8px 12px; }"
        "textview, textview text { background: #0e0a0b; color: #fff3e4; }"
        "textview { border-top: 1px solid #392e2c; padding: 12px; }"
        "button:not(.suggested-action):not(.destructive-action):not(:checked) { background: #21191a; border-color: #493a36; color: #fff3e4; }"
        "button:disabled { opacity: .55; }"
        "scale highlight, switch:checked { background: #ff791b; }"
        ".stage-backdrop { background: radial-gradient(ellipse at center, #2b1b14, #0e0a0b 70%); color: #fff3e4; padding: 4px; border: none; }"
        ".stage-backdrop .status-card { background: transparent; border: none; padding: 8px; }"
        ".stage-backdrop .status-value { font-size: 16px; }"
        ".stage-backdrop .icon-box { color: #ff791b; }"
        ".stage-backdrop button { background: #2a2120; color: #eeeef0; }"
        ".stage-backdrop button:hover { background: #403330; }"
        ".stage-backdrop button:disabled { opacity: .45; }"
        ".stage-backdrop button.effect-tile { padding: 4px; border: 1px solid transparent; border-radius: 10px; background: transparent; }"
        ".effect-title { font-size: 11px; }"
        ".stage-backdrop button.selected-effect, button.selected-effect { border: 2px solid #ff791b; background: alpha(#ff791b, .16); }"
        ".preview-badge { color: #ffba67; background: alpha(#ffad50, .14); border-radius: 12px; padding: 4px 10px; }"
        ".screen-bezel { background: #050609; border: 8px solid #292c32; border-radius: 14px; padding: 4px; }"
        ".warning-box { background: alpha(#e69a35, .12); color: #ffba67; border-radius: 8px; padding: 10px 12px; }"
        "flowboxchild { padding: 0; }"
        ".control-card { background: transparent; border: none; border-radius: 8px; padding: 12px; }"
        ".segments button { padding: 7px 9px; }";
    gtk_css_provider_load_from_data(provider, css, -1);
    gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(provider), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(provider);
}

static void destroy_ui(gpointer data) {
    AulaLinuxUI *ui = (AulaLinuxUI *)data;
    if (ui == NULL) {
        return;
    }
    if (ui->refresh_timer_id != 0) {
        g_source_remove(ui->refresh_timer_id);
        ui->refresh_timer_id = 0;
    }
    if (ui->animation_timer) g_source_remove(ui->animation_timer);
    tray_free(ui->tray);
    g_free(ui->tray_lighting_error);
    g_clear_pointer(&ui->display_bytes, g_bytes_unref);
    g_clear_pointer(&ui->display_frames, g_ptr_array_unref);
    g_clear_pointer(&ui->profile_names, g_ptr_array_unref);
    g_free(ui->selected_image_path);
    g_free(ui);
}

static void update_action_bars(GObject *object, GParamSpec *spec, gpointer data) {
    (void)object; (void)spec;
    AulaLinuxUI *ui = data;
    const char *page = gtk_stack_get_visible_child_name(ui->stack);
    const char *tab = gtk_stack_get_visible_child_name(GTK_STACK(ui->lighting_tabs));
    gboolean lighting = g_strcmp0(page, "lighting") == 0;
    gtk_widget_set_visible(ui->upload_bar, !g_strcmp0(page, "screen"));
    if (!ui->busy) gtk_widget_set_visible(ui->status_row, FALSE);
    gtk_widget_set_visible(ui->effects_bar, lighting && !g_strcmp0(tab, "effects"));
    gtk_widget_set_visible(ui->per_key_apply, lighting && !g_strcmp0(tab, "per-key"));
    gtk_widget_set_visible(ui->keymap_bar, !g_strcmp0(page, "keymap"));
}

static void show_page(AulaLinuxUI *ui, const char *name) {
    const char *old = gtk_stack_get_visible_child_name(ui->stack);
    gboolean angled = !g_strcmp0(name, "home") || !g_strcmp0(name, "lighting");
    if (g_strcmp0(old, name)) {
        ui->pose_from = !g_strcmp0(old, "home") || !g_strcmp0(old, "lighting");
        ui->pose_target = angled;
        ui->pose_start = g_get_monotonic_time();
    }
    gtk_stack_set_visible_child_name(ui->stack, name);
    GtkStackPage *page = gtk_stack_get_page(ui->stack, gtk_stack_get_visible_child(ui->stack));
    gtk_widget_set_visible(ui->page_title, strcmp(name,"home") != 0);
    gtk_label_set_text(GTK_LABEL(ui->page_title), gtk_stack_page_get_title(page));
    ui->last_clock_redraw = 0;
}

static void on_page_selected(GtkListBox *list, GtkListBoxRow *row, gpointer data) {
    (void)list;
    if (row) show_page(data, g_object_get_data(G_OBJECT(row), "page-name"));
}

static void navigate(GtkListBox *list, const char *name) {
    AulaLinuxUI *ui = g_object_get_data(G_OBJECT(list), "ui");
    for (int i = 0;; i++) {
        GtkListBoxRow *row = gtk_list_box_get_row_at_index(list, i);
        if (!row) return;
        if (!strcmp(g_object_get_data(G_OBJECT(row), "page-name"), name)) {
            gtk_list_box_select_row(list, row);
            show_page(ui, name);
            return;
        }
    }
}

static void open_shortcut(GtkButton *button, gpointer data) {
    navigate(data, g_object_get_data(G_OBJECT(button), "page-name"));
}

static void open_activity_log(AulaLinuxUI *ui) {
    gtk_widget_set_visible(ui->status_row, FALSE);
    navigate(ui->navigation, "log");
}

static GtkWidget *requirement_note(const char *text) {
    return label_new(text, "warning-box");
}

#include "LinuxPresentation.inc"
#include "LinuxPhotoCrop.inc"
#include "LinuxCustomLighting.inc"
#include "LinuxTray.inc"
static GtkWidget *wrapping_flow(int max, int spacing);
#include "KeyboardGuide.inc"

static GtkWidget *level_slider(GtkWidget *spin) {
    GtkWidget *scale = gtk_scale_new(GTK_ORIENTATION_HORIZONTAL,
                                     gtk_spin_button_get_adjustment(GTK_SPIN_BUTTON(spin)));
    gtk_range_set_round_digits(GTK_RANGE(scale), 0);
    gtk_widget_set_hexpand(scale, TRUE);
    return scale;
}

#include "LinuxKeymap.inc"

static GtkWidget *wrapping_flow(int max, int spacing) {
    GtkWidget *flow=gtk_flow_box_new();
    gtk_flow_box_set_selection_mode(GTK_FLOW_BOX(flow),GTK_SELECTION_NONE);
    gtk_flow_box_set_min_children_per_line(GTK_FLOW_BOX(flow),1);
    gtk_flow_box_set_max_children_per_line(GTK_FLOW_BOX(flow),max);
    gtk_flow_box_set_row_spacing(GTK_FLOW_BOX(flow),spacing);
    gtk_flow_box_set_column_spacing(GTK_FLOW_BOX(flow),spacing);
    gtk_flow_box_set_homogeneous(GTK_FLOW_BOX(flow),TRUE);
    return flow;
}

#include "LinuxUpdates.inc"

static void activate(GtkApplication *app, gpointer user_data) {
    (void)user_data;
    for (const GList *item = gtk_application_get_windows(app); item; item = item->next) {
        if (g_object_get_data(G_OBJECT(item->data), "aula-ui")) {
            gtk_window_present(GTK_WINDOW(item->data));
            return;
        }
    }
    install_css(); install_icon_search_path();
    AulaLinuxUI *ui=g_new0(AulaLinuxUI,1);
    ui->battery_socket = -1;
    ui->battery_percent=-1; ui->bluetooth_battery_percent=-1; ui->selected_profile=-1;
    ui->pose_from = ui->pose_target = 1;
    ui->animation_start=g_get_monotonic_time();
    GtkWidget *window=gtk_application_window_new(app);
    ui->app=app; ui->window=GTK_WINDOW(window);
    gtk_window_set_title(ui->window,L("Aula F75 Max Driver"));
    gtk_window_set_icon_name(ui->window,"vitalyart.aula-f75-max-driver");
    gtk_window_set_default_size(ui->window,1100,840);
    gtk_widget_set_size_request(window,820,560);
    add_class(window,"aula-window");
    g_signal_connect(window,"close-request",G_CALLBACK(window_closing),ui);
    GtkWidget *root=hbox_new(0); gtk_window_set_child(ui->window,root);
    GtkWidget *sidebar=vbox_new(8); add_class(sidebar,"sidebar");
    gtk_widget_set_hexpand(sidebar,FALSE); gtk_widget_set_size_request(sidebar,62,-1);
    gtk_box_append(GTK_BOX(root),sidebar);
    GtkWidget *detail=vbox_new(0); gtk_box_append(GTK_BOX(root),detail);
    GtkWidget *header=hbox_new(14);
    gtk_widget_set_margin_start(header,28);
    gtk_widget_set_margin_end(header,28);
    GtkWidget *identity=label_new("A  U  L  A    /    F75 Max","muted");
    gtk_widget_set_hexpand(identity,TRUE);
    gtk_box_append(GTK_BOX(header),identity);
    gtk_box_append(GTK_BOX(detail),header);
    ui->page_title=label_new("Home","hero-title"); gtk_box_append(GTK_BOX(detail),ui->page_title);
    ui->stack=GTK_STACK(gtk_stack_new());
    gtk_stack_set_transition_type(ui->stack,GTK_STACK_TRANSITION_TYPE_CROSSFADE);
    gtk_stack_set_transition_duration(ui->stack,150);
    gtk_stack_set_hhomogeneous(ui->stack,FALSE); gtk_stack_set_vhomogeneous(ui->stack,FALSE);
    gtk_widget_set_vexpand(GTK_WIDGET(ui->stack),TRUE); gtk_box_append(GTK_BOX(detail),GTK_WIDGET(ui->stack));
    const char *names[]={"home","lighting","screen","performance","settings","guide","keymap","diagnostics","log"};
    const char *titles[]={"Overview","Lighting","Screen","Response & Sleep","Settings","Help","Keys","Diagnostics","Activity Log"};
    const char *icons[]={"go-home-symbolic","weather-clear-symbolic","video-display-symbolic","preferences-system-symbolic","emblem-system-symbolic","help-browser-symbolic","input-keyboard-symbolic","network-transmit-receive-symbolic","view-list-symbolic"};
    GtkWidget *pages[G_N_ELEMENTS(names)]; GtkWidget *navigation=gtk_list_box_new();
    ui->navigation=GTK_LIST_BOX(navigation);
    gtk_list_box_set_selection_mode(GTK_LIST_BOX(navigation),GTK_SELECTION_SINGLE);
    GtkWidget *menu_scroll = gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(menu_scroll), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(menu_scroll), navigation);
    gtk_widget_set_vexpand(menu_scroll, TRUE);
    gtk_box_append(GTK_BOX(sidebar), menu_scroll);
    g_object_set_data(G_OBJECT(navigation), "ui", ui);
    const int order[] = {0, 1, 6, 2, 3, 4, 5, 7, 8};
    const int shortcuts[] = {1, 2, 3, 4, 5, 8, 9, 6, 7};
    for (size_t pos = 0; pos < G_N_ELEMENTS(order); pos++) {
        int i = order[pos];
        GtkWidget *row = gtk_list_box_row_new(), *content = hbox_new(10);
        if (i == 4) gtk_widget_set_margin_top(row, 20);
        gtk_box_append(GTK_BOX(content), gtk_image_new_from_icon_name(icons[i]));
        gtk_accessible_update_property(GTK_ACCESSIBLE(row), GTK_ACCESSIBLE_PROPERTY_LABEL, L(titles[i]), -1);
        gtk_list_box_row_set_child(GTK_LIST_BOX_ROW(row), content);
        g_object_set_data(G_OBJECT(row), "page-name", (gpointer)names[i]);
        g_autofree char *hint = g_strdup_printf("%s   Ctrl+%d", L(titles[i]), shortcuts[i]);
        gtk_widget_set_tooltip_text(row, hint);
        gtk_list_box_append(GTK_LIST_BOX(navigation), row);
    }
    for(size_t i=0;i<G_N_ELEMENTS(names);i++) {
        GtkWidget *scroll=gtk_scrolled_window_new();
        gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
        pages[i]=vbox_new(16); add_class(pages[i],"page");
        gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll),pages[i]);
        gtk_stack_add_titled(ui->stack,scroll,names[i],L(titles[i]));
    }
    g_signal_connect(navigation,"row-selected",G_CALLBACK(on_page_selected),ui);
    GtkEventController *keys=gtk_event_controller_key_new();
    g_signal_connect(keys,"key-pressed",G_CALLBACK(page_shortcuts),navigation);
    gtk_widget_add_controller(window,keys);
    ui->stop_reactive = make_button("Stop Reactive Lighting", "media-playback-stop-symbolic");
    g_signal_connect(ui->stop_reactive, "clicked", G_CALLBACK(toggle_reactive), ui);
    gtk_box_append(GTK_BOX(header), ui->stop_reactive);
    ui->ready_pill=label_new("Ready","ready-pill"); gtk_box_append(GTK_BOX(header),ui->ready_pill);
    ui->header_battery=label_new("","muted");
    gtk_box_append(GTK_BOX(header),ui->header_battery);
    GtkWidget *status_button=gtk_button_new(); add_class(status_button,"status-bar");
    ui->status_message=label_new("No activity yet","muted"); gtk_label_set_wrap(GTK_LABEL(ui->status_message),FALSE);
    gtk_label_set_ellipsize(GTK_LABEL(ui->status_message),PANGO_ELLIPSIZE_END);
    gtk_button_set_child(GTK_BUTTON(status_button),ui->status_message);
    g_signal_connect_swapped(status_button,"clicked",G_CALLBACK(open_activity_log),ui);
    gtk_widget_set_tooltip_text(status_button, L("Open Activity Log"));
    ui->status_row = hbox_new(4);
    GtkWidget *dismiss = gtk_button_new_from_icon_name("window-close-symbolic");
    gtk_widget_set_tooltip_text(dismiss, L("Dismiss"));
    g_signal_connect_swapped(dismiss, "clicked", G_CALLBACK(gtk_widget_hide), ui->status_row);
    gtk_widget_set_hexpand(status_button, TRUE);
    gtk_box_append(GTK_BOX(ui->status_row), status_button);
    gtk_box_append(GTK_BOX(ui->status_row), dismiss);
    gtk_widget_set_visible(ui->status_row, FALSE);

    create_keyboard_guide(pages[5]);
    create_keymap(pages[6], ui);

    // Overview: connections, quick profiles and shortcuts.
    GtkWidget *summary=vbox_new(16); add_class(summary,"stage-backdrop");

    GtkWidget *hero=hbox_new(8);
    gtk_widget_set_vexpand(hero,TRUE);
    GtkWidget *model_name=vbox_new(0);
    gtk_widget_set_hexpand(model_name,FALSE);
    gtk_box_append(GTK_BOX(model_name),label_new("F75","model-title"));
    gtk_box_append(GTK_BOX(model_name),label_new("Max","model-subtitle"));
    gtk_box_append(GTK_BOX(hero),model_name);
    ui->home_stage=keyboard_stage(ui,0,380);
    gtk_widget_set_hexpand(ui->home_stage,TRUE);
    gtk_box_append(GTK_BOX(hero),ui->home_stage);
    gtk_box_append(GTK_BOX(summary),hero);
    GtkWidget *status=hbox_new(16);
    GtkWidget *connections=vbox_new(4);
    gtk_box_append(GTK_BOX(status),connections);
    gtk_box_append(GTK_BOX(connections),make_status_card("Wired USB","network-wired-symbolic",&ui->wired_value,&ui->wired_detail));
    gtk_box_append(GTK_BOX(connections),make_status_card("Wireless","network-wireless-symbolic",&ui->dongle_value,&ui->dongle_detail));
    GtkWidget *battery=make_status_card("Battery","battery-good-symbolic",&ui->battery_value,&ui->battery_detail);
    ui->battery_button=make_button("Refresh battery","view-refresh-symbolic");
    g_signal_connect(ui->battery_button,"clicked",G_CALLBACK(on_battery_clicked),ui);
    GtkWidget *battery_box=vbox_new(8); gtk_box_append(GTK_BOX(battery_box),battery); gtk_box_append(GTK_BOX(battery_box),ui->battery_button);
    gtk_box_append(GTK_BOX(status),battery_box);
    gtk_widget_set_valign(battery_box,GTK_ALIGN_CENTER);
    GtkWidget *connection_info=gtk_expander_new(L("Connections"));
    gtk_expander_set_child(GTK_EXPANDER(connection_info), status);
    gtk_box_append(GTK_BOX(summary),connection_info); gtk_box_append(GTK_BOX(pages[0]),summary);
    GtkWidget *home_actions=hbox_new(20);
    gtk_box_append(GTK_BOX(pages[0]),gtk_separator_new(GTK_ORIENTATION_HORIZONTAL));
    gtk_box_append(GTK_BOX(pages[0]),home_actions);
    ui->home_profiles_panel=gtk_menu_button_new();
    gtk_menu_button_set_label(GTK_MENU_BUTTON(ui->home_profiles_panel),L("Apply profile now"));
    GtkWidget *profiles_popup=gtk_popover_new();
    GtkWidget *profiles_scroll=gtk_scrolled_window_new();
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(profiles_scroll),GTK_POLICY_NEVER,GTK_POLICY_AUTOMATIC);
    gtk_widget_set_size_request(profiles_scroll,240,210);
    ui->home_profiles=wrapping_flow(1,4);
    gtk_widget_set_valign(ui->home_profiles,GTK_ALIGN_START);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(profiles_scroll),ui->home_profiles);
    gtk_popover_set_child(GTK_POPOVER(profiles_popup),profiles_scroll);
    gtk_menu_button_set_popover(GTK_MENU_BUTTON(ui->home_profiles_panel),profiles_popup);
    gtk_box_append(GTK_BOX(home_actions),ui->home_profiles_panel);
    GtkWidget *home_level=gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL,1,5,1);
    gtk_range_set_round_digits(GTK_RANGE(home_level),0);
    gtk_widget_set_hexpand(home_level,TRUE);
    gtk_box_append(GTK_BOX(home_actions),setting_row("Brightness",home_level));
    GtkWidget *quick=wrapping_flow(2,12); gtk_box_append(GTK_BOX(connections),quick);
    const char *quick_details[]={"Wired operations require the keyboard over USB-C","Effects, colour and brightness","Show a picture or GIF on the keyboard display"};
    for(int i=0;i<3;i++) {
        GtkWidget *button=make_button(i==0 ? "Sync Clock" : i==1 ? "Open Lighting" : "Open Screen",i==0?"view-refresh-symbolic":icons[i]);
        if(i==1) add_class(button,"suggested-action");
        if(i==0) { ui->sync_button=button; g_signal_connect(button,"clicked",G_CALLBACK(on_sync_time_clicked),ui); }
        else { g_object_set_data(G_OBJECT(button),"page-name",(gpointer)names[i]); g_signal_connect(button,"clicked",G_CALLBACK(open_shortcut),navigation); }
        gtk_widget_set_tooltip_text(button, L(quick_details[i]));
        if(i==1) {
            gtk_widget_set_hexpand(button,FALSE);
            gtk_box_append(GTK_BOX(home_actions),button);
        } else gtk_flow_box_insert(GTK_FLOW_BOX(quick),button,-1);
    }

    // Lighting: keep the original effects on the first tab.
    GtkWidget *lighting_tabs = ui->lighting_tabs = gtk_stack_new();
    GtkWidget *lighting_switcher = gtk_stack_switcher_new();
    gtk_stack_switcher_set_stack(GTK_STACK_SWITCHER(lighting_switcher), GTK_STACK(lighting_tabs));
    gtk_box_append(GTK_BOX(pages[1]), lighting_switcher);
    gtk_box_append(GTK_BOX(pages[1]), lighting_tabs);
    GtkWidget *ordinary_lighting = vbox_new(12);
    gtk_stack_add_titled(GTK_STACK(lighting_tabs), ordinary_lighting, "effects", L("Effects"));
    GtkWidget *effects_note=requirement_note("Connect the keyboard by USB-C or through the 2.4G receiver.");
    gtk_box_append(GTK_BOX(ordinary_lighting),effects_note);
    GtkWidget *lighting_backdrop=vbox_new(12); add_class(lighting_backdrop,"stage-backdrop");
    ui->preview_badge=label_new("Preview · not applied","preview-badge");
    gtk_widget_set_halign(ui->preview_badge,GTK_ALIGN_START);
    gtk_box_append(GTK_BOX(lighting_backdrop),ui->preview_badge);
    gtk_box_append(GTK_BOX(lighting_backdrop),label_new("Preview is an approximation of the keyboard's effect","muted"));
    ui->lighting_stage=keyboard_stage(ui,1,320); gtk_box_append(GTK_BOX(lighting_backdrop),ui->lighting_stage);
    ui->effect_flow=wrapping_flow(20,10);
    for(int i=0;i<20;i++) {
        GtkWidget *button=gtk_button_new(); add_class(button,"effect-tile"); GtkWidget *box=vbox_new(5);
        GtkWidget *swatch=gtk_drawing_area_new(); gtk_widget_set_size_request(swatch,86,46);
        EffectSample *sample=g_new(EffectSample,1); sample->ui=ui; sample->mode=i;
        gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(swatch),draw_swatch,sample,g_free);
        GtkWidget *title=label_new(rgb_modes[i],"effect-title");
        gtk_label_set_max_width_chars(GTK_LABEL(title),14);
        gtk_label_set_xalign(GTK_LABEL(title),.5);
        gtk_box_append(GTK_BOX(box),swatch); gtk_box_append(GTK_BOX(box),title);
        gtk_button_set_child(GTK_BUTTON(button),box);
        g_object_set_data(G_OBJECT(button),"mode",GINT_TO_POINTER(i));
        g_signal_connect(button,"clicked",G_CALLBACK(effect_selected),ui); gtk_flow_box_insert(GTK_FLOW_BOX(ui->effect_flow),button,-1);
    }
    ui->gallery = gtk_expander_new(L("Effects"));
    gtk_expander_set_child(GTK_EXPANDER(ui->gallery), ui->effect_flow);
    gtk_box_insert_child_after(GTK_BOX(lighting_backdrop), ui->gallery, ui->preview_badge);
    GtkWidget *lighting_controls=vbox_new(12);
    gtk_box_append(GTK_BOX(ordinary_lighting), lighting_backdrop);
    gtk_box_append(GTK_BOX(ordinary_lighting), lighting_controls); ui->controls[0]=lighting_controls;
    ui->rgb_mode=make_combo(rgb_modes,20,11);
    ui->rgb_brightness=make_spin(1,5,5); ui->rgb_speed=make_spin(1,5,3);
    ui->rgb_direction=make_combo(directions,4,0); ui->rgb_colorful=gtk_switch_new();
    gtk_widget_set_halign(ui->rgb_colorful,GTK_ALIGN_START); gtk_switch_set_active(GTK_SWITCH(ui->rgb_colorful),TRUE);
    ui->rgb_color=gtk_color_button_new(); GdkRGBA color={0,.478,1,1}; gtk_color_chooser_set_rgba(GTK_COLOR_CHOOSER(ui->rgb_color),&color);
    gtk_widget_set_visible(ui->rgb_mode,FALSE);
    gtk_box_append(GTK_BOX(lighting_controls),ui->rgb_mode);
    GtkWidget *control_grid=wrapping_flow(2,12); gtk_box_append(GTK_BOX(lighting_controls),control_grid);
    const char *color_modes[]={"Single colour","Rainbow"};
    GtkWidget *color_controls=hbox_new(8);
    gtk_box_append(GTK_BOX(color_controls),segments(ui->rgb_colorful,2,color_modes,2,0));
    gtk_box_append(GTK_BOX(color_controls),ui->rgb_color);
    g_object_bind_property(ui->rgb_brightness,"value",gtk_range_get_adjustment(GTK_RANGE(home_level)),
                           "value",G_BINDING_BIDIRECTIONAL | G_BINDING_SYNC_CREATE);
    GtkWidget *widgets[]={level_slider(ui->rgb_brightness),level_slider(ui->rgb_speed),segments(ui->rgb_direction,1,directions,4,0),color_controls};
    const char *labels[]={"Brightness","Speed","Direction","Colour"};
    for(int i=0;i<4;i++) {
        GtkWidget *card=vbox_new(8); add_class(card,"control-card");
        gtk_box_append(GTK_BOX(card),label_new(labels[i],"section-title")); gtk_box_append(GTK_BOX(card),widgets[i]);
        gtk_flow_box_insert(GTK_FLOW_BOX(control_grid),card,-1);
    }
    GtkWidget *apply_row=ui->effects_bar=hbox_new(10);
    GtkWidget *apply_hint=ui->apply_hint=label_new("Changes are sent when you press Apply to Keyboard.","muted");
    gtk_widget_set_hexpand(apply_hint,TRUE); gtk_label_set_max_width_chars(GTK_LABEL(apply_hint),38);
    gtk_box_append(GTK_BOX(apply_row),apply_hint);
    ui->revert_button=make_button("Revert","edit-undo-symbolic"); g_signal_connect(ui->revert_button,"clicked",G_CALLBACK(revert_lighting),ui);
    ui->apply_rgb_button=make_button("Apply to Keyboard","emblem-ok-symbolic"); add_class(ui->apply_rgb_button,"suggested-action");
    g_signal_connect(ui->apply_rgb_button,"clicked",G_CALLBACK(on_apply_rgb_clicked),ui);
    gtk_widget_set_hexpand(ui->revert_button,FALSE); gtk_widget_set_hexpand(ui->apply_rgb_button,FALSE);
    gtk_box_append(GTK_BOX(apply_row),ui->revert_button); gtk_box_append(GTK_BOX(apply_row),ui->apply_rgb_button);

    GtkWidget *profile_content=NULL;
    GtkWidget *profile_panel=make_panel("Local profiles","","view-grid-symbolic",&profile_content); gtk_box_append(GTK_BOX(ordinary_lighting),profile_panel);
    ui->profiles_flow=wrapping_flow(4,8); gtk_box_append(GTK_BOX(profile_content),ui->profiles_flow);
    GtkWidget *profile_actions=wrapping_flow(4,8); ui->controls[1]=profile_actions;
    GtkWidget *save_profile=make_button("Save as New Profile…","list-add-symbolic");
    g_object_set_data(G_OBJECT(save_profile),"profile-action",GINT_TO_POINTER(1)); g_signal_connect(save_profile,"clicked",G_CALLBACK(profile_name_dialog),ui);
    ui->profile_update=make_button("Update","document-save-symbolic"); g_signal_connect(ui->profile_update,"clicked",G_CALLBACK(profile_update_clicked),ui);
    ui->profile_rename=make_button("Rename…","document-edit-symbolic"); g_object_set_data(G_OBJECT(ui->profile_rename),"profile-action",GINT_TO_POINTER(3));
    g_signal_connect(ui->profile_rename,"clicked",G_CALLBACK(profile_name_dialog),ui);
    ui->profile_delete=make_button("Delete…","edit-delete-symbolic"); g_signal_connect(ui->profile_delete,"clicked",G_CALLBACK(profile_delete_clicked),ui);
    GtkWidget *profile_buttons[]={save_profile,ui->profile_update,ui->profile_rename,ui->profile_delete};
    for(int i=0;i<4;i++) gtk_flow_box_insert(GTK_FLOW_BOX(profile_actions),profile_buttons[i],-1);
    gtk_box_append(GTK_BOX(profile_content),profile_actions);
    g_signal_connect(ui->rgb_mode,"changed",G_CALLBACK(lighting_changed),ui);
    g_signal_connect(ui->rgb_brightness,"value-changed",G_CALLBACK(lighting_changed),ui);
    g_signal_connect(ui->rgb_speed,"value-changed",G_CALLBACK(lighting_changed),ui);
    g_signal_connect(ui->rgb_direction,"changed",G_CALLBACK(lighting_changed),ui);
    g_signal_connect(ui->rgb_colorful,"notify::active",G_CALLBACK(colorful_changed),ui);
    g_signal_connect(ui->rgb_color,"color-set",G_CALLBACK(lighting_changed),ui);
    ui->launch=current_lighting(ui);
    create_custom_lighting(GTK_STACK(lighting_tabs), ui);
    ui->upload_bar = hbox_new(12);
    GtkWidget *bars[] = {ui->upload_bar, apply_row, ui->per_key_apply, ui->keymap_bar, ui->status_row};
    for (size_t i = 0; i < G_N_ELEMENTS(bars); i++) {
        gtk_widget_set_margin_start(bars[i], 24);
        gtk_widget_set_margin_end(bars[i], 24);
        gtk_widget_set_margin_bottom(bars[i], 12);
        gtk_box_append(GTK_BOX(detail), bars[i]);
    }
    g_signal_connect(ui->stack, "notify::visible-child-name", G_CALLBACK(update_action_bars), ui);
    g_signal_connect(lighting_tabs, "notify::visible-child-name", G_CALLBACK(update_action_bars), ui);
    update_action_bars(NULL, NULL, ui);

    // Display: exact encoded pixels in a framed screen and on the keyboard.
    GtkWidget *usb_note=requirement_note("Connect the keyboard with a USB-C cable to use these controls.");
    gtk_box_append(GTK_BOX(pages[2]),usb_note);
    GtkWidget *screen_backdrop=vbox_new(12); add_class(screen_backdrop,"stage-backdrop");
    GtkWidget *screen_pair=wrapping_flow(2,20); gtk_box_append(GTK_BOX(screen_backdrop),screen_pair);
    GtkWidget *screen_column=vbox_new(12);
    ui->screen_preview=gtk_picture_new(); gtk_picture_set_content_fit(GTK_PICTURE(ui->screen_preview),GTK_CONTENT_FIT_CONTAIN);
    gtk_picture_set_can_shrink(GTK_PICTURE(ui->screen_preview),TRUE);
    gtk_widget_set_size_request(ui->screen_preview,192,192); gtk_widget_set_halign(ui->screen_preview,GTK_ALIGN_CENTER);
    add_class(ui->screen_preview,"screen-bezel"); gtk_box_append(GTK_BOX(screen_column),ui->screen_preview);
    ui->frame_label=label_new("Exactly what the keyboard screen will show","muted"); gtk_box_append(GTK_BOX(screen_column),ui->frame_label);
    gtk_flow_box_insert(GTK_FLOW_BOX(screen_pair),screen_column,-1);
    ui->screen_stage=keyboard_stage(ui,2,220); gtk_flow_box_insert(GTK_FLOW_BOX(screen_pair),ui->screen_stage,0);
    GtkWidget *frame_scroll=gtk_scrolled_window_new(); gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(frame_scroll),GTK_POLICY_AUTOMATIC,GTK_POLICY_NEVER);
    ui->frame_strip=wrapping_flow(255,4); gtk_flow_box_set_min_children_per_line(GTK_FLOW_BOX(ui->frame_strip),255);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(frame_scroll),ui->frame_strip);
    gtk_widget_set_size_request(frame_scroll,-1,64);
    g_object_set_data(G_OBJECT(ui->frame_strip),"scroller",frame_scroll);
    gtk_widget_set_visible(frame_scroll,FALSE); gtk_box_append(GTK_BOX(screen_backdrop),frame_scroll);
    gtk_widget_set_visible(ui->frame_strip,FALSE); gtk_box_append(GTK_BOX(pages[2]),screen_backdrop);
    GtkWidget *picture_content=NULL;
    GtkWidget *picture_panel=make_panel("Picture","PNG, JPEG, GIF, BMP, TIFF or WebP. Shown at 128 × 128.","image-x-generic-symbolic",&picture_content);
    ui->controls[2]=picture_content; gtk_box_append(GTK_BOX(pages[2]),picture_panel);
    ui->selected_image_label=label_new("No file selected","muted");
    gtk_label_set_ellipsize(GTK_LABEL(ui->selected_image_label),PANGO_ELLIPSIZE_MIDDLE); gtk_label_set_wrap(GTK_LABEL(ui->selected_image_label),FALSE);
    ui->choose_image_button=make_button("Choose File…","document-open-symbolic"); g_signal_connect(ui->choose_image_button,"clicked",G_CALLBACK(on_choose_image_clicked),ui);
    GtkWidget *file_row=hbox_new(12); gtk_box_append(GTK_BOX(file_row),ui->selected_image_label); gtk_box_append(GTK_BOX(file_row),ui->choose_image_button);
    gtk_box_append(GTK_BOX(picture_content),file_row);
    ui->display_slot=make_spin(1,255,1); ui->fit_mode=make_combo(fit_values,3,0);
    ui->crop_button=make_button("Crop Photo","image-crop-symbolic");
    ui->clear_crop_button=make_button("Clear Crop","edit-undo-symbolic");
    g_signal_connect(ui->crop_button,"clicked",G_CALLBACK(on_edit_crop),ui);
    g_signal_connect(ui->clear_crop_button,"clicked",G_CALLBACK(on_clear_crop),ui);
    GtkWidget *crop_row = hbox_new(8);
    gtk_box_append(GTK_BOX(crop_row), ui->crop_button);
    gtk_box_append(GTK_BOX(crop_row), ui->clear_crop_button);
    gtk_box_append(GTK_BOX(picture_content), crop_row);
    ui->fit_controls=segments(ui->fit_mode,1,fit_values,3,0);
    gtk_box_append(GTK_BOX(picture_content),setting_row("Fit",ui->fit_controls));
    gtk_box_append(GTK_BOX(ui->upload_bar), label_new("Slot", "section-title"));
    gtk_box_append(GTK_BOX(ui->upload_bar), ui->display_slot);
    g_signal_connect(ui->fit_mode,"changed",G_CALLBACK(fit_changed),ui);
    ui->upload_progress=gtk_progress_bar_new(); gtk_progress_bar_set_show_text(GTK_PROGRESS_BAR(ui->upload_progress),TRUE);
    gtk_widget_set_hexpand(ui->upload_progress, TRUE);
    gtk_box_append(GTK_BOX(ui->upload_bar), ui->upload_progress);
    ui->upload_image_button=make_button("Upload to Keyboard","go-down-symbolic"); add_class(ui->upload_image_button,"suggested-action");
    g_signal_connect(ui->upload_image_button,"clicked",G_CALLBACK(on_upload_image_clicked),ui); gtk_box_append(GTK_BOX(ui->upload_bar),ui->upload_image_button);
    GtkDropTarget *drop=gtk_drop_target_new(G_TYPE_FILE,GDK_ACTION_COPY); g_signal_connect(drop,"drop",G_CALLBACK(image_dropped),ui);
    gtk_widget_add_controller(pages[2],GTK_EVENT_CONTROLLER(drop));
    GtkWidget *clock_content=NULL; GtkWidget *clock_panel=make_panel("Screen clock","Wired operations require the keyboard over USB-C","preferences-system-time-symbolic",&clock_content);
    GtkWidget *clock_button=make_button("Sync Clock","view-refresh-symbolic");
    g_signal_connect(clock_button,"clicked",G_CALLBACK(on_sync_time_clicked),ui); gtk_box_append(GTK_BOX(clock_content),clock_button); gtk_box_append(GTK_BOX(pages[2]),clock_panel);
    ui->controls[3]=clock_content;

    GtkWidget *performance_note=requirement_note("Plug in the 2.4G receiver to use these controls."); gtk_box_append(GTK_BOX(pages[3]),performance_note);
    GtkWidget *performance_columns=wrapping_flow(1,16); gtk_box_append(GTK_BOX(pages[3]),performance_columns);
    GtkWidget *typing=NULL; GtkWidget *typing_panel=make_panel("Typing","Changes are sent when you press Apply.","input-keyboard-symbolic",&typing);
    ui->controls[4]=typing; gtk_flow_box_insert(GTK_FLOW_BOX(performance_columns),typing_panel,-1);
    ui->response_level=make_combo(responses,5,0); ui->sleep_time=make_combo(sleep_values,4,1);
    gtk_box_append(GTK_BOX(typing),setting_row("Key response",ui->response_level)); gtk_box_append(GTK_BOX(typing),setting_row("Sleep after",segments(ui->sleep_time,1,sleep_values,4,0)));
    ui->apply_performance_button=make_button("Apply","emblem-ok-symbolic"); add_class(ui->apply_performance_button,"suggested-action");
    g_signal_connect(ui->apply_performance_button,"clicked",G_CALLBACK(on_apply_performance_clicked),ui); gtk_widget_set_halign(ui->apply_performance_button,GTK_ALIGN_END);
    GtkWidget *game=NULL; GtkWidget *game_panel=make_panel("Game Mode","Locks the Windows/Super key. Also sends the Typing settings above.","input-gaming-symbolic",&game);
    ui->controls[5]=game; gtk_flow_box_insert(GTK_FLOW_BOX(performance_columns),game_panel,-1);
    ui->game_mode_button=make_button("Enable Game Mode","changes-prevent-symbolic"); g_signal_connect(ui->game_mode_button,"clicked",G_CALLBACK(on_game_mode_clicked),ui);
    ui->restore_command_button=make_button("Restore Windows/Super Key","edit-undo-symbolic"); g_signal_connect(ui->restore_command_button,"clicked",G_CALLBACK(on_restore_command_clicked),ui);
    gtk_widget_set_vexpand(ui->apply_performance_button,TRUE);
    gtk_widget_set_valign(ui->apply_performance_button,GTK_ALIGN_END);
    gtk_box_append(GTK_BOX(pages[3]),ui->apply_performance_button);
    gtk_box_append(GTK_BOX(game),ui->game_mode_button); gtk_box_append(GTK_BOX(game),ui->restore_command_button);

    GtkWidget *general=vbox_new(10); gtk_box_append(GTK_BOX(pages[4]),general);
    ui->language_combo=gtk_combo_box_text_new(); append_language_items(GTK_COMBO_BOX_TEXT(ui->language_combo));
    char language[32]={0}; aula_linux_current_language_code(language,sizeof(language)); ui->selected_language_index=language_index_for_code(language);
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->language_combo),ui->selected_language_index); g_signal_connect(ui->language_combo,"changed",G_CALLBACK(on_language_changed),ui);
    gtk_widget_set_hexpand(ui->language_combo,TRUE);
    gtk_widget_set_halign(ui->language_combo,GTK_ALIGN_END);
    gtk_box_append(GTK_BOX(general),setting_row("Language",ui->language_combo));
    create_updates(pages[4],detail,ui);
    GtkWidget *danger=NULL; GtkWidget *danger_panel=make_panel("Danger Zone","Clears uploaded screen images and resets keyboard settings changed by this app.","dialog-warning-symbolic",&danger);
    ui->factory_reset_button=make_button("Factory Reset Keyboard…","edit-delete-symbolic"); add_class(ui->factory_reset_button,"destructive-action");
    g_signal_connect(ui->factory_reset_button,"clicked",G_CALLBACK(confirm_reset),ui);
    gtk_widget_set_vexpand(danger_panel,TRUE); gtk_widget_set_valign(danger_panel,GTK_ALIGN_END);
    gtk_widget_set_halign(ui->factory_reset_button,GTK_ALIGN_START);
    gtk_box_append(GTK_BOX(danger),ui->factory_reset_button); gtk_box_append(GTK_BOX(pages[4]),danger_panel);
    GtkWidget *connection_title=label_new("", "connection-title");
    g_object_bind_property(ui->ready_pill,"label",connection_title,"label",G_BINDING_SYNC_CREATE);
    gtk_box_append(GTK_BOX(pages[7]),connection_title);
    GtkWidget *endpoints=NULL; GtkWidget *endpoint_panel=make_panel("Connections","Diagnostic view for permissions and transport troubleshooting","network-transmit-receive-symbolic",&endpoints);
    GtkWidget *rescan=make_button("Rescan","view-refresh-symbolic"); add_class(rescan,"suggested-action"); gtk_widget_set_halign(rescan,GTK_ALIGN_END); g_signal_connect(rescan,"clicked",G_CALLBACK(on_rescan_clicked),ui); gtk_widget_set_vexpand(rescan,TRUE); gtk_widget_set_valign(rescan,GTK_ALIGN_END);
    gtk_box_append(GTK_BOX(endpoints),label_new("Linux udev hidraw access is required for keyboard commands.","muted"));
    GtkWidget *endpoint_view=gtk_text_view_new(); gtk_text_view_set_editable(GTK_TEXT_VIEW(endpoint_view),FALSE); gtk_text_view_set_monospace(GTK_TEXT_VIEW(endpoint_view),TRUE);
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(endpoint_view),GTK_WRAP_WORD_CHAR); ui->endpoint_buffer=gtk_text_view_get_buffer(GTK_TEXT_VIEW(endpoint_view));
    GtkWidget *endpoint_scroll=gtk_scrolled_window_new(); gtk_widget_set_size_request(endpoint_scroll,-1,260);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(endpoint_scroll),endpoint_view); gtk_box_append(GTK_BOX(endpoints),endpoint_scroll); gtk_box_append(GTK_BOX(pages[7]),endpoint_panel);
    gtk_box_append(GTK_BOX(pages[7]),rescan);

    GtkWidget *log_header=hbox_new(12); ui->log_count=label_new("0 entries","muted"); gtk_box_append(GTK_BOX(log_header),ui->log_count);
    GtkWidget *copy=make_button("Copy Log","edit-copy-symbolic"); g_signal_connect(copy,"clicked",G_CALLBACK(copy_log),ui); gtk_box_append(GTK_BOX(log_header),copy);
    add_class(copy,"suggested-action"); gtk_widget_set_hexpand(copy,FALSE); gtk_widget_set_hexpand(ui->log_count,TRUE);
    GtkWidget *log_scroll=gtk_scrolled_window_new(); gtk_widget_set_vexpand(log_scroll,TRUE); gtk_widget_set_size_request(log_scroll,-1,320);
    ui->log_view=GTK_TEXT_VIEW(gtk_text_view_new()); gtk_text_view_set_editable(ui->log_view,FALSE); gtk_text_view_set_monospace(ui->log_view,TRUE);
    gtk_text_view_set_wrap_mode(ui->log_view,GTK_WRAP_WORD_CHAR); ui->log_buffer=gtk_text_view_get_buffer(ui->log_view);
    gtk_text_buffer_create_tag(ui->log_buffer, "timestamp", "foreground", "#ff791b", NULL);
    gtk_text_view_set_pixels_above_lines(ui->log_view, 9);
    gtk_text_view_set_pixels_below_lines(ui->log_view, 9);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(log_scroll),GTK_WIDGET(ui->log_view)); gtk_box_append(GTK_BOX(pages[8]),log_scroll);
    gtk_box_append(GTK_BOX(pages[8]),log_header);
    g_object_set_data(G_OBJECT(ui->wired_detail),"requirement-note",usb_note);
    g_object_set_data(G_OBJECT(ui->dongle_detail),"effects-note",effects_note);
    g_object_set_data(G_OBJECT(ui->dongle_detail),"performance-note",performance_note);
    g_object_set_data(G_OBJECT(ui->sync_button),"screen-clock",clock_button);
    gtk_list_box_select_row(GTK_LIST_BOX(navigation),gtk_list_box_get_row_at_index(GTK_LIST_BOX(navigation),0));
    append_log(ui,L("Linux app started.")); refresh_endpoints(ui,FALSE);
    update_lighting_preview(ui); refresh_profiles(ui);
    ui->animation_timer=g_timeout_add(50,animate_previews,ui);
    ui->refresh_timer_id=g_timeout_add_seconds(2,poll_devices,ui);
    g_object_set_data_full(G_OBJECT(window),"aula-ui",ui,destroy_ui);
    tray_start(ui);
    gtk_window_present(ui->window);
}

int aula_linux_app_run(int argc, char **argv) {
    GtkApplication *app = gtk_application_new("vitalyart.aula-f75-max-driver", G_APPLICATION_DEFAULT_FLAGS);
    g_signal_connect(app, "activate", G_CALLBACK(activate), NULL);
    GSimpleAction *quit = g_simple_action_new("quit", NULL);
    g_signal_connect(quit, "activate", G_CALLBACK(quit_action), app);
    g_action_map_add_action(G_ACTION_MAP(app), G_ACTION(quit));
    g_object_unref(quit);
    const char *accelerators[] = {"<Primary>q", NULL};
    gtk_application_set_accels_for_action(app, "app.quit", accelerators);
    int status = g_application_run(G_APPLICATION(app), argc, argv);
    g_autofree char *restart_path = g_object_steal_data(G_OBJECT(app), "restart-path");
    g_object_unref(app);
    if (restart_path) {
        char *restart_argv[] = {restart_path, NULL};
        g_autoptr(GError) error = NULL;
        if (!g_spawn_async(NULL, restart_argv, NULL, G_SPAWN_DEFAULT, NULL, NULL, NULL, &error))
            g_printerr("%s\n", error->message);
    }
    return status;
}
