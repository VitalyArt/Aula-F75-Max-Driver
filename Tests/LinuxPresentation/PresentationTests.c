/* Integration test against real GTK widgets and Swift previews; HID is mocked.
 * Run with scripts/linux/linux-ui-test.sh. No keyboard commands reach hardware. */
#define AULA_BATTERY_SOCKET "/dev/null/aula-test.sock"
#include "../../Sources/CAulaLinuxGTK/AulaLinuxGTK.c"
#include <assert.h>

static void assert_battery_display(AulaLinuxUI *ui, int id, const char *expected) {
    assert(!strcmp(gtk_label_get_text(GTK_LABEL(ui->battery_value)), expected));
    g_autoptr(GVariant) item = tray_find_item(ui->tray->menu, id);
    assert(item);
    g_autoptr(GVariant) properties = g_variant_get_child_value(item, 1);
    const char *label = NULL;
    assert(g_variant_lookup(properties, "label", "&s", &label));
    const char *connection = id == TRAY_RECEIVER ? "2.4G" : "Bluetooth";
    g_autofree char *expected_label = g_strdup_printf("%s: %s", connection, expected);
    assert(!strcmp(label, expected_label));
}

static int mock_install_result=-2;
void aula_updates_install_finished(int success) { mock_install_result=success; }
void aula_updates_command(int action) { (void)action; }
static int mock_update_mode;
void aula_updates_read(int field,char *b,int n) {
    const char *value="";
    switch(field) {
        case 0: value="0.1.0+test"; break;
        case 1: value=mock_update_mode ? "alpha" : "stable"; break;
        case 2: value="0"; break;
        case 3: value=mock_update_mode==1 ? "Update available: v0.2.0-rc1 · Pre-release" : mock_update_mode==2 ? "Downloading update… 50%" : mock_update_mode==3 ? "Update installed. Restart the app." : "You’re up to date"; break;
        case 4: if(mock_update_mode) value="https://github.com/VitalyArt/Aula-F75-Max-Driver/releases/download/v0.2.0-rc1/app.deb"; break;
        case 5: if(mock_update_mode) value="https://github.com/VitalyArt/Aula-F75-Max-Driver/releases/tag/v0.2.0-rc1"; break;
        case 6: value="Last checked: Today, 12:00"; break;
        case 7: value=mock_update_mode ? "1" : "0"; break;
        case 8: case 13: value=mock_update_mode==2 ? "1" : "0"; break;
        case 9: value=mock_update_mode ? "Stable and preview releases, including beta and RC. May be unstable." : "Stable releases only."; break;
        case 11: value=mock_update_mode==3 ? "1" : "0"; break;
        case 14: value=mock_update_mode==2 ? "0.5" : "-1"; break;
    }
    g_strlcpy(b,value,n);
}

static int mock_wired, mock_dongle, mock_wireless_configuration, sent_rgb;
static int mock_keymap, written_keymap_layer = -1;
static gboolean fail_keymap;
static gboolean fail_rgb;
static int mock_battery_percent = 80, battery_queries;
static const unsigned char *expected_upload;
static int expected_length;
void aula_linux_refresh(char *b,int n) { g_strlcpy(b,"Mock HID endpoints",n); }
void aula_linux_query_battery(char *b,int n,int *percent) {
    battery_queries++;
    *percent = mock_battery_percent;
    g_snprintf(b, n, "Battery: %d%%.", *percent);
}
void aula_linux_sync_time(char *b,int n) { g_strlcpy(b,"Clock synced",n); }
guint64 aula_linux_reset_target(void) { return 1; }
void aula_linux_factory_reset(guint64 target, char *b,int n) { g_strlcpy(b,"Reset",n); }
void aula_linux_upload_display(char *b,int n,const unsigned char *bytes,int length,int slot,void *context) {
    assert(slot==1); assert(length==expected_length); assert(!memcmp(bytes,expected_upload,length));
    aula_linux_report_upload_progress(context,1,2); g_usleep(20000); aula_linux_report_upload_progress(context,2,2);
    g_strlcpy(b,"Uploaded",n);
}
void aula_linux_endpoint_counts(int *w,int *d,int *k,int *raw) {
    *w=mock_wired; *d=mock_dongle; *k=mock_keymap; *raw=mock_wireless_configuration;
}
int aula_linux_led_index(int key) { return key > 0 ? key : -1; }
void aula_linux_apply_per_key(char *out,int capacity,const uint32_t *colors,int count,int brightness) {
    (void)colors; (void)count; (void)brightness; snprintf(out,capacity,"Per-key lighting sent.");
}
void *aula_linux_create_music_buffer(void) { return NULL; }
void aula_linux_append_music(void *buffer,const float *samples,int frames) {
    (void)buffer; (void)samples; (void)frames;
}
void aula_linux_release_music_buffer(void *buffer) { (void)buffer; }
void aula_linux_run_reactive(char *out,int capacity,int mode,int brightness,int speed,int direction,
    int colorful,int color,void *pcm,int brightness_limit,int wireless,int music_effect,void *context,int (*sample)(void *,double *),
    void (*report_signal)(void *,int)) {
    (void)pcm; (void)brightness_limit; (void)wireless; (void)music_effect; (void)report_signal;
    (void)mode; (void)brightness; (void)speed; (void)direction; (void)colorful; (void)color;
    double load;
    while (sample(context, &load) == 1) {}
    snprintf(out,capacity,"Reactive lighting stopped.");
}
void aula_linux_apply_keymap(char *b,int n,int layer) {
    written_keymap_layer = layer;
    g_strlcpy(b, fail_keymap ? "Error: simulated disconnect" : "Keymap sent", n);
}
void aula_linux_apply_rgb(char *b,int n,int m,int br,int s,int d,int c,int color) {
    (void)m;(void)br;(void)s;(void)d;(void)c;(void)color; sent_rgb++;
    g_strlcpy(b,fail_rgb ? "Error: simulated disconnect" : "Applied",n);
}
void aula_linux_apply_performance(char *b,int n,int l,int s) { (void)l;(void)s;g_strlcpy(b,"Applied",n); }
void aula_linux_restore_command(char *b,int n,int l,int s) { (void)l;(void)s;g_strlcpy(b,"Restored",n); }
void aula_linux_set_game_mode(char *b,int n,int e,int l,int s) { (void)e;(void)l;(void)s;g_strlcpy(b,"Game",n); }
void aula_linux_configure_language(const char *code,char *b,int n) { g_strlcpy(b,code,n); }
void aula_linux_current_language_code(char *b,int n) { g_strlcpy(b,"en",n); }
void aula_linux_localized_string(const char *key,char *b,int n) { g_strlcpy(b,key,n); }

