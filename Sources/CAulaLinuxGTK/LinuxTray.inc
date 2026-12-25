// The panel owns the menu UI. Keep the item and its menu on the same session bus connection.
#define TRAY_WATCHER "org.kde.StatusNotifierWatcher"
#define TRAY_WATCHER_PATH "/StatusNotifierWatcher"
#define TRAY_ITEM_PATH "/StatusNotifierItem"
#define TRAY_MENU_PATH "/AulaTrayMenu"
#define TRAY_MENU_INTERFACE "com.canonical.dbusmenu"

enum {
    TRAY_OPEN = 1, TRAY_USB, TRAY_RECEIVER, TRAY_BLUETOOTH, TRAY_DISCONNECTED,
    TRAY_BRIGHTNESS, TRAY_TOGGLE, TRAY_PROFILES, TRAY_ERROR, TRAY_REACTIVE,
    TRAY_STOP, TRAY_QUIT, TRAY_SEPARATOR, TRAY_LAST_SEPARATOR,
    TRAY_LEVEL = 20, TRAY_PROFILE = 100
};

struct LinuxTray {
    GDBusConnection *bus;
    GDBusObjectManager *bluez;
    GDBusProxy *battery_characteristic;
    GVariant *menu, *icon;
    char *watcher_owner;
    guint recovery_timer;
    gboolean notify_failed, received_level;
    guint watch, signals, item_id, menu_id, revision, generation;
    gboolean available, registered, battery_read_pending, battery_notifying;
    guint battery_generation;
    gint64 next_battery_read;
    int bluez_battery_percent, gatt_battery_percent;
};

static const char tray_xml[] =
    "<node>"
    "<interface name='org.kde.StatusNotifierItem'>"
    "<method name='Activate'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='ContextMenu'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='SecondaryActivate'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
    "<method name='Scroll'><arg type='i' direction='in'/><arg type='s' direction='in'/></method>"
    "<property name='Category' type='s' access='read'/><property name='Id' type='s' access='read'/>"
    "<property name='Title' type='s' access='read'/><property name='Status' type='s' access='read'/>"
    "<property name='WindowId' type='u' access='read'/><property name='IconName' type='s' access='read'/>"
    "<property name='IconPixmap' type='a(iiay)' access='read'/>"
    "<property name='ItemIsMenu' type='b' access='read'/><property name='Menu' type='o' access='read'/>"
    "</interface>"
    "<interface name='com.canonical.dbusmenu'>"
    "<property name='Version' type='u' access='read'/>"
    "<property name='TextDirection' type='s' access='read'/><property name='Status' type='s' access='read'/>"
    "<method name='GetLayout'><arg type='i' direction='in'/><arg type='i' direction='in'/>"
    "<arg type='as' direction='in'/><arg type='u' direction='out'/><arg type='(ia{sv}av)' direction='out'/></method>"
    "<method name='GetGroupProperties'><arg type='ai' direction='in'/><arg type='as' direction='in'/>"
    "<arg type='a(ia{sv})' direction='out'/></method>"
    "<method name='GetProperty'><arg type='i' direction='in'/><arg type='s' direction='in'/>"
    "<arg type='v' direction='out'/></method>"
    "<method name='Event'><arg type='i' direction='in'/><arg type='s' direction='in'/>"
    "<arg type='v' direction='in'/><arg type='u' direction='in'/></method>"
    "<method name='EventGroup'><arg type='a(isvu)' direction='in'/><arg type='ai' direction='out'/></method>"
    "<method name='AboutToShow'><arg type='i' direction='in'/><arg type='b' direction='out'/></method>"
    "<method name='AboutToShowGroup'><arg type='ai' direction='in'/>"
    "<arg type='ai' direction='out'/><arg type='ai' direction='out'/></method>"
    "<signal name='ItemsPropertiesUpdated'><arg type='a(ia{sv})'/><arg type='a(ias)'/></signal>"
    "<signal name='LayoutUpdated'><arg type='u'/><arg type='i'/></signal>"
    "</interface>"
    "</node>";

static gboolean tray_available(AulaLinuxUI *ui) {
    return ui->tray && (ui->tray->available || ui->tray->recovery_timer);
}

static gboolean tray_can_adjust(AulaLinuxUI *ui) {
    return !ui->closed && !ui->busy && !ui->reactive_cancel && can_configure_keyboard(ui);
}

static LightingState tray_current_lighting(AulaLinuxUI *ui) {
    LightingState settings = ui->has_applied ? ui->applied : ui->launch;
    if (ui->per_key_brightness > 0) {
        settings.mode = 0x80;
        settings.brightness = ui->per_key_brightness;
    }
    return settings;
}

static GVariant *tray_menu_item(int id, const char *label, gboolean enabled, int checked,
                                GVariantBuilder *children) {
    GVariantBuilder properties = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE_VARDICT);
    if (label) g_variant_builder_add(&properties, "{sv}", "label", g_variant_new_string(label));
    if (!enabled) g_variant_builder_add(&properties, "{sv}", "enabled", g_variant_new_boolean(FALSE));
    if (checked >= 0) {
        g_variant_builder_add(&properties, "{sv}", "toggle-type", g_variant_new_string("radio"));
        g_variant_builder_add(&properties, "{sv}", "toggle-state", g_variant_new_int32(checked));
    }
    if (children) g_variant_builder_add(&properties, "{sv}", "children-display", g_variant_new_string("submenu"));
    if (id == TRAY_SEPARATOR || id == TRAY_LAST_SEPARATOR)
        g_variant_builder_add(&properties, "{sv}", "type", g_variant_new_string("separator"));
    return g_variant_new("(ia{sv}@av)", id, &properties,
        children ? g_variant_builder_end(children) : g_variant_new_array(G_VARIANT_TYPE_VARIANT, NULL, 0));
}

