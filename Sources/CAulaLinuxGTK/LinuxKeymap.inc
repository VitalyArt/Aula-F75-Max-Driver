extern int aula_keymap_key(int index, char *label, int capacity);
extern int aula_keymap_current(int layer, int index);
extern int aula_keymap_edit(int layer, int index, int action, char *error, int capacity);

static int keymap_choice(GtkWidget *combo, int missing) {
    const char *id = gtk_combo_box_get_active_id(GTK_COMBO_BOX(combo));
    return id ? atoi(id) : missing;
}

static void append_keymap_choice(GtkWidget *combo, int value, const char *name) {
    char id[16];
    snprintf(id, sizeof(id), "%d", value);
    gtk_combo_box_text_append(GTK_COMBO_BOX_TEXT(combo), id, name);
}

static void update_keymap_controls(AulaLinuxUI *ui) {
    if (!ui->keymap_apply) return;
    gboolean editable = !ui->busy;
    gtk_widget_set_sensitive(ui->keymap_stage, editable);
    gtk_widget_set_sensitive(ui->keymap_layer, editable);
    gtk_widget_set_sensitive(ui->keymap_key, editable);
    gtk_widget_set_sensitive(ui->keymap_action, editable);
    gtk_widget_set_sensitive(ui->keymap_restore, editable && keymap_choice(ui->keymap_action, -1) != 0);
    if (ui->macro_new) {
        gtk_widget_set_sensitive(ui->macro_new, editable);
        gtk_widget_set_visible(ui->macro_edit, keymap_choice(ui->keymap_action, -1) >= 256);
        gtk_widget_set_sensitive(ui->macro_edit, editable);
    }
    int layer = selected_index(ui->keymap_layer, 0);
    gboolean has_macros = FALSE;
    for (int key = 0; key < preview_key_count && !has_macros; key++)
        has_macros = aula_keymap_current(layer, key) >= 256;
    gtk_label_set_text(GTK_LABEL(ui->keymap_scope), L(has_macros ?
        "Applying replaces the selected layer and the keyboard’s macro library with your local profile." :
        "The editor shows your local profile. Applying writes the entire selected layer to the keyboard."));
    gtk_widget_set_sensitive(ui->keymap_apply, editable && can_configure_keyboard(ui));
    gtk_widget_set_visible(ui->keymap_note, !can_configure_keyboard(ui));
}

static void refresh_keymap_selection(GtkComboBox *combo, gpointer data) {
    (void)combo;
    AulaLinuxUI *ui = data;
    int layer = selected_index(ui->keymap_layer, 0);
    int index = keymap_choice(ui->keymap_key, -1);
    int action = aula_keymap_current(layer, index);
    char id[16];
    snprintf(id, sizeof(id), "%d", action);
    ui->loading_keymap = TRUE;
    if (!gtk_combo_box_set_active_id(GTK_COMBO_BOX(ui->keymap_action), id))
        gtk_combo_box_set_active(GTK_COMBO_BOX(ui->keymap_action), -1);
    ui->loading_keymap = FALSE;
    update_keymap_controls(ui);
    gtk_widget_queue_draw(ui->keymap_stage);
}

static void on_keymap_action(GtkComboBox *combo, gpointer data) {
    AulaLinuxUI *ui = data;
    const char *id = gtk_combo_box_get_active_id(combo);
    if (ui->loading_keymap || ui->busy || !id) return;
    int layer = selected_index(ui->keymap_layer, 0);
    int index = keymap_choice(ui->keymap_key, -1);
    char error[512] = {0};
    gtk_label_set_text(GTK_LABEL(ui->keymap_status), "");
    if (!aula_keymap_edit(layer, index, atoi(id), error, sizeof(error))) {
        char status[768];
        format_localized(status, sizeof(status), "Could not save the local keymap: %@", error);
        gtk_label_set_text(GTK_LABEL(ui->keymap_status), status);
        refresh_keymap_selection(NULL, ui);
    }
    update_keymap_controls(ui);
}

static void on_keymap_restore(GtkButton *button, gpointer data) {
    (void)button;
    AulaLinuxUI *ui = data;
    gtk_combo_box_set_active_id(GTK_COMBO_BOX(ui->keymap_action), "0");
}

