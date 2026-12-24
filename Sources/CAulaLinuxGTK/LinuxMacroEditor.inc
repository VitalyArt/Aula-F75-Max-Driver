extern int aula_macro_name(int slot, char *name, int capacity);
extern int aula_macro_events(int slot, uint32_t *events, int capacity);
extern int aula_macro_save(int slot, const char *name, const uint32_t *events, int count);

typedef struct {
    AulaLinuxUI *ui;
    GtkWidget *dialog, *name, *record_button, *rows, *error;
    int slot, layer, key, count;
    gboolean recording, held[256];
    gint64 last_event;
    uint32_t events[337];
} MacroEditor;

static void refresh_macro_choices(AulaLinuxUI *ui) {
    GtkTreeModel *model = gtk_combo_box_get_model(GTK_COMBO_BOX(ui->keymap_action));
    ui->loading_keymap = TRUE;
    while (gtk_tree_model_iter_n_children(model, NULL) > ui->ordinary_actions)
        gtk_combo_box_text_remove(GTK_COMBO_BOX_TEXT(ui->keymap_action), ui->ordinary_actions);
    for (int slot = 0; slot < 100; slot++) {
        char name[256];
        if (!aula_macro_name(slot, name, sizeof(name))) break;
        append_keymap_choice(ui->keymap_action, slot + 256, name);
    }
    ui->loading_keymap = FALSE;
}

static unsigned macro_usage(guint code) {
    // GTK's XKB hardware keycodes are Linux evdev codes plus 8 on X11 and Wayland.
    static const uint8_t usage[] = {
        [1]=0x29,[2]=0x1e,[3]=0x1f,[4]=0x20,[5]=0x21,[6]=0x22,[7]=0x23,[8]=0x24,[9]=0x25,[10]=0x26,[11]=0x27,
        [12]=0x2d,[13]=0x2e,[14]=0x2a,[15]=0x2b,[16]=0x14,[17]=0x1a,[18]=0x08,[19]=0x15,[20]=0x17,[21]=0x1c,
        [22]=0x18,[23]=0x0c,[24]=0x12,[25]=0x13,[26]=0x2f,[27]=0x30,[28]=0x28,[29]=0xe0,[30]=0x04,[31]=0x16,
        [32]=0x07,[33]=0x09,[34]=0x0a,[35]=0x0b,[36]=0x0d,[37]=0x0e,[38]=0x0f,[39]=0x33,[40]=0x34,[41]=0x35,
        [42]=0xe1,[43]=0x31,[44]=0x1d,[45]=0x1b,[46]=0x06,[47]=0x19,[48]=0x05,[49]=0x11,[50]=0x10,[51]=0x36,
        [52]=0x37,[53]=0x38,[54]=0xe5,[56]=0xe2,[57]=0x2c,[58]=0x39,[59]=0x3a,[60]=0x3b,[61]=0x3c,[62]=0x3d,
        [63]=0x3e,[64]=0x3f,[65]=0x40,[66]=0x41,[67]=0x42,[68]=0x43,[87]=0x44,[88]=0x45,[97]=0xe4,[100]=0xe6,
        [102]=0x4a,[103]=0x52,[104]=0x4b,[105]=0x50,[106]=0x4f,[107]=0x4d,[108]=0x51,[109]=0x4e,[110]=0x49,
        [111]=0x4c,[125]=0xe3,[126]=0xe7
    };
    return code >= 8 && code - 8 < G_N_ELEMENTS(usage) ? usage[code - 8] : 0;
}

static void macro_delay(GtkSpinButton *spin, gpointer data) {
    MacroEditor *editor = data;
    int index = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(spin), "macro-index"));
    editor->events[index] = (editor->events[index] & 0xffff) |
        ((uint32_t)gtk_spin_button_get_value_as_int(spin) << 16);
}