static void tray_battery_row(GVariantBuilder *rows, int id, DisplayedBattery battery) {
    char value[64], label[128];
    format_battery_value(value, sizeof(value), battery);
    format_localized(label, sizeof(label), "%@: %@", battery.connection, value);
    g_variant_builder_add(rows, "v", tray_menu_item(id, label, FALSE, -1, NULL));
}

static GVariant *tray_find_item(GVariant *item, int id) {
    int current = 0;
    g_variant_get_child(item, 0, "i", &current);
    if (id == current) return g_variant_ref(item);
    g_autoptr(GVariant) children = g_variant_get_child_value(item, 2);
    for (gsize index = 0; index < g_variant_n_children(children); index++) {
        g_autoptr(GVariant) box = g_variant_get_child_value(children, index);
        g_autoptr(GVariant) child = g_variant_get_variant(box);
        GVariant *found = tray_find_item(child, id);
        if (found) return found;
    }
    return NULL;
}

// Panels cache item properties independently of the menu layout. Notify them
// explicitly when labels, sensitivity or toggle states change on existing IDs.
static void tray_collect_property_updates(GVariant *old_menu, GVariant *item,
                                         GVariantBuilder *updated, GVariantBuilder *removed) {
    int id;
    g_variant_get_child(item, 0, "i", &id);
    g_autoptr(GVariant) old_item = tray_find_item(old_menu, id);
    if (old_item) {
        g_autoptr(GVariant) old_properties = g_variant_get_child_value(old_item, 1);
        g_autoptr(GVariant) properties = g_variant_get_child_value(item, 1);
        GVariantBuilder changes = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE_VARDICT);
        GVariantBuilder missing = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE_STRING_ARRAY);
        gboolean has_changes = FALSE, has_missing = FALSE;
        GVariantIter iter;
        const char *name;
        GVariant *value;
        g_variant_iter_init(&iter, properties);
        while (g_variant_iter_next(&iter, "{&sv}", &name, &value)) {
            g_autoptr(GVariant) old_value = g_variant_lookup_value(old_properties, name, NULL);
            if (!old_value || !g_variant_equal(value, old_value)) {
                g_variant_builder_add(&changes, "{sv}", name, value);
                has_changes = TRUE;
            }
            g_variant_unref(value);
        }
        g_variant_iter_init(&iter, old_properties);
        while (g_variant_iter_next(&iter, "{&sv}", &name, &value)) {
            g_autoptr(GVariant) current = g_variant_lookup_value(properties, name, NULL);
            if (!current) {
                g_variant_builder_add(&missing, "s", name);
                has_missing = TRUE;
            }
            g_variant_unref(value);
        }
        if (has_changes) g_variant_builder_add(updated, "(ia{sv})", id, &changes);
        else g_variant_builder_clear(&changes);
        if (has_missing) g_variant_builder_add(removed, "(ias)", id, &missing);
        else g_variant_builder_clear(&missing);
    }
    g_autoptr(GVariant) children = g_variant_get_child_value(item, 2);
    for (gsize index = 0; index < g_variant_n_children(children); index++) {
        g_autoptr(GVariant) box = g_variant_get_child_value(children, index);
        g_autoptr(GVariant) child = g_variant_get_variant(box);
        tray_collect_property_updates(old_menu, child, updated, removed);
    }
}

