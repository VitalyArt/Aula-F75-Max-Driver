// Keep the selection independent of the window, which is rebuilt on language changes.
static GSettings *theme_preferences;
static GSettings *desktop_preferences;
static char *theme_path;
static const char *theme_choice = "system";

static GSettings *settings_with_key(const char *id, const char *key) {
    GSettingsSchemaSource *source = g_settings_schema_source_get_default();
    if (!source) return NULL;
    g_autoptr(GSettingsSchema) schema = g_settings_schema_source_lookup(source, id, TRUE);
    return schema && g_settings_schema_has_key(schema, key) ? g_settings_new_full(schema, NULL, NULL) : NULL;
}

static void apply_theme(void) {
    GtkSettings *settings = gtk_settings_get_default();
    if (g_str_equal(theme_choice, "system")) {
        gtk_settings_reset_property(settings, "gtk-theme-name");
        gtk_settings_reset_property(settings, "gtk-application-prefer-dark-theme");
        g_autofree char *scheme = desktop_preferences
            ? g_settings_get_string(desktop_preferences, "color-scheme") : NULL;
        if (g_strcmp0(scheme, "prefer-dark") == 0)
            g_object_set(settings, "gtk-application-prefer-dark-theme", TRUE, NULL);
        return;
    }
    // A desktop theme may itself be dark and have no light variant.
    g_object_set(settings, "gtk-theme-name", "Adwaita",
                 "gtk-application-prefer-dark-theme", g_str_equal(theme_choice, "dark"), NULL);
}

static void desktop_scheme_changed(GSettings *settings, gchar *key, gpointer data) {
    if (g_str_equal(theme_choice, "system")) apply_theme();
}

static const char *normalized_theme(const char *value) {
    if (g_strcmp0(value, "dark") == 0) return "dark";
    if (g_strcmp0(value, "light") == 0) return "light";
    return "system";
}

static void init_theme(void) {
    if (theme_path) return;
    theme_path = g_build_filename(g_get_user_config_dir(), AULA_LINUX_LANGUAGE_DIRECTORY, "theme", NULL);
    theme_preferences = settings_with_key(AULA_LINUX_LANGUAGE_SCHEMA_ID, "theme");
    g_autofree char *stored = NULL;
    if (theme_preferences)
        stored = g_settings_get_string(theme_preferences, "theme");
    else
        g_file_get_contents(theme_path, &stored, NULL, NULL);
    theme_choice = normalized_theme(stored);

    desktop_preferences = settings_with_key("org.gnome.desktop.interface", "color-scheme");
    if (desktop_preferences)
        g_signal_connect(desktop_preferences, "changed::color-scheme", G_CALLBACK(desktop_scheme_changed), NULL);
    apply_theme();
}

static void on_theme_changed(GtkComboBox *combo, gpointer data) {
    theme_choice = normalized_theme(gtk_combo_box_get_active_id(combo));
    apply_theme();
    if (theme_preferences) {
        if (!g_settings_set_string(theme_preferences, "theme", theme_choice))
            g_warning("Cannot save theme preference");
        return;
    }
    g_autofree char *directory = g_path_get_dirname(theme_path);
    if (g_mkdir_with_parents(directory, 0700) || !g_file_set_contents(theme_path, theme_choice, -1, NULL))
        g_warning("Cannot save theme to %s", theme_path);
}

static GtkWidget *theme_selector(void) {
    GtkWidget *combo = gtk_combo_box_text_new();
    gtk_combo_box_text_append(GTK_COMBO_BOX_TEXT(combo), "system", localized("System default"));
    gtk_combo_box_text_append(GTK_COMBO_BOX_TEXT(combo), "light", localized("Light"));
    gtk_combo_box_text_append(GTK_COMBO_BOX_TEXT(combo), "dark", localized("Dark"));
    gtk_combo_box_set_active_id(GTK_COMBO_BOX(combo), theme_choice);
    g_signal_connect(combo, "changed", G_CALLBACK(on_theme_changed), NULL);
    return combo;
}