static void macro_refresh(MacroEditor *editor) {
    while (gtk_widget_get_first_child(editor->rows))
        gtk_box_remove(GTK_BOX(editor->rows), gtk_widget_get_first_child(editor->rows));
    for (int index = 0; index < editor->count; index++) {
        uint32_t record = editor->events[index];
        GtkWidget *row = hbox_new(8);
        char label[64], key_name[32];
        snprintf(key_name, sizeof(key_name), "HID %02X", (unsigned)(record & 0xff));
        for (int key = 0; key < preview_key_count; key++) {
            char candidate[32];
            if (aula_keymap_key(key, candidate, sizeof(candidate)) == (int)(record & 0xff)) {
                g_strlcpy(key_name, candidate, sizeof(key_name));
                break;
            }
        }
        snprintf(label, sizeof(label), "%s · %s", key_name, L(record & 0x100 ? "Pressed" : "Released"));
        GtkWidget *title = gtk_label_new(label);
        gtk_widget_set_hexpand(title, TRUE);
        gtk_label_set_xalign(GTK_LABEL(title), 0);
        gtk_box_append(GTK_BOX(row), title);
        GtkWidget *delay = make_spin(10, 65535, record >> 16);
        g_object_set_data(G_OBJECT(delay), "macro-index", GINT_TO_POINTER(index));
        g_signal_connect(delay, "value-changed", G_CALLBACK(macro_delay), editor);
        gtk_box_append(GTK_BOX(row), delay);
        gtk_box_append(GTK_BOX(row), gtk_label_new(L("ms")));
        gtk_box_append(GTK_BOX(editor->rows), row);
    }
    gtk_button_set_label(GTK_BUTTON(editor->record_button), L(editor->recording ? "Stop Recording" : "Record"));
    gtk_widget_set_sensitive(editor->name, !editor->recording);
    gtk_widget_set_sensitive(editor->rows, !editor->recording);
    gtk_dialog_set_response_sensitive(GTK_DIALOG(editor->dialog), GTK_RESPONSE_ACCEPT, !editor->recording && editor->count > 0);
}

static void macro_stop(MacroEditor *editor) {
    if (!editor->recording) return;
    editor->recording = FALSE;
    for (unsigned usage = 0; usage < G_N_ELEMENTS(editor->held); usage++) {
        if (editor->held[usage]) editor->events[editor->count++] = usage | (10u << 16);
    }
    memset(editor->held, 0, sizeof(editor->held));
    macro_refresh(editor);
}

static void macro_event(MacroEditor *editor, guint code, gboolean pressed) {
    unsigned usage = macro_usage(code);
    if (!editor->recording || !usage || editor->held[usage] == pressed) return;
    int pending = 0;
    for (unsigned i = 0; i < G_N_ELEMENTS(editor->held); i++) pending += editor->held[i];
    if (pressed && editor->count + pending + 2 >= (int)G_N_ELEMENTS(editor->events)) {
        macro_stop(editor);
        return;
    }
    gint64 now = g_get_monotonic_time();
    uint32_t delay = editor->last_event ? CLAMP((now - editor->last_event) / 1000, 10, 65535) : 10;
    editor->events[editor->count++] = usage | (pressed ? 0x100 : 0) | (delay << 16);
    editor->held[usage] = pressed;
    editor->last_event = now;
}

static gboolean macro_pressed(GtkEventControllerKey *controller, guint value, guint code, GdkModifierType mods, gpointer data) {
    (void)controller; (void)value; (void)mods;
    MacroEditor *editor = data;
    if (!editor->recording) return FALSE;
    macro_event(editor, code, TRUE);
    return TRUE;
}

static void macro_released(GtkEventControllerKey *controller, guint value, guint code, GdkModifierType mods, gpointer data) {
    (void)controller; (void)value; (void)mods;
    macro_event(data, code, FALSE);
}

static void macro_window_active(GObject *window, GParamSpec *property, gpointer data) {
    (void)property;
    if (!gtk_window_is_active(GTK_WINDOW(window))) macro_stop(data);
}

static void macro_record(GtkButton *button, gpointer data) {
    MacroEditor *editor = data;
    if (editor->recording) { macro_stop(editor); return; }
    editor->count = 0;
    editor->last_event = 0;
    editor->recording = TRUE;
    gtk_label_set_text(GTK_LABEL(editor->error), "");
    macro_refresh(editor);
    gtk_widget_grab_focus(GTK_WIDGET(button));
}