static void tray_refresh(AulaLinuxUI *ui) {
    LinuxTray *tray = ui->tray;
    if (!tray || ui->closed) return;

    GVariantBuilder rows = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("av"));
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_OPEN, L("Open Aula"), TRUE, -1, NULL));
    if (ui->wired_count) g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_USB, "USB-C", FALSE, -1, NULL));
    DisplayedBattery battery = displayed_battery(ui);
    if (battery.connection)
        tray_battery_row(&rows, ui->bluetooth_connected ? TRAY_BLUETOOTH : TRAY_RECEIVER, battery);
    if (!ui->wired_count && !receiver_connected(ui) && !ui->bluetooth_connected)
        g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_DISCONNECTED, L("Not connected"), FALSE, -1, NULL));
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_SEPARATOR, NULL, TRUE, -1, NULL));

    gboolean enabled = tray_can_adjust(ui);
    LightingState lighting = tray_current_lighting(ui);
    GVariantBuilder levels = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("av"));
    for (int level = 1; level <= 5; level++) {
        char label[8];
        g_snprintf(label, sizeof(label), "%d", level);
        g_variant_builder_add(&levels, "v",
            tray_menu_item(TRAY_LEVEL + level, label, enabled && lighting.mode != 0,
                           level == lighting.brightness, NULL));
    }
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_BRIGHTNESS, L("Brightness"),
                                                   enabled && lighting.mode != 0, -1, &levels));
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_TOGGLE,
        L(lighting.mode == 0 ? "Turn Lighting On" : "Turn Lighting Off"), enabled, -1, NULL));
    GVariantBuilder profiles = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("av"));
    guint profile_count = ui->profile_names ? ui->profile_names->len : 0;
    for (guint index = 0; index < profile_count; index++) {
        const char *label = g_ptr_array_index(ui->profile_names, index);
        g_variant_builder_add(&profiles, "v", tray_menu_item(TRAY_PROFILE + index, label, enabled, -1, NULL));
    }
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_PROFILES, L("Apply profile now"),
                                                   enabled && profile_count > 0, -1, &profiles));
    if (ui->tray_lighting_error)
        g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_ERROR, ui->tray_lighting_error, FALSE, -1, NULL));

    if (ui->reactive_cancel) {
        char label[128];
        format_localized(label, sizeof(label), "Reactive: %@", L(ui->reactive_music ? "Music" : "CPU Load"));
        g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_REACTIVE, label, FALSE, -1, NULL));
        g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_STOP, L("Stop Reactive Lighting"),
            !g_cancellable_is_cancelled(ui->reactive_cancel), -1, NULL));
    }
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_LAST_SEPARATOR, NULL, TRUE, -1, NULL));
    g_variant_builder_add(&rows, "v", tray_menu_item(TRAY_QUIT, L("Quit"), TRUE, -1, NULL));

    g_autoptr(GVariant) menu = g_variant_ref_sink(tray_menu_item(0, NULL, TRUE, -1, &rows));
    if (tray->menu && g_variant_equal(tray->menu, menu)) return;
    g_autoptr(GVariant) old_menu = g_steal_pointer(&tray->menu);
    tray->menu = g_variant_ref(menu);
    tray->revision++;
    if (tray->menu_id && old_menu) {
        GVariantBuilder updated = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("a(ia{sv})"));
        GVariantBuilder removed = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("a(ias)"));
        tray_collect_property_updates(old_menu, menu, &updated, &removed);
        g_autoptr(GVariant) changes = g_variant_ref_sink(g_variant_new("(a(ia{sv})a(ias))", &updated, &removed));
        g_autoptr(GVariant) updates = g_variant_get_child_value(changes, 0);
        g_autoptr(GVariant) removals = g_variant_get_child_value(changes, 1);
        if (g_variant_n_children(updates) || g_variant_n_children(removals))
            g_dbus_connection_emit_signal(tray->bus, NULL, TRAY_MENU_PATH, TRAY_MENU_INTERFACE,
                                          "ItemsPropertiesUpdated", changes, NULL);
    }
    if (tray->menu_id)
        g_dbus_connection_emit_signal(tray->bus, NULL, TRAY_MENU_PATH, TRAY_MENU_INTERFACE,
                                      "LayoutUpdated", g_variant_new("(ui)", tray->revision, 0), NULL);
}

static void tray_activate_item(AulaLinuxUI *ui, int id) {
    if (ui->closed) return;
    if (id == TRAY_OPEN) {
        gtk_window_present(ui->window);
        return;
    }
    if (id == TRAY_QUIT) {
        quit_application(ui);
        return;
    }
    if (id == TRAY_STOP && ui->reactive_cancel) {
        g_cancellable_cancel(ui->reactive_cancel);
        tray_refresh(ui);
        return;
    }
    if (!tray_can_adjust(ui)) return;

    CommandJob job = {.from_tray = TRUE, .tray_profile = -1, .lighting = tray_current_lighting(ui)};
    if (id > TRAY_LEVEL && id <= TRAY_LEVEL + 5 && job.lighting.mode != 0) {
        job.lighting.brightness = id - TRAY_LEVEL;
    } else if (id == TRAY_TOGGLE && job.lighting.mode != 0) {
        job.tray_turning_off = TRUE;
        job.lighting_before_off = job.lighting;
        job.lighting.mode = 0;
    } else if (id == TRAY_TOGGLE) {
        job.lighting = ui->has_lighting_before_off ? ui->lighting_before_off : ui->launch;
    } else if (id >= TRAY_PROFILE && id - TRAY_PROFILE < ui->profile_count) {
        int values[6] = {0};
        char name[512] = {0};
        job.tray_profile = id - TRAY_PROFILE;
        if (aula_profiles(0, job.tray_profile, NULL, values, name, sizeof(name)) < 0) return;
        job.lighting = values_state(values);
    } else {
        return;
    }
    g_clear_pointer(&ui->tray_lighting_error, g_free);
    start_command_with_settings(ui, 4, &job);
}

static void apply_quick_profile(AulaLinuxUI *ui, int index) {
    tray_activate_item(ui, TRAY_PROFILE + index);
}

static GVariant *tray_menu_properties(GVariant *item, GVariant *names) {
    g_autoptr(GVariant) properties = g_variant_get_child_value(item, 1);
    if (g_variant_n_children(names) == 0) return g_variant_ref(properties);
    GVariantBuilder filtered = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE_VARDICT);
    GVariantIter iter;
    const char *name;
    g_variant_iter_init(&iter, names);
    while (g_variant_iter_next(&iter, "&s", &name)) {
        g_autoptr(GVariant) value = g_variant_lookup_value(properties, name, NULL);
        if (value) g_variant_builder_add(&filtered, "{sv}", name, value);
    }
    return g_variant_builder_end(&filtered);
}

static GVariant *tray_layout(GVariant *item, int depth, GVariant *names) {
    int id = 0;
    g_variant_get_child(item, 0, "i", &id);
    GVariantBuilder layout = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("av"));
    if (depth != 0) {
        g_autoptr(GVariant) children = g_variant_get_child_value(item, 2);
        for (gsize index = 0; index < g_variant_n_children(children); index++) {
            g_autoptr(GVariant) box = g_variant_get_child_value(children, index);
            g_autoptr(GVariant) child = g_variant_get_variant(box);
            g_variant_builder_add(&layout, "v", tray_layout(child, depth < 0 ? -1 : depth - 1, names));
        }
    }
    return g_variant_new("(i@a{sv}av)", id, tray_menu_properties(item, names), &layout);
}