static void pump(int milliseconds) {
    gint64 until=g_get_monotonic_time()+milliseconds*1000;
    do { while(g_main_context_iteration(NULL,FALSE)); g_usleep(1000); } while(g_get_monotonic_time()<until);
}
static void wait_command(AulaLinuxUI *ui) {
    gint64 deadline=g_get_monotonic_time()+5*G_USEC_PER_SEC;
    while(ui->busy && g_get_monotonic_time()<deadline) pump(10);
    assert(!ui->busy);
}
typedef struct {
    char *label;
    guint updates;
    gboolean saw_disabled, saw_enabled_reset;
    gboolean completed;
    GVariant *reply;
} TrayBatteryClient;

static void tray_client_reply(GObject *source, GAsyncResult *result, gpointer data) {
    TrayBatteryClient *client = data;
    g_autoptr(GError) error = NULL;
    client->reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
    assert(!error && client->reply);
    client->completed = TRUE;
}

static void tray_client_properties(GDBusConnection *bus, const char *sender, const char *path,
                                   const char *interface, const char *signal, GVariant *parameters, gpointer data) {
    (void)bus; (void)sender; (void)path; (void)interface; (void)signal;
    TrayBatteryClient *client = data;
    assert(g_variant_is_of_type(parameters, G_VARIANT_TYPE("(a(ia{sv})a(ias))")));
    g_autoptr(GVariant) updates = g_variant_get_child_value(parameters, 0);
    for (gsize index = 0; index < g_variant_n_children(updates); index++) {
        g_autoptr(GVariant) item = g_variant_get_child_value(updates, index);
        int id;
        g_variant_get_child(item, 0, "i", &id);
        g_autoptr(GVariant) properties = g_variant_get_child_value(item, 1);
        gboolean enabled;
        if (id == TRAY_BRIGHTNESS && g_variant_lookup(properties, "enabled", "b", &enabled) && !enabled)
            client->saw_disabled = TRUE;
        const char *label = NULL;
        if (id == TRAY_RECEIVER && g_variant_lookup(properties, "label", "&s", &label)) {
            g_free(client->label);
            client->label = g_strdup(label);
            client->updates++;
        }
    }
    g_autoptr(GVariant) removed = g_variant_get_child_value(parameters, 1);
    for (gsize index = 0; index < g_variant_n_children(removed); index++) {
        g_autoptr(GVariant) item = g_variant_get_child_value(removed, index);
        int id;
        g_variant_get_child(item, 0, "i", &id);
        g_autoptr(GVariant) names = g_variant_get_child_value(item, 1);
        if (id != TRAY_BRIGHTNESS) continue;
        GVariantIter iter;
        const char *name;
        g_variant_iter_init(&iter, names);
        while (g_variant_iter_next(&iter, "&s", &name))
            if (!strcmp(name, "enabled")) client->saw_enabled_reset = TRUE;
    }
}