static void on_keymap_preview_click(GtkGestureClick *gesture, int presses, double x, double y, gpointer data) {
    (void)gesture; (void)presses;
    AulaLinuxUI *ui = data;
    int width = gtk_widget_get_width(ui->keymap_stage), height = gtk_widget_get_height(ui->keymap_stage);
    double unit = fmin((width-32.)/17.1, (height-24.)/7.4);
    if (unit <= 0) return;
    cairo_matrix_t pose = keyboard_pose(ui, width, height);
    if (cairo_matrix_invert(&pose) != CAIRO_STATUS_SUCCESS) return;
    cairo_matrix_transform_point(&pose, &x, &y);
    x = (x - (width - unit*17.1)/2)/unit - .55;
    y = (y - (height - unit*7.4)/2)/unit - .5;
    for (int i = 0; i < preview_key_count; i++) {
        PreviewKey key = preview_keys[i];
        if (x < key.x || x >= key.x + key.w || y < key.y || y >= key.y + key.h) continue;
        char id[16];
        snprintf(id, sizeof(id), "%d", i);
        gtk_combo_box_set_active_id(GTK_COMBO_BOX(ui->keymap_key), id);
        break;
    }
}

static void keymap_confirmed(GObject *object, GAsyncResult *result, gpointer data) {
    AulaLinuxUI *ui = data;
    GError *error = NULL;
    int answer = gtk_alert_dialog_choose_finish(GTK_ALERT_DIALOG(object), result, &error);
    if (answer == 1 && !ui->closed && !ui->busy && can_configure_keyboard(ui)) {
        gtk_label_set_text(GTK_LABEL(ui->keymap_status), "");
        start_command(ui, 9);
    }
    g_clear_error(&error);
    g_object_unref(ui->window);
}

static void confirm_keymap(GtkButton *button, gpointer data) {
    (void)button;
    AulaLinuxUI *ui = data;
    char title[256];
    format_localized(title, sizeof(title), "Replace the %@ layer on the keyboard?",
        selected_index(ui->keymap_layer, 0) == 0 ? L("Base") : "Fn");
    GtkAlertDialog *dialog = gtk_alert_dialog_new("%s", title);
    int layer = selected_index(ui->keymap_layer, 0);
    gboolean has_macros = FALSE;
    for (int key = 0; key < preview_key_count; key++) has_macros |= aula_keymap_current(layer, key) >= 256;
    gtk_alert_dialog_set_detail(dialog, L(has_macros ?
        "Applying replaces the selected layer and the keyboard’s macro library with your local profile." :
        "Confirm that your keyboard matches the preview. Applying the local profile may overwrite assignments made in other apps."));
    const char *buttons[] = {L("Cancel"), L("Apply Layer"), NULL};
    gtk_alert_dialog_set_buttons(dialog, buttons);
    gtk_alert_dialog_set_cancel_button(dialog, 0);
    gtk_alert_dialog_set_modal(dialog, TRUE);
    g_object_ref(ui->window);
    gtk_alert_dialog_choose(dialog, ui->window, NULL, keymap_confirmed, ui);
    g_object_unref(dialog);
}

#include "LinuxMacroEditor.inc"