static gboolean tray_event(AulaLinuxUI *ui, GVariant *menu, GVariant *event) {
    int id = 0;
    const char *name;
    g_variant_get_child(event, 0, "i", &id);
    g_variant_get_child(event, 1, "&s", &name);
    g_autoptr(GVariant) item = tray_find_item(menu, id);
    if (!item) return FALSE;
    if (g_str_equal(name, "clicked")) tray_activate_item(ui, id);
    return TRUE;
}

static void tray_method(GDBusConnection *bus, const char *sender, const char *path,
                        const char *interface, const char *method, GVariant *parameters,
                        GDBusMethodInvocation *invocation, gpointer data) {
    (void)bus; (void)sender; (void)path;
    AulaLinuxUI *ui = data;
    if (ui->closed) {
        g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR, G_DBUS_ERROR_FAILED, "Window closed");
        return;
    }
    if (!g_str_equal(interface, TRAY_MENU_INTERFACE)) {
        if (g_str_equal(method, "Activate") || g_str_equal(method, "SecondaryActivate"))
            tray_activate_item(ui, TRAY_OPEN);
        g_dbus_method_invocation_return_value(invocation, NULL);
        return;
    }

    g_autoptr(GVariant) menu = g_variant_ref(ui->tray->menu);
    if (g_str_equal(method, "GetLayout")) {
        int id, depth;
        g_autoptr(GVariant) names = NULL;
        g_variant_get(parameters, "(ii@as)", &id, &depth, &names);
        g_autoptr(GVariant) item = tray_find_item(menu, id);
        if (item) {
            g_dbus_method_invocation_return_value(invocation,
                g_variant_new("(u@(ia{sv}av))", ui->tray->revision, tray_layout(item, depth, names)));
            return;
        }
    } else if (g_str_equal(method, "GetGroupProperties")) {
        g_autoptr(GVariant) ids = NULL, names = NULL;
        g_variant_get(parameters, "(@ai@as)", &ids, &names);
        GVariantBuilder result = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("a(ia{sv})"));
        GVariantIter iter;
        int id;
        g_variant_iter_init(&iter, ids);
        while (g_variant_iter_next(&iter, "i", &id)) {
            g_autoptr(GVariant) item = tray_find_item(menu, id);
            if (item) g_variant_builder_add(&result, "(i@a{sv})", id, tray_menu_properties(item, names));
        }
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(a(ia{sv}))", &result));
        return;
    } else if (g_str_equal(method, "GetProperty")) {
        int id;
        const char *name;
        g_variant_get(parameters, "(i&s)", &id, &name);
        g_autoptr(GVariant) item = tray_find_item(menu, id);
        if (item) {
            g_autoptr(GVariant) properties = g_variant_get_child_value(item, 1);
            g_autoptr(GVariant) value = g_variant_lookup_value(properties, name, NULL);
            if (!value && (g_str_equal(name, "enabled") || g_str_equal(name, "visible")))
                value = g_variant_ref_sink(g_variant_new_boolean(TRUE));
            if (value) {
                g_dbus_method_invocation_return_value(invocation, g_variant_new("(v)", value));
                return;
            }
        }
    } else if (g_str_equal(method, "Event")) {
        tray_event(ui, menu, parameters);
        g_dbus_method_invocation_return_value(invocation, NULL);
        return;
    } else if (g_str_equal(method, "EventGroup")) {
        g_autoptr(GVariant) events = g_variant_get_child_value(parameters, 0);
        GVariantBuilder rejected = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("ai"));
        for (gsize index = 0; index < g_variant_n_children(events); index++) {
            g_autoptr(GVariant) event = g_variant_get_child_value(events, index);
            int id;
            g_variant_get_child(event, 0, "i", &id);
            if (!tray_event(ui, menu, event)) g_variant_builder_add(&rejected, "i", id);
        }
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(ai)", &rejected));
        return;
    } else if (g_str_equal(method, "AboutToShow")) {
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(b)", FALSE));
        return;
    } else if (g_str_equal(method, "AboutToShowGroup")) {
        g_dbus_method_invocation_return_value(invocation, g_variant_new("(@ai@ai)",
            g_variant_new_array(G_VARIANT_TYPE_INT32, NULL, 0), g_variant_new_array(G_VARIANT_TYPE_INT32, NULL, 0)));
        return;
    }
    g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR, G_DBUS_ERROR_INVALID_ARGS,
                                          "Unknown menu item or property");
}

static GVariant *tray_property(GDBusConnection *bus, const char *sender, const char *path,
                               const char *interface, const char *name, GError **error, gpointer data) {
    (void)bus; (void)sender; (void)path; (void)error;
    AulaLinuxUI *ui = data;
    if (g_str_equal(interface, TRAY_MENU_INTERFACE)) {
        if (g_str_equal(name, "Version")) return g_variant_new_uint32(4);
        if (g_str_equal(name, "TextDirection")) return g_variant_new_string("ltr");
        if (g_str_equal(name, "Status")) return g_variant_new_string("normal");
        return NULL;
    }
    if (g_str_equal(name, "Category")) return g_variant_new_string("Hardware");
    if (g_str_equal(name, "Id")) return g_variant_new_string("vitalyart.aula-f75-max-driver");
    if (g_str_equal(name, "Title")) return g_variant_new_string("Aula F75 Max Driver");
    if (g_str_equal(name, "Status")) return g_variant_new_string("Active");
    if (g_str_equal(name, "WindowId")) return g_variant_new_uint32(0);
    if (g_str_equal(name, "IconName")) return g_variant_new_string(ui->tray->icon ? "" : "input-keyboard");
    if (g_str_equal(name, "IconPixmap"))
        return ui->tray->icon ? g_variant_ref(ui->tray->icon) : g_variant_new_array(G_VARIANT_TYPE("(iiay)"), NULL, 0);
    if (g_str_equal(name, "ItemIsMenu")) return g_variant_new_boolean(FALSE);
    if (g_str_equal(name, "Menu")) return g_variant_new_object_path(TRAY_MENU_PATH);
    return NULL;
}