static void test_battery_tray_updates(AulaLinuxUI *ui) {
    // A real panel caches GetLayout and updates labels from ItemsPropertiesUpdated.
    // Use a private session bus (provided by linux-ui-test.sh), never the user's panel.
    assert(!ui->tray->bus && !ui->tray->menu_id);
    g_autoptr(GError) error = NULL;
    g_autoptr(GDBusConnection) server = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
    assert(server && !error);
    g_autoptr(GDBusConnection) remote = g_dbus_connection_new_for_address_sync(
        g_getenv("DBUS_SESSION_BUS_ADDRESS"),
        G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION,
        NULL, NULL, &error);
    assert(remote && !error);
    g_set_object(&ui->tray->bus, server);
    g_autoptr(GDBusNodeInfo) node = g_dbus_node_info_new_for_xml(tray_xml, &error);
    assert(node && !error);
    ui->tray->menu_id = g_dbus_connection_register_object(server, TRAY_MENU_PATH, node->interfaces[1],
                                                         &tray_vtable, ui, NULL, &error);
    assert(ui->tray->menu_id && !error);
    mock_dongle = mock_wireless_configuration = 1;
    refresh_status(ui);
    assert_battery_display(ui, TRAY_RECEIVER, "Unknown");

    TrayBatteryClient client = {0};
    const char *destination = g_dbus_connection_get_unique_name(server);
    guint subscription = g_dbus_connection_signal_subscribe(remote, destination, TRAY_MENU_INTERFACE,
        "ItemsPropertiesUpdated", TRAY_MENU_PATH, NULL, G_DBUS_SIGNAL_FLAGS_NONE, tray_client_properties, &client, NULL);
    const char *properties[] = {"label", NULL};
    g_dbus_connection_call(remote, destination, TRAY_MENU_PATH, TRAY_MENU_INTERFACE, "GetLayout",
        g_variant_new("(ii^as)", 0, -1, properties), G_VARIANT_TYPE("(u(ia{sv}av))"),
        G_DBUS_CALL_FLAGS_NONE, 2000, NULL, tray_client_reply, &client);
    gint64 deadline = g_get_monotonic_time() + 3 * G_USEC_PER_SEC;
    while (!client.completed && g_get_monotonic_time() < deadline) pump(10);
    assert(client.completed);
    g_autoptr(GVariant) layout = g_variant_get_child_value(client.reply, 1);
    g_autoptr(GVariant) battery = tray_find_item(layout, TRAY_RECEIVER);
    assert(battery);
    g_autoptr(GVariant) battery_properties = g_variant_get_child_value(battery, 1);
    assert(g_variant_lookup(battery_properties, "label", "s", &client.label));
    assert(!strcmp(client.label, "2.4G: Unknown"));

    int queries_before = battery_queries;
    assert(query_battery(ui, TRUE));
    wait_command(ui);
    assert(battery_queries == queries_before + 1);
    assert_battery_display(ui, TRAY_RECEIVER, "80%");
    deadline = g_get_monotonic_time() + 2 * G_USEC_PER_SEC;
    while (!client.updates && g_get_monotonic_time() < deadline) pump(10);
    assert(client.updates == 1 && !strcmp(client.label, "2.4G: 80%"));
    assert(client.saw_disabled && client.saw_enabled_reset);
    tray_refresh(ui);
    pump(50);
    assert(client.updates == 1);
    // Subsequent responses use the same request/result path, including no reading.
    const int readings[] = {42, 0, -1};
    const char *values[] = {"42%", "0%", "Unknown"};
    for (guint index = 0; index < G_N_ELEMENTS(readings); index++) {
        mock_battery_percent = readings[index];
        assert(query_battery(ui, FALSE));
        wait_command(ui);
        assert_battery_display(ui, TRAY_RECEIVER, values[index]);
        deadline = g_get_monotonic_time() + 2 * G_USEC_PER_SEC;
        while (client.updates < index + 2 && g_get_monotonic_time() < deadline) pump(10);
        g_autofree char *expected = g_strdup_printf("2.4G: %s", values[index]);
        assert(client.updates == index + 2 && !strcmp(client.label, expected));
        assert(battery_queries == queries_before + (int)index + 2);
    }
    mock_battery_percent = 80;

    g_dbus_connection_signal_unsubscribe(remote, subscription);
    g_dbus_connection_unregister_object(server, ui->tray->menu_id);
    ui->tray->menu_id = 0;
    g_clear_object(&ui->tray->bus);
    g_variant_unref(client.reply);
    g_free(client.label);
    mock_dongle = mock_wireless_configuration = 0;
    refresh_status(ui);
}