static void create_keymap(GtkWidget *page, AulaLinuxUI *ui) {
    ui->keymap_note = label_new("Connect one AULA F75 Max by USB-C or through its 2.4G receiver.", "warning-box");
    gtk_box_append(GTK_BOX(page), ui->keymap_note);
    GtkWidget *layout_row = hbox_new(12);
    GtkWidget *layout_name = label_new("Standard ANSI layout", "muted");
    gtk_widget_set_hexpand(layout_name, TRUE);
    gtk_box_append(GTK_BOX(layout_row),layout_name);
    gtk_box_append(GTK_BOX(page),layout_row);
    const char *layers[] = {"Base", "Fn"};
    ui->keymap_layer = make_combo(layers, G_N_ELEMENTS(layers), 0);
    GtkWidget *controls = vbox_new(12);
    add_class(controls, "panel");
    GtkWidget *layer_row = setting_row("Layer", ui->keymap_layer);
    gtk_widget_set_hexpand(layer_row,FALSE);
    gtk_box_append(GTK_BOX(layout_row),layer_row);

    ui->keymap_stage = keyboard_stage(ui, 3, 360);
    gtk_box_append(GTK_BOX(page), ui->keymap_stage);
    gtk_box_append(GTK_BOX(page), controls);
    GtkGesture *click = gtk_gesture_click_new();
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), GDK_BUTTON_PRIMARY);
    g_signal_connect(click, "released", G_CALLBACK(on_keymap_preview_click), ui);
    gtk_widget_add_controller(ui->keymap_stage, GTK_EVENT_CONTROLLER(click));

    ui->keymap_key = gtk_combo_box_text_new();
    ui->keymap_action = gtk_combo_box_text_new();
    append_keymap_choice(ui->keymap_action, 0, L("Factory action"));
    for (int index = 0; index < preview_key_count; index++) {
        char name[64];
        int usage = aula_keymap_key(index, name, sizeof(name));
        if (!usage) continue;
        append_keymap_choice(ui->keymap_key, index, name);
        append_keymap_choice(ui->keymap_action, usage, name);
    }
    for (int i = 0; i < 12; i++) {
        char name[8];
        snprintf(name, sizeof(name), "F%d", 13 + i);
        append_keymap_choice(ui->keymap_action, 0x68 + i, name);
    }
    append_keymap_choice(ui->keymap_action, 0xe4, "Right Ctrl");
    append_keymap_choice(ui->keymap_action, 0xe7, "Right Win");
    append_keymap_choice(ui->keymap_action, -0xcd, L("Play / Pause"));
    append_keymap_choice(ui->keymap_action, -0xb5, L("Next track"));
    append_keymap_choice(ui->keymap_action, -0xb6, L("Previous track"));
    append_keymap_choice(ui->keymap_action, -0xe2, L("Mute"));
    append_keymap_choice(ui->keymap_action, -0xe9, L("Volume up"));
    append_keymap_choice(ui->keymap_action, -0xea, L("Volume down"));
    ui->ordinary_actions = gtk_tree_model_iter_n_children(gtk_combo_box_get_model(GTK_COMBO_BOX(ui->keymap_action)), NULL);
    refresh_macro_choices(ui);
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->keymap_key), 0);
    GtkWidget *assignment = wrapping_flow(2, 12);
    gtk_flow_box_insert(GTK_FLOW_BOX(assignment),setting_row("Physical key",ui->keymap_key),-1);
    gtk_flow_box_insert(GTK_FLOW_BOX(assignment),setting_row("Assigned action",ui->keymap_action),-1);
    gtk_box_append(GTK_BOX(controls),assignment);

    GtkWidget *buttons = hbox_new(12);
    ui->macro_new = make_button("New Macro…", "list-add-symbolic");
    ui->macro_edit = make_button("Edit Macro…", "document-edit-symbolic");
    gtk_box_append(GTK_BOX(buttons), ui->macro_new);
    gtk_box_append(GTK_BOX(buttons), ui->macro_edit);
    g_signal_connect(ui->macro_new, "clicked", G_CALLBACK(macro_editor_open), ui);
    g_signal_connect(ui->macro_edit, "clicked", G_CALLBACK(macro_editor_open), ui);
    ui->keymap_restore = make_button("Restore Factory Action", "edit-undo-symbolic");
    ui->keymap_apply = make_button("Apply Layer…", "emblem-ok-symbolic");
    add_class(ui->keymap_apply, "suggested-action");
    gtk_box_append(GTK_BOX(controls), buttons);
    gtk_box_append(GTK_BOX(buttons), ui->keymap_restore);
    ui->keymap_bar = hbox_new(12);
    ui->keymap_scope = label_new("", "muted");
    gtk_widget_set_hexpand(ui->keymap_scope, TRUE);
    gtk_box_append(GTK_BOX(ui->keymap_bar), ui->keymap_scope);
    gtk_box_append(GTK_BOX(ui->keymap_bar), ui->keymap_apply);
    ui->keymap_status = label_new("", NULL);
    gtk_box_append(GTK_BOX(page), ui->keymap_status);

    g_signal_connect(ui->keymap_key, "changed", G_CALLBACK(refresh_keymap_selection), ui);
    g_signal_connect(ui->keymap_layer, "changed", G_CALLBACK(refresh_keymap_selection), ui);
    g_signal_connect(ui->keymap_action, "changed", G_CALLBACK(on_keymap_action), ui);
    g_signal_connect(ui->keymap_restore, "clicked", G_CALLBACK(on_keymap_restore), ui);
    g_signal_connect(ui->keymap_apply, "clicked", G_CALLBACK(confirm_keymap), ui);
    refresh_keymap_selection(NULL, ui);
}