static const GDBusInterfaceVTable tray_vtable = {.method_call = tray_method, .get_property = tray_property};

static gboolean tray_recover_window(gpointer data) {
    AulaLinuxUI *ui = data;
    ui->tray->recovery_timer = 0;
    if (!ui->closed && !ui->tray->available && !gtk_widget_get_visible(GTK_WIDGET(ui->window)))
        gtk_window_present(ui->window);
    return G_SOURCE_REMOVE;
}

static void tray_update_availability(AulaLinuxUI *ui, gboolean available) {
    LinuxTray *tray = ui->tray;
    if (available) {
        g_clear_handle_id(&tray->recovery_timer, g_source_remove);
    } else if (tray->available && !gtk_widget_get_visible(GTK_WIDGET(ui->window))) {
        tray->recovery_timer = g_timeout_add_seconds(3, tray_recover_window, ui);
    }
    tray->available = available;
}

typedef struct { GtkWindow *window; guint generation; } TrayRequest;

static TrayRequest *tray_request(AulaLinuxUI *ui) {
    TrayRequest *request = g_new(TrayRequest, 1);
    request->window = g_object_ref(ui->window);
    request->generation = ui->tray->generation;
    return request;
}

static AulaLinuxUI *tray_request_ui(TrayRequest *request) {
    AulaLinuxUI *ui = g_object_get_data(G_OBJECT(request->window), "aula-ui");
    return ui && !ui->closed && ui->tray && ui->tray->generation == request->generation ? ui : NULL;
}

static void tray_request_free(TrayRequest *request) {
    g_object_unref(request->window);
    g_free(request);
}

static void tray_host_reply(GObject *connection, GAsyncResult *result, gpointer data) {
    TrayRequest *request = data;
    g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(connection), result, NULL);
    AulaLinuxUI *ui = tray_request_ui(request);
    if (ui) {
        g_autoptr(GVariant) value = NULL;
        if (reply) g_variant_get(reply, "(v)", &value);
        tray_update_availability(ui, value && g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN)
                                      && g_variant_get_boolean(value));
    }
    tray_request_free(request);
}

static void tray_check_host(AulaLinuxUI *ui) {
    if (!ui->tray->registered) return;
    g_dbus_connection_call(ui->tray->bus, ui->tray->watcher_owner, TRAY_WATCHER_PATH,
        "org.freedesktop.DBus.Properties", "Get",
        g_variant_new("(ss)", TRAY_WATCHER, "IsStatusNotifierHostRegistered"), G_VARIANT_TYPE("(v)"),
        G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000, NULL, tray_host_reply, tray_request(ui));
}

static void tray_registered(GObject *connection, GAsyncResult *result, gpointer data) {
    TrayRequest *request = data;
    g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(connection), result, NULL);
    AulaLinuxUI *ui = tray_request_ui(request);
    if (ui && reply) {
        ui->tray->registered = TRUE;
        tray_check_host(ui);
    }
    tray_request_free(request);
}

static void tray_watcher_signal(GDBusConnection *bus, const char *sender, const char *path,
                                const char *interface, const char *signal, GVariant *value, gpointer data) {
    (void)bus; (void)sender; (void)path; (void)interface; (void)value;
    AulaLinuxUI *ui = data;
    if (!ui->closed && (g_str_equal(signal, "StatusNotifierHostRegistered") ||
        g_str_equal(signal, "StatusNotifierHostUnregistered") || g_str_equal(signal, "PropertiesChanged")))
        tray_check_host(ui);
}

static void tray_watcher_appeared(GDBusConnection *bus, const char *name, const char *owner, gpointer data) {
    (void)name;
    AulaLinuxUI *ui = data;
    if (ui->closed) return;
    LinuxTray *tray = ui->tray;
    tray->generation++;
    g_set_object(&tray->bus, bus);
    g_free(tray->watcher_owner);
    tray->watcher_owner = g_strdup(owner);
    g_autoptr(GDBusNodeInfo) node = g_dbus_node_info_new_for_xml(tray_xml, NULL);
    if (!node) return;
    if (!tray->item_id)
        tray->item_id = g_dbus_connection_register_object(bus, TRAY_ITEM_PATH, node->interfaces[0],
                                                          &tray_vtable, ui, NULL, NULL);
    if (!tray->menu_id)
        tray->menu_id = g_dbus_connection_register_object(bus, TRAY_MENU_PATH, node->interfaces[1],
                                                          &tray_vtable, ui, NULL, NULL);
    if (!tray->item_id || !tray->menu_id) return;
    tray->signals = g_dbus_connection_signal_subscribe(bus, owner, NULL, NULL, TRAY_WATCHER_PATH,
        NULL, G_DBUS_SIGNAL_FLAGS_NONE, tray_watcher_signal, ui, NULL);
    g_dbus_connection_call(bus, owner, TRAY_WATCHER_PATH, TRAY_WATCHER, "RegisterStatusNotifierItem",
        g_variant_new("(s)", TRAY_ITEM_PATH), G_VARIANT_TYPE_UNIT, G_DBUS_CALL_FLAGS_NO_AUTO_START,
        2000, NULL, tray_registered, tray_request(ui));
}