static void wait_preview(AulaLinuxUI *ui) {
    gint64 deadline=g_get_monotonic_time()+5*G_USEC_PER_SEC;
    while(!ui->display_bytes && g_get_monotonic_time()<deadline) pump(10);
    assert(ui->display_bytes && ui->display_frames->len);
}
static void choose_page(AulaLinuxUI *ui,int index) {
    const char *names[] = {"home", "lighting", "screen", "performance", "settings", "diagnostics", "log", "guide"};
    navigate(ui->navigation, names[index]);
    assert(!strcmp(gtk_stack_get_visible_child_name(ui->stack), names[index]));
}
static void record_animation(AulaLinuxUI *ui,const char *name) {
    (void)ui;
    char *path=g_build_filename(g_getenv("AULA_TEST_OUTPUT"),name,NULL);
    GError *error=NULL;
    GSubprocess *record=g_subprocess_new(G_SUBPROCESS_FLAGS_STDOUT_SILENCE|G_SUBPROCESS_FLAGS_STDERR_SILENCE,&error,
        "ffmpeg","-loglevel","error","-f","x11grab","-video_size","1100x840","-framerate","20","-i",g_getenv("DISPLAY"),"-t","2","-y",path,NULL);
    assert(record); pump(2300); assert(g_subprocess_wait_check(record,NULL,&error));
    g_object_unref(record);g_free(path);
}
static void screenshot(AulaLinuxUI *ui,const char *name) {
    pump(250);
    GtkWidget *widget=GTK_WIDGET(ui->window);
    GdkPaintable *paintable=gtk_widget_paintable_new(widget);
    gtk_widget_queue_draw(widget); pump(100);
    GtkSnapshot *snapshot=gtk_snapshot_new();
    int width=gtk_widget_get_width(widget),height=gtk_widget_get_height(widget);
    gdk_paintable_snapshot(paintable,GDK_SNAPSHOT(snapshot),width,height);
    GskRenderNode *node=gtk_snapshot_free_to_node(snapshot); assert(node);
    GskRenderer *renderer=gtk_native_get_renderer(GTK_NATIVE(widget));
    GdkTexture *texture=gsk_renderer_render_texture(renderer,node,NULL);
    char *path=g_build_filename(g_getenv("AULA_TEST_OUTPUT"),name,NULL);
    assert(gdk_texture_save_to_png(texture,path));
    g_free(path);g_object_unref(texture);gsk_render_node_unref(node);g_object_unref(paintable);
}
int main(int argc,char **argv) {
    // PackageKit completion must distinguish success, failure and an earlier ErrorCode.
    AulaPackageInstall *install=g_new0(AulaPackageInstall,1); install->refs=1;
    GVariant *finished=g_variant_ref_sink(g_variant_new("(uu)",1,0));
    package_signal(NULL,NULL,NULL,NULL,"Finished",finished,install);
    assert(mock_install_result==1 && install->finished); package_unref(install);
    install=g_new0(AulaPackageInstall,1); install->refs=1; install->failed=TRUE;
    package_signal(NULL,NULL,NULL,NULL,"Finished",finished,install);
    assert(mock_install_result==0 && install->finished); package_unref(install); g_variant_unref(finished);

    assert(argc==3); gtk_init();
    GtkApplication *app=gtk_application_new("test.aula.preview",G_APPLICATION_NON_UNIQUE);
    GError *error=NULL; assert(g_application_register(G_APPLICATION(app),NULL,&error));
    activate(app,NULL); GtkWindow *window=gtk_application_get_active_window(app); assert(window);
    AulaLinuxUI *ui=g_object_get_data(G_OBJECT(window),"aula-ui");
    pump(150); assert(preview_key_count==80); assert(ui->profile_count==3);
    if(g_strcmp0(g_getenv("AULA_TEST_WEBGL"),"1")==0) {
        assert(ui->keyboard_web);
        GtkWidget *web=ui->keyboard_web;
        SceneRenderer *renderer=renderer_for(web);
        assert(gtk_widget_get_parent(web)==ui->home_stage);
        KeyboardStage *home=g_object_get_data(G_OBJECT(ui->home_stage),"scene");
        assert(!home->frame);
        choose_page(ui,1);
        gint64 deadline=g_get_monotonic_time()+32*G_USEC_PER_SEC;
        while(renderer->state<SCENE_VISIBLE && g_get_monotonic_time()<deadline) pump(20);

        assert(renderer->state==SCENE_VISIBLE);
        pump(350);
        assert(gtk_widget_get_parent(web)==ui->lighting_stage);
        assert(gtk_widget_get_opacity(web)==1);
        screenshot(ui,"web-lighting.png");
        gint64 first_fade=renderer->fade_start;
        gtk_stack_set_visible_child_name(GTK_STACK(ui->lighting_tabs),"per-key"); pump(300);
        assert(gtk_widget_get_parent(web)==ui->per_key_stage);
        gtk_stack_set_visible_child_name(GTK_STACK(ui->lighting_tabs),"effects"); pump(300);
        assert(gtk_widget_get_parent(web)==ui->lighting_stage);
        choose_page(ui,2); pump(350);
        assert(gtk_widget_get_parent(web)==ui->screen_stage);
        choose_page(ui,0); pump(350);
        assert(gtk_widget_get_parent(web)==ui->home_stage);
        assert(!home->frame && gtk_widget_get_opacity(web)==1);
        assert(renderer->fade_start==first_fade);
        screenshot(ui,"web-home.png");
        scene_failed(web);
        pump(150);
        assert(home->frame);
    }
    GtkComboBox *theme = GTK_COMBO_BOX(ui->theme_combo);
    assert(g_str_equal(gtk_combo_box_get_active_id(theme), "system"));
    for (int dark = 1; dark >= 0; --dark) {
        const char *choice = dark ? "dark" : "light";
        assert(gtk_combo_box_set_active_id(theme, choice));
        gboolean applied = FALSE;
        g_object_get(gtk_settings_get_default(), "gtk-application-prefer-dark-theme", &applied, NULL);
        assert(applied == dark);
        g_autofree char *saved = NULL;
        if (theme_preferences) saved = g_settings_get_string(theme_preferences, "theme");
        else assert(g_file_get_contents(theme_path, &saved, NULL, NULL));
        assert(g_str_equal(saved, choice));
    }
    assert(gtk_combo_box_set_active_id(theme, "system"));
    test_battery_tray_updates(ui);
    KeyboardStage *stage=g_object_get_data(G_OBJECT(ui->home_stage),"scene");
    for(int n=0;n<12;n++) {
        stage->dirty=TRUE;
        stage->pitch=n==0?.38:n%2?.65:0;
        stage->yaw=n==0?0:(n%3-1)*.65;
        stage->zoom=n<6?1:n<9?.75:2;
        assert(stage_geometry(stage,850,370));
        for(int i=0;i<preview_key_count;i++) {
            FPoint a=stage->scene.anchors[i];
            if(n>=9 && (a.x<1 || a.x>849 || a.y<1 || a.y>369)) continue;
            assert(stage_hit(ui->home_stage,a.x,a.y)==i);
        }
        stage->dragged=TRUE;
        assert(stage_hit(ui->home_stage,425,185)==-1);
        stage->dragged=FALSE;
    }
    stage->pitch=.38; stage->yaw=0; stage->zoom=1; stage->dirty=TRUE;
    gtk_widget_queue_draw(ui->home_stage);
    GtkWidget *screen_note=g_object_get_data(G_OBJECT(ui->wired_detail),"requirement-note");
    GtkWidget *effects_note=g_object_get_data(G_OBJECT(ui->dongle_detail),"effects-note");
    GtkWidget *lighting_notes[]={effects_note,ui->per_key_note,ui->reactive_note};
    assert(gtk_widget_get_visible(screen_note) && gtk_widget_get_prev_sibling(screen_note)==NULL);
    for (size_t i=0;i<G_N_ELEMENTS(lighting_notes);i++) {
        assert(gtk_widget_get_visible(lighting_notes[i]));
        assert(gtk_widget_get_prev_sibling(lighting_notes[i])==NULL);
    }
    assert(!gtk_widget_get_sensitive(ui->keymap_apply));
    page_shortcuts(NULL,GDK_KEY_9,0,GDK_CONTROL_MASK,ui->navigation);
    assert(!strcmp(gtk_stack_get_visible_child_name(ui->stack),"keymap"));
    assert(gtk_widget_get_visible(ui->keymap_bar) && !gtk_widget_get_visible(ui->effects_bar));
    assert(gtk_widget_get_visible(ui->keymap_note));
    assert(gtk_widget_get_prev_sibling(ui->keymap_note)==NULL);
    int key_index = keymap_choice(ui->keymap_key, -1);
    assert(gtk_combo_box_set_active_id(GTK_COMBO_BOX(ui->keymap_action),"104"));
    assert(aula_keymap_current(0,key_index)==104);
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->keymap_layer),1);
    assert(keymap_choice(ui->keymap_action,-1)==0);
    assert(gtk_combo_box_set_active_id(GTK_COMBO_BOX(ui->keymap_action),"-205"));
    assert(aula_keymap_current(1,key_index)==-205);
    mock_keymap=2; refresh_status(ui); assert(!gtk_widget_get_sensitive(ui->keymap_apply));
    mock_keymap=1; refresh_status(ui); assert(gtk_widget_get_sensitive(ui->keymap_apply));
    assert(!gtk_widget_get_visible(ui->keymap_note));
    fail_keymap=TRUE; start_command(ui,9); wait_command(ui);
    assert(written_keymap_layer==1 && aula_keymap_current(1,key_index)==-205);
    assert(strstr(gtk_label_get_text(GTK_LABEL(ui->keymap_status)),"unverified"));
    fail_keymap=FALSE; start_command(ui,9); wait_command(ui);
    assert(!strcmp(gtk_label_get_text(GTK_LABEL(ui->keymap_status)),"Keymap sent"));
    screenshot(ui,"keymap.png");
    on_keymap_restore(NULL,ui);
    assert(aula_keymap_current(1,key_index)==0 && aula_keymap_current(0,key_index)==104);
    uint32_t settings[]={0x04u|0x100u|(10u<<16),0x04u|(500u<<16)};
    assert(aula_macro_save(-1,"Test macro",settings,2)==0);
    refresh_macro_choices(ui);
    assert(gtk_combo_box_set_active_id(GTK_COMBO_BOX(ui->keymap_action),"256"));
    assert(aula_keymap_current(1,key_index)==256);
    uint32_t stored[2]={0};
    assert(aula_macro_events(0,stored,2)==2 && !memcmp(settings,stored,sizeof(stored)));
    on_keymap_restore(NULL,ui);
    assert(aula_keymap_current(1,key_index)==0);
    assert(gtk_widget_get_sensitive(ui->per_key_apply));
    ui->key_selected[1]=TRUE;
    set_per_key(NULL,ui);
    assert(ui->key_colors[1]==0x00ff00);
    ui->key_colors[1]=0;
    load_per_key(ui);
    assert(ui->key_colors[1]==0x00ff00);
    start_command(ui,10); wait_command(ui);
    assert(ui->per_key_brightness>0);
    assert(gtk_widget_get_visible(ui->music_effect_row));
    assert(gtk_widget_get_visible(ui->music_preview));
    assert(gtk_combo_box_get_active(GTK_COMBO_BOX(ui->music_effect))==0);
    assert(gtk_tree_model_iter_n_children(gtk_combo_box_get_model(GTK_COMBO_BOX(ui->music_effect)),NULL)==6);
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->music_effect),4);
    assert(gtk_widget_get_visible(ui->music_brightness_row));
    GtkWidget *music_brightness=gtk_widget_get_last_child(ui->music_brightness_row);
    assert(gtk_spin_button_get_adjustment(GTK_SPIN_BUTTON(music_brightness))==
        gtk_spin_button_get_adjustment(GTK_SPIN_BUTTON(ui->rgb_brightness)));
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->reactive_source),1);
    assert(!gtk_widget_get_visible(ui->music_effect_row));
    assert(!gtk_widget_get_visible(ui->music_preview));
    assert(!gtk_widget_get_visible(ui->music_brightness_row));
    toggle_reactive(NULL,ui);
    assert(ui->reactive_cancel);
    gtk_window_close(ui->window);
    assert(!gtk_widget_get_visible(GTK_WIDGET(ui->window)) && ui->reactive_cancel);
    activate(app,NULL);
    assert(gtk_widget_get_visible(GTK_WIDGET(ui->window)));
    toggle_reactive(NULL,ui);
    for(int i=0;ui->reactive_cancel && i<300;i++) pump(10);
    assert(!ui->reactive_cancel);

    assert(gtk_widget_get_sensitive(ui->apply_rgb_button));
    assert(!gtk_widget_get_visible(effects_note));
    GtkFlowBoxChild *tile=gtk_flow_box_get_child_at_index(GTK_FLOW_BOX(ui->effect_flow),19);
    g_signal_emit_by_name(gtk_flow_box_child_get_child(GTK_FLOW_BOX_CHILD(tile)),"clicked");
    assert(current_lighting(ui).mode==19 && sent_rgb==0);
    assert(tray_current_lighting(ui).mode != 19);
    select_profile(ui,0);
    assert(!ui->busy && sent_rgb==0 && current_lighting(ui).brightness==4);
    apply_quick_profile(ui,0); wait_command(ui);
    assert(sent_rgb==1 && current_lighting(ui).brightness==4);
    ui->has_applied=FALSE;
    mock_keymap=0; mock_dongle=1; refresh_status(ui);
    int pair[2];
    assert(socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0, pair) == 0);
    ui->battery_socket = pair[0];
    assert(query_battery(ui, TRUE));
    wait_command(ui);
    uint8_t level;
    assert(read(pair[1], &level, 1) == 1 && level == 80);
    mock_dongle=0; refresh_status(ui);
    assert(read(pair[1], &level, 1) == 0 && ui->battery_socket == -1);
    close(pair[1]);
    mock_dongle=1; refresh_status(ui);
    assert(query_battery(ui, TRUE));
    wait_command(ui);
    assert(ui->battery_percent == 80 && ui->battery_socket == -1);
    assert_battery_display(ui, TRAY_RECEIVER, "80%");
    ui->battery_percent = 42;
    update_status_widgets(ui);
    assert_battery_display(ui, TRAY_RECEIVER, "42%");
    ui->battery_percent = -1;
    update_status_widgets(ui);
    assert_battery_display(ui, TRAY_RECEIVER, "Unknown");
    ui->battery_percent = 80;
    update_status_widgets(ui);
    assert(gtk_widget_get_visible(effects_note));
    assert(!gtk_widget_get_sensitive(ui->apply_rgb_button));
    assert(gtk_widget_get_visible(ui->per_key_note));
    assert(!gtk_widget_get_sensitive(ui->keymap_apply));
    assert(gtk_widget_get_visible(ui->keymap_note));
    mock_wireless_configuration=1; refresh_status(ui);
    assert(!gtk_widget_get_visible(effects_note));
    assert(gtk_widget_get_sensitive(ui->apply_rgb_button));
    assert(!gtk_widget_get_visible(ui->per_key_note));
    assert(!gtk_widget_get_visible(ui->reactive_note));
    assert(gtk_widget_get_sensitive(ui->keymap_apply));
    assert(!gtk_widget_get_visible(ui->keymap_note));
    ui->bluetooth_connected=TRUE;
    ui->bluetooth_battery_percent=73;
    update_status_widgets(ui);
    assert(!receiver_connected(ui) && !can_configure_keyboard(ui));
    assert(!gtk_widget_get_sensitive(ui->apply_rgb_button));
    assert(!gtk_widget_get_sensitive(ui->apply_performance_button));
    assert(!gtk_widget_get_sensitive(ui->game_mode_button));
    assert(!gtk_widget_get_sensitive(ui->keymap_apply));
    assert(!gtk_widget_get_sensitive(ui->reactive_toggle));
    assert_battery_display(ui, TRAY_BLUETOOTH, "73%");
    assert(!tray_find_item(ui->tray->menu,TRAY_RECEIVER));
    start_command(ui,4);
    start_command(ui,5);
    assert(!ui->busy);
    mock_keymap=1; refresh_status(ui);
    assert(can_configure_keyboard(ui) && gtk_widget_get_sensitive(ui->apply_rgb_button));
    assert(!gtk_widget_get_sensitive(ui->apply_performance_button));
    mock_keymap=0; ui->bluetooth_connected=FALSE; refresh_status(ui);
    assert(receiver_connected(ui) && can_configure_keyboard(ui));
    written_keymap_layer=-1;
    start_command(ui,9); wait_command(ui);
    assert(written_keymap_layer==1);
    assert(gtk_widget_get_sensitive(ui->per_key_apply));
    assert(gtk_widget_get_sensitive(ui->reactive_toggle));
    toggle_reactive(NULL,ui);
    assert(ui->reactive_cancel && ui->reactive_wireless);
    refresh_status(ui);
    assert(!g_cancellable_is_cancelled(ui->reactive_cancel));
    mock_wireless_configuration=0; refresh_status(ui);
    assert(g_cancellable_is_cancelled(ui->reactive_cancel));
    for(int i=0;ui->reactive_cancel && i<300;i++) pump(10);
    assert(!ui->reactive_cancel);
    mock_wireless_configuration=1; refresh_status(ui);
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->reactive_source),0);
    assert(gtk_widget_get_visible(ui->music_effect_row));
    assert(gtk_widget_get_visible(ui->music_preview));
    assert(gtk_combo_box_get_active(GTK_COMBO_BOX(ui->music_effect))==4);
    assert(gtk_widget_get_visible(ui->reactive_note));
    assert(!gtk_widget_get_sensitive(ui->reactive_toggle));
    GtkStack *lighting_tabs=GTK_STACK(gtk_widget_get_ancestor(ui->music_stage,GTK_TYPE_STACK));
    choose_page(ui,1);
    assert(gtk_widget_get_visible(ui->effects_bar));
    gtk_stack_set_visible_child_name(lighting_tabs,"per-key");
    assert(gtk_widget_get_visible(ui->per_key_apply) && !gtk_widget_get_visible(ui->effects_bar));
    gtk_stack_set_visible_child_name(lighting_tabs,"reactive");
    assert(!gtk_widget_get_visible(ui->per_key_apply) && !gtk_widget_get_visible(ui->effects_bar));
    pump(150);
    assert(gtk_widget_get_mapped(ui->music_stage));
    screenshot(ui,"music-preview.png");
    assert(!ui->reactive_cancel);
    gtk_stack_set_visible_child_name(lighting_tabs,"effects");
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->reactive_source),1);
    ui->per_key_brightness=0;
    start_command(ui,10); wait_command(ui);
    assert(ui->per_key_brightness>0);
    mock_keymap=1; refresh_status(ui);
    assert(!gtk_widget_get_visible(ui->reactive_note));
    fail_rgb=TRUE; start_command(ui,4); wait_command(ui);
    assert(!ui->has_applied); fail_rgb=FALSE; start_command(ui,4); wait_command(ui);
    assert(ui->has_applied && ui->applied.brightness==4);
    gtk_spin_button_set_value(GTK_SPIN_BUTTON(ui->rgb_brightness),1);
    assert(gtk_widget_get_visible(ui->preview_badge)); assert(ui->applied.brightness==4);
    revert_lighting(NULL,ui); assert(current_lighting(ui).brightness==4);
    // Profile CRUD persists, including an intentionally empty collection.
    int v[6]; state_values(current_lighting(ui),v); char name[512]={0};
    assert(aula_profiles(1,-1,"Test profile",v,name,sizeof(name))==4);
    assert(aula_profiles(3,3,"Renamed profile",v,name,sizeof(name))==4);
    assert(aula_profiles(0,3,NULL,v,name,sizeof(name))==4); assert(!strcmp(name,"Renamed profile"));
    assert(aula_profiles(4,3,NULL,v,name,sizeof(name))==3);
    // Preview uses the same RGB565 bytes that upload receives, in every fit mode.
    g_free(ui->selected_image_path); ui->selected_image_path=g_strdup(argv[1]);
    for(int fit=0;fit<3;fit++) {
        gtk_combo_box_set_active(GTK_COMBO_BOX(ui->fit_mode),fit); prepare_screen(ui); wait_preview(ui);
        const unsigned char *bytes=g_bytes_get_data(ui->display_bytes,NULL);
        GdkPixbuf *decoded=decode_frame(bytes,0),*shown=g_ptr_array_index(ui->display_frames,0);
        assert(gdk_pixbuf_get_byte_length(decoded)==gdk_pixbuf_get_byte_length(shown));
        assert(!memcmp(gdk_pixbuf_get_pixels(decoded),gdk_pixbuf_get_pixels(shown),gdk_pixbuf_get_byte_length(decoded)));
        g_object_unref(decoded);
    }
    // Crop changes the actual upload bytes while leaving the source image alone.
    g_autoptr(GBytes) uncut=g_bytes_ref(ui->display_bytes);
    ui->photo_crop=(PhotoCrop){.75,.50,2};
    prepare_screen(ui); wait_preview(ui);
    assert(gdk_pixbuf_get_width(g_ptr_array_index(ui->display_frames,0))==128);
    assert(!g_bytes_equal(uncut,ui->display_bytes));
    on_clear_crop(NULL,ui); wait_preview(ui);
    assert(g_bytes_equal(uncut,ui->display_bytes));
    // Two overlapping jobs: only the last selected file wins.
    prepare_screen(ui); g_free(ui->selected_image_path); ui->selected_image_path=g_strdup(argv[2]); prepare_screen(ui); wait_preview(ui);
    gtk_label_set_text(GTK_LABEL(ui->selected_image_label),"animated.gif");
    assert(ui->display_frames->len==2); const unsigned char *bytes=g_bytes_get_data(ui->display_bytes,NULL);
    assert(bytes[1]==50 && bytes[2]==100); // 100ms and 200ms, in 1/500s units.
    gtk_stack_set_visible_child_name(ui->stack,"screen"); pump(150); assert(ui->current_frame==1);
    g_object_set(gtk_settings_get_default(),"gtk-enable-animations",FALSE,NULL); pump(60); assert(ui->current_frame==0);
    g_object_set(gtk_settings_get_default(),"gtk-enable-animations",TRUE,NULL);
    mock_wired=1; refresh_status(ui); gsize length; expected_upload=g_bytes_get_data(ui->display_bytes,&length); expected_length=(int)length;
    assert(!gtk_widget_get_visible(screen_note));
    start_command(ui,1); wait_command(ui); assert(gtk_progress_bar_get_fraction(GTK_PROGRESS_BAR(ui->upload_progress))==1);
    const char *pages[]={"home","lighting","screen","performance","settings","diagnostics","log","guide"};
    for(int i=0;i<8;i++) {
        choose_page(ui,i);
        char name[64]; snprintf(name,sizeof(name),"%s.png",pages[i]); screenshot(ui,name);
    }
    assert(gtk_widget_get_visible(ui->help_tabs) && !gtk_widget_get_visible(ui->status_row));
    g_signal_emit_by_name(ui->help_buttons[2], "clicked");
    assert(!strcmp(gtk_stack_get_visible_child_name(ui->stack), "log"));
    // Help tabs must preserve existing numeric navigation.
    page_shortcuts(NULL,GDK_KEY_6,0,GDK_CONTROL_MASK,ui->navigation);
    assert(!strcmp(gtk_stack_get_visible_child_name(ui->stack),"diagnostics"));
    page_shortcuts(NULL,GDK_KEY_7,0,GDK_CONTROL_MASK,ui->navigation);
    assert(!strcmp(gtk_stack_get_visible_child_name(ui->stack),"log"));
    page_shortcuts(NULL,GDK_KEY_8,0,GDK_CONTROL_MASK,ui->navigation);
    assert(!strcmp(gtk_stack_get_visible_child_name(ui->stack),"guide"));
    GtkWidget *guide_page=gtk_scrolled_window_get_child(GTK_SCROLLED_WINDOW(gtk_stack_get_visible_child(ui->stack)));
    if (GTK_IS_VIEWPORT(guide_page)) guide_page=gtk_viewport_get_child(GTK_VIEWPORT(guide_page));
    GtkWidget *mode_panel=gtk_widget_get_next_sibling(gtk_widget_get_first_child(guide_page));
    GtkDropDown *guide_mode=GTK_DROP_DOWN(gtk_widget_get_first_child(gtk_widget_get_last_child(mode_panel)));
    assert(GTK_IS_DROP_DOWN(guide_mode));
    gtk_drop_down_set_selected(guide_mode,1);
    screenshot(ui,"guide-mac.png");
    gtk_window_set_default_size(window,820,560);
    screenshot(ui,"guide-narrow.png");
    gtk_window_set_default_size(window,1100,840);
    gtk_drop_down_set_selected(guide_mode,0);
    choose_page(ui,4);
    const char *update_shots[]={"updates-available.png","updates-downloading.png","updates-installed.png"};
    for(mock_update_mode=1;mock_update_mode<=3;mock_update_mode++) { pump(1100); screenshot(ui,update_shots[mock_update_mode-1]); }
    mock_update_mode=0; pump(1100);
    choose_page(ui,1); record_animation(ui,"lighting.mp4");
    GtkScrolledWindow *lighting_scroll=GTK_SCROLLED_WINDOW(gtk_stack_get_visible_child(ui->stack));
    GtkAdjustment *adjustment=gtk_scrolled_window_get_vadjustment(lighting_scroll);
    gtk_adjustment_set_value(adjustment,gtk_adjustment_get_upper(adjustment)-gtk_adjustment_get_page_size(adjustment));
    pump(150);
    graphene_rect_t pinned;
    assert(gtk_widget_compute_bounds(ui->lighting_stage, GTK_WIDGET(lighting_scroll), &pinned));
    assert(fabs(pinned.origin.y) < 2 && pinned.size.height == 100);
    graphene_rect_t card;
    assert(gtk_widget_compute_bounds(gtk_widget_get_parent(ui->effect_flow), GTK_WIDGET(lighting_scroll), &card));
    assert(pinned.origin.x > card.origin.x);
    assert(pinned.origin.x + pinned.size.width < card.origin.x + card.size.width);
    assert(gtk_widget_get_mapped(ui->effect_flow));
    assert(gtk_flow_box_get_child_at_index(GTK_FLOW_BOX(ui->effect_flow), 19));
    screenshot(ui,"lighting-controls.png");
    gtk_adjustment_set_value(adjustment,0);
    pump(150);
    assert(gtk_widget_get_height(ui->lighting_stage) == 235);
    choose_page(ui,2); record_animation(ui,"screen-gif.mp4");
    choose_page(ui,1); gtk_window_set_default_size(window,820,560); screenshot(ui,"lighting-narrow.png");
    g_object_set(gtk_settings_get_default(),"gtk-application-prefer-dark-theme",TRUE,NULL); screenshot(ui,"lighting-dark.png");

    // Tray commands share the window's confirmed state and still run while hidden.
    assert(tray_bluetooth_name("AULA F75 Max-1") && tray_bluetooth_name("AULA F75Max-3"));
    assert(!tray_bluetooth_name("AULA F75") && !tray_bluetooth_name("AULA F75 Max-4"));
    ui->tray->available=TRUE;
    gtk_window_close(window);
    assert(!ui->closed && !gtk_widget_get_visible(GTK_WIDGET(window)));
    tray_activate_item(ui,TRAY_PROFILE); wait_command(ui);
    assert(ui->selected_profile==0 && lighting_equal(ui->applied,current_lighting(ui)));
    int original_mode=ui->applied.mode;
    gtk_combo_box_set_active(GTK_COMBO_BOX(ui->rgb_mode),19);
    LightingState draft=current_lighting(ui);
    fail_rgb=TRUE; tray_activate_item(ui,TRAY_LEVEL+2); wait_command(ui);
    assert(ui->tray_lighting_error && ui->applied.brightness==4 && current_lighting(ui).brightness==4);
    fail_rgb=FALSE; tray_activate_item(ui,TRAY_LEVEL+2); wait_command(ui);
    assert(!ui->tray_lighting_error && ui->applied.mode==original_mode && ui->applied.brightness==2);
    tray_activate_item(ui,TRAY_TOGGLE); wait_command(ui);
    assert(ui->applied.mode==0);
    tray_activate_item(ui,TRAY_TOGGLE); wait_command(ui);
    assert(ui->applied.mode==original_mode && ui->applied.brightness==2);
    assert(lighting_equal(current_lighting(ui),draft));
    assert(gtk_widget_get_visible(ui->preview_badge));
    tray_activate_item(ui,TRAY_OPEN);
    assert(gtk_widget_get_visible(GTK_WIDGET(window)));
    start_command(ui,10); wait_command(ui);
    tray_activate_item(ui,TRAY_LEVEL+3); wait_command(ui);
    assert(ui->per_key_brightness==3 && ui->applied.mode==original_mode);
    toggle_reactive(NULL,ui);
    assert(ui->reactive_cancel);
    g_autoptr(GVariant) brightness_item=tray_find_item(ui->tray->menu,TRAY_BRIGHTNESS);
    g_autoptr(GVariant) brightness_properties=g_variant_get_child_value(brightness_item,1);
    gboolean brightness_enabled=TRUE;
    assert(g_variant_lookup(brightness_properties,"enabled","b",&brightness_enabled) && !brightness_enabled);
    gtk_window_close(window);
    tray_activate_item(ui,TRAY_STOP);
    for(int i=0;ui->reactive_cancel && i<300;i++) pump(10);
    assert(!ui->reactive_cancel && !ui->closed && !gtk_widget_get_visible(GTK_WIDGET(window)));
    tray_activate_item(ui,TRAY_OPEN);
    gtk_widget_set_visible(GTK_WIDGET(window), FALSE);
    tray_update_availability(ui, FALSE);
    assert(tray_available(ui) && !ui->closed);
    tray_update_availability(ui, TRUE);
    assert(!ui->tray->recovery_timer);
    tray_update_availability(ui, FALSE);
    g_source_remove(ui->tray->recovery_timer);
    tray_recover_window(ui);
    assert(gtk_widget_get_visible(GTK_WIDGET(window)) && !ui->closed);

    for(int i=2;i>=0;i--) assert(aula_profiles(4,i,NULL,v,name,sizeof(name))==i);
    assert(aula_profiles(0,-1,NULL,v,name,sizeof(name))==0);
    // Closing while preparation is running must not touch destroyed widgets.
    g_object_ref(window);
    prepare_screen(ui); start_command(ui,4); gtk_window_close(window); wait_command(ui);
    pump(200); g_object_unref(window); g_object_unref(app);
    puts("GTK integration: effects, profiles, failure/revert, RGB565, GIF, progress, lifecycle passed");
    return 0;
}