static void macro_response(GtkDialog *dialog, int response, gpointer data) {
    MacroEditor *editor = data;
    if (response == GTK_RESPONSE_ACCEPT) {
        int slot = aula_macro_save(editor->slot, gtk_editable_get_text(GTK_EDITABLE(editor->name)), editor->events, editor->count);
        if (slot < 0) {
            gtk_label_set_text(GTK_LABEL(editor->error), L("Check the macro name and keyboard capacity."));
            return;
        }
        char error[256] = {0};
        if (!aula_keymap_edit(editor->layer, editor->key, slot + 256, error, sizeof(error))) {
            gtk_label_set_text(GTK_LABEL(editor->error), error);
            return;
        }
        refresh_macro_choices(editor->ui);
        refresh_keymap_selection(NULL, editor->ui);
    }
    gtk_window_destroy(GTK_WINDOW(dialog));
}

static void macro_editor_open(GtkButton *button, gpointer data) {
    AulaLinuxUI *ui = data;
    int key = keymap_choice(ui->keymap_key, -1);
    if (ui->busy || key < 0) return;
    MacroEditor *editor = g_new0(MacroEditor, 1);
    editor->ui = ui;
    editor->key = key;
    editor->layer = selected_index(ui->keymap_layer, 0);
    editor->slot = GTK_WIDGET(button) == ui->macro_edit ? keymap_choice(ui->keymap_action, 255) - 256 : -1;
    GtkWidget *dialog = gtk_dialog_new_with_buttons(L("Keyboard Macro"), ui->window,
        GTK_DIALOG_MODAL | GTK_DIALOG_DESTROY_WITH_PARENT, L("Cancel"), GTK_RESPONSE_CANCEL,
        L("Save and assign"), GTK_RESPONSE_ACCEPT, NULL);
    editor->dialog = dialog;
    g_object_set_data_full(G_OBJECT(dialog), "macro-editor", editor, g_free);
    gtk_window_set_default_size(GTK_WINDOW(dialog), 420, 320);
    GtkBox *content = GTK_BOX(gtk_dialog_get_content_area(GTK_DIALOG(dialog)));
    editor->name = gtk_entry_new();
    gtk_box_append(content, setting_row("Name", editor->name));
    char name[256];
    if (aula_macro_name(editor->slot, name, sizeof(name))) {
        gtk_editable_set_text(GTK_EDITABLE(editor->name), name);
        editor->count = aula_macro_events(editor->slot, editor->events, G_N_ELEMENTS(editor->events));
    }
    editor->record_button = make_button("Record", "media-record-symbolic");
    gtk_box_append(content, editor->record_button);
    gtk_box_append(content, label_new("Record using the physical keyboard.", "muted"));
    GtkWidget *scroll = gtk_scrolled_window_new();
    gtk_widget_set_vexpand(scroll, TRUE);
    editor->rows = vbox_new(6);
    gtk_scrolled_window_set_child(GTK_SCROLLED_WINDOW(scroll), editor->rows);
    gtk_box_append(content, scroll);
    editor->error = label_new("", "warning-box");
    gtk_box_append(content, editor->error);
    GtkEventController *controller = gtk_event_controller_key_new();
    gtk_event_controller_set_propagation_phase(controller, GTK_PHASE_CAPTURE);
    g_signal_connect(controller, "key-pressed", G_CALLBACK(macro_pressed), editor);
    g_signal_connect(controller, "key-released", G_CALLBACK(macro_released), editor);
    gtk_widget_add_controller(dialog, controller);
    g_signal_connect(dialog, "notify::is-active", G_CALLBACK(macro_window_active), editor);
    g_signal_connect(editor->record_button, "clicked", G_CALLBACK(macro_record), editor);
    g_signal_connect(dialog, "response", G_CALLBACK(macro_response), editor);
    macro_refresh(editor);
    gtk_window_present(GTK_WINDOW(dialog));
}