static void tray_watcher_vanished(GDBusConnection *bus, const char *name, gpointer data) {
    (void)bus; (void)name;
    AulaLinuxUI *ui = data;
    LinuxTray *tray = ui->tray;
    tray->generation++;
    tray->registered = FALSE;
    if (tray->signals) g_dbus_connection_signal_unsubscribe(tray->bus, tray->signals);
    if (tray->item_id) g_dbus_connection_unregister_object(tray->bus, tray->item_id);
    if (tray->menu_id) g_dbus_connection_unregister_object(tray->bus, tray->menu_id);
    tray->signals = tray->item_id = tray->menu_id = 0;
    g_clear_object(&tray->bus);
    if (!ui->closed) tray_update_availability(ui, FALSE);
}

static gboolean tray_bluetooth_name(const char *name) {
    char normalized[24];
    size_t count = 0;
    for (; *name; name++) {
        if (g_ascii_isspace(*name) || *name == '-' || *name == '_') continue;
        if (count >= sizeof(normalized) - 1) return FALSE;
        normalized[count++] = g_ascii_tolower(*name);
    }
    normalized[count] = '\0';
    return g_str_equal(normalized, "aulaf75max") || g_str_equal(normalized, "aulaf75max1")
        || g_str_equal(normalized, "aulaf75max2") || g_str_equal(normalized, "aulaf75max3");
}

static gboolean bluez_property_equals(GDBusProxy *proxy, const char *key, const char *expected) {
    g_autoptr(GVariant) value = g_dbus_proxy_get_cached_property(proxy, key);
    return value && g_ascii_strcasecmp(g_variant_get_string(value, NULL), expected) == 0;
}

static GDBusProxy *tray_find_battery_characteristic(GDBusObjectManager *manager, GList *objects,
                                                    const char *device_path) {
    for (GList *link = objects; link; link = link->next) {
        g_autoptr(GDBusInterface) interface = g_dbus_object_get_interface(link->data, "org.bluez.GattCharacteristic1");
        if (!interface || !bluez_property_equals(G_DBUS_PROXY(interface), "UUID",
            "00002a19-0000-1000-8000-00805f9b34fb")) continue;

        g_autoptr(GVariant) path = g_dbus_proxy_get_cached_property(G_DBUS_PROXY(interface), "Service");
        if (!path) continue;
        g_autoptr(GDBusInterface) service = g_dbus_object_manager_get_interface(
            manager, g_variant_get_string(path, NULL), "org.bluez.GattService1");
        if (service && bluez_property_equals(G_DBUS_PROXY(service), "Device", device_path) &&
            bluez_property_equals(G_DBUS_PROXY(service), "UUID", "0000180f-0000-1000-8000-00805f9b34fb"))
            return G_DBUS_PROXY(g_steal_pointer(&interface));
    }
    return NULL;
}

typedef struct {
    GtkWindow *window;
    guint generation;
    gboolean start_notify;
} BatteryRequest;

static void tray_store_bluetooth_level(AulaLinuxUI *ui, GVariant *level) {
    gsize count = 0;
    const guint8 *bytes = g_variant_get_fixed_array(level, &count, sizeof(guint8));
    if (count == 1 && bytes[0] <= 100) ui->tray->gatt_battery_percent = bytes[0];
}

static void tray_gatt_battery_read(GObject *proxy, GAsyncResult *result, gpointer data) {
    BatteryRequest *request = data;
    g_autoptr(GtkWindow) window = request->window;
    g_autoptr(GVariant) reply = g_dbus_proxy_call_finish(G_DBUS_PROXY(proxy), result, NULL);
    AulaLinuxUI *ui = g_object_get_data(G_OBJECT(window), "aula-ui");
    if (ui && !ui->closed && ui->tray && ui->tray->battery_generation == request->generation) {
        LinuxTray *tray = ui->tray;
        tray->battery_read_pending = FALSE;
        if (request->start_notify) {
            tray->battery_notifying = reply != NULL;
            tray->notify_failed = !reply;
            if (!reply) tray->next_battery_read = 0;
        } else if (!tray->received_level && reply && g_variant_is_of_type(reply, G_VARIANT_TYPE("(ay)"))) {
            g_autoptr(GVariant) level = g_variant_get_child_value(reply, 0);
            tray_store_bluetooth_level(ui, level);
        }
        ui->bluetooth_battery_percent = tray->bluez_battery_percent >= 0 ?
            tray->bluez_battery_percent : tray->gatt_battery_percent;
        update_status_widgets(ui);
    }
    g_free(request);
}

static void tray_read_bluetooth_battery(AulaLinuxUI *ui, gboolean force) {
    LinuxTray *tray = ui->tray;
    if (!tray || !ui->bluetooth_connected || !tray->battery_characteristic || tray->battery_read_pending ||
        tray->received_level || (!force && tray->bluez_battery_percent >= 0)) return;
    gint64 now = g_get_monotonic_time();
    if (!force && now < tray->next_battery_read) return;
    tray->next_battery_read = now + 30 * G_USEC_PER_SEC;
    tray->battery_read_pending = TRUE;
    BatteryRequest *request = g_new0(BatteryRequest, 1);
    request->window = g_object_ref(ui->window);
    request->generation = tray->battery_generation;
    g_autoptr(GVariant) flags = g_dbus_proxy_get_cached_property(tray->battery_characteristic, "Flags");
    gboolean readable = FALSE;
    if (flags) {
        GVariantIter iter;
        const char *flag;
        g_variant_iter_init(&iter, flags);
        while (g_variant_iter_next(&iter, "&s", &flag)) {
            if (g_str_equal(flag, "read")) readable = TRUE;
            if (g_str_equal(flag, "notify") || g_str_equal(flag, "indicate")) request->start_notify = TRUE;
        }
    }
    if (tray->battery_notifying || (tray->notify_failed && readable)) request->start_notify = FALSE;
    if (!request->start_notify && !readable) {
        tray->battery_read_pending = FALSE;
        g_object_unref(request->window);
        g_free(request);
        return;
    }
    if (request->start_notify) {
        g_dbus_proxy_call(tray->battery_characteristic, "StartNotify", NULL, G_DBUS_CALL_FLAGS_NO_AUTO_START,
                          5000, NULL, tray_gatt_battery_read, request);
    } else {
        GVariantBuilder options = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE_VARDICT);
        g_dbus_proxy_call(tray->battery_characteristic, "ReadValue", g_variant_new("(a{sv})", &options),
                          G_DBUS_CALL_FLAGS_NO_AUTO_START, 5000, NULL, tray_gatt_battery_read, request);
    }
}

static void tray_stop_battery_notifications(LinuxTray *tray) {
    if (tray->battery_characteristic && tray->battery_notifying)
        g_dbus_proxy_call(tray->battery_characteristic, "StopNotify", NULL, G_DBUS_CALL_FLAGS_NO_AUTO_START,
                          5000, NULL, NULL, NULL);
    tray->battery_notifying = FALSE;
}

static void tray_update_bluetooth(AulaLinuxUI *ui) {
    if (ui->closed) return;
    LinuxTray *tray = ui->tray;
    gboolean connected_now = FALSE;
    tray->bluez_battery_percent = -1;
    g_autoptr(GDBusProxy) characteristic = NULL;
    GList *devices = g_dbus_object_manager_get_objects(tray->bluez);
    for (GList *link = devices; link; link = link->next) {
        GDBusObject *object = link->data;
        g_autoptr(GDBusInterface) device = g_dbus_object_get_interface(object, "org.bluez.Device1");
        if (!device) continue;
        g_autoptr(GVariant) connected = g_dbus_proxy_get_cached_property(G_DBUS_PROXY(device), "Connected");
        g_autoptr(GVariant) name = g_dbus_proxy_get_cached_property(G_DBUS_PROXY(device), "Name");
        if (!name) name = g_dbus_proxy_get_cached_property(G_DBUS_PROXY(device), "Alias");
        if (!connected || !g_variant_get_boolean(connected) || !name ||
            !tray_bluetooth_name(g_variant_get_string(name, NULL))) continue;
        connected_now = TRUE;
        characteristic = tray_find_battery_characteristic(tray->bluez, devices, g_dbus_object_get_object_path(object));
        g_autoptr(GDBusInterface) battery = g_dbus_object_get_interface(object, "org.bluez.Battery1");
        g_autoptr(GVariant) percent = battery ? g_dbus_proxy_get_cached_property(G_DBUS_PROXY(battery), "Percentage") : NULL;
        if (percent && g_variant_get_byte(percent) <= 100) tray->bluez_battery_percent = g_variant_get_byte(percent);
        break;
    }
    g_list_free_full(devices, g_object_unref);
    if (tray->battery_characteristic != characteristic) {
        tray_stop_battery_notifications(tray);
        g_set_object(&tray->battery_characteristic, characteristic);
        tray->notify_failed = tray->received_level = FALSE;
        tray->battery_generation++;
        tray->battery_read_pending = FALSE;
        tray->next_battery_read = 0;
        tray->gatt_battery_percent = -1;
    }
    if (ui->bluetooth_connected != connected_now) {
        ui->bluetooth_connected = connected_now;
        ui->battery_percent = -1;
        publish_receiver_battery(ui, -1);
        ui->last_battery_query_usec = 0;
        if (connected_now && ui->reactive_cancel && ui->reactive_wireless) {
            ui->reactive_pending_command = 0;
            g_cancellable_cancel(ui->reactive_cancel);
        }
    }
    ui->bluetooth_battery_percent = tray->bluez_battery_percent >= 0 ?
        tray->bluez_battery_percent : tray->gatt_battery_percent;
    update_status_widgets(ui);
    tray_read_bluetooth_battery(ui, FALSE);
}

static void tray_bluez_object(GDBusObjectManager *manager, GDBusObject *object, gpointer data) {
    (void)manager; (void)object;
    tray_update_bluetooth(data);
}

static void tray_bluez_interface(GDBusObjectManager *manager, GDBusObject *object,
                                 GDBusInterface *interface, gpointer data) {
    (void)manager; (void)object; (void)interface;
    tray_update_bluetooth(data);
}

static void tray_bluez_properties(GDBusObjectManagerClient *manager, GDBusObjectProxy *object,
                                  GDBusProxy *interface, GVariant *changed, const char *const *invalidated,
                                  gpointer data) {
    (void)manager; (void)object; (void)invalidated;
    AulaLinuxUI *ui = data;
    if (ui->closed) return;
    if (interface == ui->tray->battery_characteristic) {
        g_autoptr(GVariant) level = g_variant_lookup_value(changed, "Value", G_VARIANT_TYPE("ay"));
        if (level && (ui->tray->battery_notifying || ui->tray->battery_read_pending)) {
            tray_store_bluetooth_level(ui, level);
            if (ui->tray->battery_notifying && !ui->tray->battery_read_pending && ui->tray->gatt_battery_percent >= 0)
                ui->tray->received_level = TRUE;
        }
    }
    tray_update_bluetooth(ui);
}

static void tray_bluez_ready(GObject *source, GAsyncResult *result, gpointer data) {
    (void)source;
    g_autoptr(GtkWindow) window = data;
    AulaLinuxUI *ui = g_object_get_data(G_OBJECT(window), "aula-ui");
    g_autoptr(GDBusObjectManager) manager = g_dbus_object_manager_client_new_for_bus_finish(result, NULL);
    if (!ui || ui->closed || !manager) return;
    ui->tray->bluez = g_steal_pointer(&manager);
    g_signal_connect(ui->tray->bluez, "object-added", G_CALLBACK(tray_bluez_object), ui);
    g_signal_connect(ui->tray->bluez, "object-removed", G_CALLBACK(tray_bluez_object), ui);
    g_signal_connect(ui->tray->bluez, "interface-added", G_CALLBACK(tray_bluez_interface), ui);
    g_signal_connect(ui->tray->bluez, "interface-removed", G_CALLBACK(tray_bluez_interface), ui);
    g_signal_connect(ui->tray->bluez, "interface-proxy-properties-changed", G_CALLBACK(tray_bluez_properties), ui);
    tray_update_bluetooth(ui);
}

static GVariant *tray_load_icon(void) {
    const char *name = "vitalyart.aula-f75-max-driver";
    GtkIconTheme *theme = gtk_icon_theme_get_for_display(gdk_display_get_default());
    if (!gtk_icon_theme_has_icon(theme, name)) return NULL;
    g_autoptr(GtkIconPaintable) paintable = gtk_icon_theme_lookup_icon(theme, name, NULL, 32, 1,
                                                                     GTK_TEXT_DIR_NONE, 0);
    GFile *file = gtk_icon_paintable_get_file(paintable);
    if (!file) return NULL;
    g_autofree char *path = g_file_get_path(file);
    if (!path) return NULL;
    g_autoptr(GdkPixbuf) pixels = gdk_pixbuf_new_from_file_at_scale(path, 32, 32, TRUE, NULL);
    if (!pixels) return NULL;
    int width = gdk_pixbuf_get_width(pixels), height = gdk_pixbuf_get_height(pixels);
    int channels = gdk_pixbuf_get_n_channels(pixels), stride = gdk_pixbuf_get_rowstride(pixels);
    const guchar *source = gdk_pixbuf_read_pixels(pixels);
    g_autofree guchar *argb = g_malloc_n(width * height, 4);
    guchar *destination = argb;
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            const guchar *pixel = source + y * stride + x * channels;
            *destination++ = channels == 4 ? pixel[3] : 255;
            *destination++ = pixel[0];
            *destination++ = pixel[1];
            *destination++ = pixel[2];
        }
    }
    GVariant *bytes = g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, argb, width * height * 4, 1);
    GVariantBuilder pixmaps = G_VARIANT_BUILDER_INIT(G_VARIANT_TYPE("a(iiay)"));
    g_variant_builder_add(&pixmaps, "(ii@ay)", width, height, bytes);
    return g_variant_ref_sink(g_variant_builder_end(&pixmaps));
}

static void tray_start(AulaLinuxUI *ui) {
    ui->tray = g_new0(LinuxTray, 1);
    ui->tray->icon = tray_load_icon();
    ui->tray->bluez_battery_percent = -1;
    ui->tray->gatt_battery_percent = -1;
    tray_refresh(ui);
    ui->tray->watch = g_bus_watch_name(G_BUS_TYPE_SESSION, TRAY_WATCHER, G_BUS_NAME_WATCHER_FLAGS_NONE,
                                      tray_watcher_appeared, tray_watcher_vanished, ui, NULL);
    g_dbus_object_manager_client_new_for_bus(G_BUS_TYPE_SYSTEM,
        G_DBUS_OBJECT_MANAGER_CLIENT_FLAGS_DO_NOT_AUTO_START, "org.bluez", "/",
        NULL, NULL, NULL, NULL, tray_bluez_ready, g_object_ref(ui->window));
}

static void tray_free(LinuxTray *tray) {
    if (!tray) return;
    g_clear_handle_id(&tray->recovery_timer, g_source_remove);
    g_bus_unwatch_name(tray->watch);
    if (tray->signals) g_dbus_connection_signal_unsubscribe(tray->bus, tray->signals);
    if (tray->item_id) g_dbus_connection_unregister_object(tray->bus, tray->item_id);
    if (tray->menu_id) g_dbus_connection_unregister_object(tray->bus, tray->menu_id);
    g_clear_object(&tray->bus);
    g_clear_object(&tray->bluez);
    tray_stop_battery_notifications(tray);
    g_clear_object(&tray->battery_characteristic);
    g_clear_pointer(&tray->menu, g_variant_unref);
    g_clear_pointer(&tray->icon, g_variant_unref);
    g_free(tray->watcher_owner);
    g_free(tray);
}
