typedef struct {
    GCancellable *cancel;
    gboolean music, wireless, audio_failed;
    int brightness_limit, music_effect, has_signal;
    guint status_timer;
    void *pcm;
    LightingState restore;
    gint64 next_frame, next_cpu_sample;
    uint64_t cpu_total, cpu_idle;
    gboolean has_cpu_sample;
    pa_mainloop *pulse;
    pa_context *context;
    pa_stream *stream;
    char result[512];
} ReactiveJob;

static void pulse_read(pa_stream *stream, size_t count, void *data) {
    (void)count;
    ReactiveJob *job = data;
    const void *samples = NULL;
    size_t bytes = 0;
    if (pa_stream_peek(stream, &samples, &bytes) < 0) { job->audio_failed = TRUE; return; }
    if (bytes >= sizeof(float) * 2)
        aula_linux_append_music(job->pcm, samples, (int)(bytes / (sizeof(float) * 2)));
    if (bytes && pa_stream_drop(stream) < 0) job->audio_failed = TRUE;
}

static void pulse_sink(pa_context *context, const pa_sink_info *info, int eol, void *data) {
    ReactiveJob *job = data;
    if (eol) {
        if (!job->stream) job->audio_failed = TRUE;
        return;
    }
    if (!info || !info->monitor_source_name) { job->audio_failed = TRUE; return; }
    const pa_sample_spec sample = {PA_SAMPLE_FLOAT32NE, 48000, 2};
    const pa_buffer_attr attributes = { .maxlength = 46080, .tlength = UINT32_MAX,
        .prebuf = UINT32_MAX, .minreq = UINT32_MAX, .fragsize = 3840 };
    job->stream = pa_stream_new(context, "Aula Music Lighting", &sample, NULL);
    if (!job->stream) { job->audio_failed = TRUE; return; }
    pa_stream_set_read_callback(job->stream, pulse_read, job);
    if (pa_stream_connect_record(job->stream, info->monitor_source_name, &attributes, PA_STREAM_ADJUST_LATENCY) < 0)
        job->audio_failed = TRUE;
}

static void pulse_server(pa_context *context, const pa_server_info *info, void *data) {
    ReactiveJob *job = data;
    pa_operation *operation = info && info->default_sink_name ?
        pa_context_get_sink_info_by_name(context, info->default_sink_name, pulse_sink, job) : NULL;
    if (operation) pa_operation_unref(operation); else job->audio_failed = TRUE;
}

static void pulse_state(pa_context *context, void *data) {
    ReactiveJob *job = data;
    switch (pa_context_get_state(context)) {
    case PA_CONTEXT_READY: {
        pa_operation *operation = pa_context_get_server_info(context, pulse_server, job);
        if (operation) pa_operation_unref(operation); else job->audio_failed = TRUE;
        break;
    }
    case PA_CONTEXT_FAILED:
    case PA_CONTEXT_TERMINATED: job->audio_failed = TRUE; break;
    default: break;
    }
}

static gboolean pulse_start(ReactiveJob *job) {
    job->pulse = pa_mainloop_new();
    if (!job->pulse) return FALSE;
    job->context = pa_context_new(pa_mainloop_get_api(job->pulse), "Aula F75 Max Driver");
    if (!job->context) return FALSE;
    pa_context_set_state_callback(job->context, pulse_state, job);
    if (pa_context_connect(job->context, NULL, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) return FALSE;
    gint64 deadline = g_get_monotonic_time() + 3 * G_USEC_PER_SEC;
    while (!job->audio_failed && !g_cancellable_is_cancelled(job->cancel) && g_get_monotonic_time() < deadline) {
        if (pa_mainloop_iterate(job->pulse, 0, NULL) < 0) return FALSE;
        if (job->stream && pa_stream_get_state(job->stream) == PA_STREAM_READY) return TRUE;
        g_usleep(5000);
    }
    return FALSE;
}

static void pulse_stop(ReactiveJob *job) {
    if (job->stream) { pa_stream_disconnect(job->stream); pa_stream_unref(job->stream); }
    if (job->context) { pa_context_disconnect(job->context); pa_context_unref(job->context); }
    if (job->pulse) pa_mainloop_free(job->pulse);
}

static gboolean cpu_totals(uint64_t *total, uint64_t *idle) {
    FILE *file = fopen("/proc/stat", "r");
    if (!file) return FALSE;
    unsigned long long values[8];
    int parsed = fscanf(file, "cpu %llu %llu %llu %llu %llu %llu %llu %llu",
        &values[0], &values[1], &values[2], &values[3], &values[4], &values[5], &values[6], &values[7]);
    fclose(file);
    if (parsed != 8) return FALSE;
    *total = 0;
    for (int i = 0; i < 8; i++) *total += values[i];
    *idle = values[3] + values[4];
    return TRUE;
}

static int reactive_sample(void *context, double *load) {
    ReactiveJob *job = context;
    for (;;) {
        if (g_cancellable_is_cancelled(job->cancel)) return 0;
        if (job->music) {
            if (pa_mainloop_iterate(job->pulse, 0, NULL) < 0 || job->audio_failed ||
                !PA_STREAM_IS_GOOD(pa_stream_get_state(job->stream))) return -1;
        }
        gint64 now = g_get_monotonic_time();
        if (now < job->next_frame) { g_usleep(5000); continue; }
        job->next_frame = now + 50000;
        if (!job->music && now >= job->next_cpu_sample) {
            job->next_cpu_sample = now + 250000;
            uint64_t total, idle;
            if (!cpu_totals(&total, &idle)) return -1;
            if (job->has_cpu_sample && total > job->cpu_total && idle >= job->cpu_idle)
                *load = 1.0 - (double)(idle - job->cpu_idle) / (total - job->cpu_total);
            job->has_cpu_sample = TRUE;
            job->cpu_total = total; job->cpu_idle = idle;
        }
        return 1;
    }
}

static void reactive_report_signal(void *context, int has_signal) {
    ReactiveJob *job = context;
    g_atomic_int_set(&job->has_signal, has_signal);
}

static gboolean reactive_music_status(gpointer data) {
    GTask *task = data;
    ReactiveJob *job = g_task_get_task_data(task);
    AulaLinuxUI *ui = g_object_get_data(g_task_get_source_object(task), "aula-ui");
    if (ui) {
        const char *status = g_atomic_int_get(&job->has_signal)
            ? L("Reactive lighting is running.") : L("Waiting for system audio…");
        if (g_strcmp0(gtk_label_get_text(GTK_LABEL(ui->reactive_status)), status))
            gtk_label_set_text(GTK_LABEL(ui->reactive_status), status);
    }
    return G_SOURCE_CONTINUE;
}

static void reactive_worker(GTask *task, gpointer source, gpointer data, GCancellable *cancel) {
    (void)source; (void)cancel;
    ReactiveJob *job = data;
    if (job->music) job->pcm = aula_linux_create_music_buffer();
    gboolean ready = !job->music || pulse_start(job);
    if (ready && !g_cancellable_is_cancelled(job->cancel)) {
        LightingState s = job->restore;
        aula_linux_run_reactive(job->result, sizeof(job->result), s.mode, s.brightness, s.speed,
            s.direction, s.colorful, s.color, job->pcm, job->brightness_limit, job->wireless, job->music_effect, job,
            reactive_sample, reactive_report_signal);
    } else if (!g_cancellable_is_cancelled(job->cancel)) {
        g_strlcpy(job->result, L("System audio is unavailable. Check PulseAudio or PipeWire."), sizeof(job->result));
    }
    pulse_stop(job);
    if (job->pcm) aula_linux_release_music_buffer(job->pcm);
    g_task_return_boolean(task, TRUE);
}

static void reactive_ready(GObject *object, GAsyncResult *result, gpointer data) {
    (void)object;
    AulaLinuxUI *ui = data;
    ReactiveJob *job = g_task_get_task_data(G_TASK(result));
    if (job->status_timer) g_source_remove(job->status_timer);
    g_clear_object(&ui->reactive_cancel);
    gtk_widget_set_sensitive(ui->language_combo, !ui->busy);
    const char *status = job->result[0] ? job->result : L("Reactive lighting stopped.");
    gtk_label_set_text(GTK_LABEL(ui->reactive_status), status);
    append_log(ui, status);
    int pending = ui->reactive_pending_command;
    ui->reactive_pending_command = 0;
    update_status_widgets(ui);
    if (ui->quit_after_reactive) {
        g_application_quit(G_APPLICATION(ui->app));
    } else if (pending) {
        start_command(ui, pending);
    } else if (!tray_available(ui) && !gtk_widget_get_visible(GTK_WIDGET(ui->window))) {
        mark_window_closed(ui);
        gtk_window_destroy(ui->window);
    }
    g_application_release(G_APPLICATION(ui->app));
}

static void reactive_job_free(gpointer data) {
    ReactiveJob *job = data;
    g_object_unref(job->cancel);
    g_free(job);
}

static void toggle_reactive(GtkButton *button, gpointer data) {
    (void)button;
    AulaLinuxUI *ui = data;
    if (ui->reactive_cancel) { g_cancellable_cancel(ui->reactive_cancel); return; }
    gboolean music = selected_index(ui->reactive_source, 0) == 0;
    if (ui->busy || (music ? ui->keymap_device_count != 1 : !can_configure_keyboard(ui))) return;
    ui->reactive_wireless = ui->keymap_device_count != 1;
    ui->reactive_music = music;
    ui->reactive_cancel = g_cancellable_new();
    ReactiveJob *job = g_new0(ReactiveJob, 1);
    job->cancel = g_object_ref(ui->reactive_cancel);
    job->music = music;
    job->music_effect = selected_index(ui->music_effect, 0);
    job->wireless = ui->reactive_wireless;
    job->brightness_limit = current_lighting(ui).brightness;
    job->restore = ui->has_applied ? ui->applied : current_lighting(ui);
    if (ui->per_key_brightness > 0)
        job->restore = (LightingState){.mode=0x80, .brightness=ui->per_key_brightness};
    gtk_label_set_text(GTK_LABEL(ui->reactive_status),
        L(job->music ? "Waiting for system audio…" : "Reactive lighting is running."));
    gtk_widget_set_sensitive(ui->language_combo, FALSE);
    update_status_widgets(ui);
    g_application_hold(G_APPLICATION(ui->app));
    GTask *task = g_task_new(ui->window, NULL, reactive_ready, ui);
    g_task_set_task_data(task, job, reactive_job_free);
    if (job->music) job->status_timer = g_timeout_add(100, reactive_music_status, task);
    g_task_run_in_thread(task, reactive_worker);
    g_object_unref(task);
}

static void quit_application(AulaLinuxUI *ui) {
    if (ui->busy) { ui->quit_after_command = TRUE; return; }
    if (ui->reactive_cancel) {
        ui->quit_after_reactive = TRUE;
        g_cancellable_cancel(ui->reactive_cancel);
    } else {
        g_application_quit(G_APPLICATION(ui->app));
    }
}

static void quit_action(GSimpleAction *action, GVariant *parameter, gpointer data) {
    (void)action; (void)parameter;
    GtkApplication *app = data;
    const GList *windows = gtk_application_get_windows(app);
    for (const GList *item = windows; item; item = item->next) {
        AulaLinuxUI *ui = g_object_get_data(G_OBJECT(item->data), "aula-ui");
        if (ui) { quit_application(ui); return; }
    }
    g_application_quit(G_APPLICATION(app));
}

static char *per_key_file(void) {
    return g_build_filename(g_get_user_config_dir(), "aula-f75-max-driver", "per-key-colors.ini", NULL);
}

static void load_per_key(AulaLinuxUI *ui) {
    g_autofree char *path = per_key_file();
    g_autoptr(GKeyFile) file = g_key_file_new();
    if (!g_key_file_load_from_file(file, path, G_KEY_FILE_NONE, NULL)) return;
    for (int i = 0; i < preview_key_count; i++) {
        char key[16];
        snprintf(key, sizeof(key), "%d", aula_linux_led_index(i));
        ui->key_colors[i] = g_key_file_get_uint64(file, "led", key, NULL) & 0xffffff;
    }
}

static void save_per_key(AulaLinuxUI *ui) {
    g_autofree char *path = per_key_file();
    g_autofree char *directory = g_path_get_dirname(path);
    g_autoptr(GKeyFile) file = g_key_file_new();
    for (int i = 0; i < preview_key_count; i++) {
        int led = aula_linux_led_index(i);
        if (led < 0) continue;
        char key[16];
        snprintf(key, sizeof(key), "%d", led);
        g_key_file_set_uint64(file, "led", key, ui->key_colors[i]);
    }
    g_mkdir_with_parents(directory, 0700);
    gsize length;
    g_autofree char *contents = g_key_file_to_data(file, &length, NULL);
    g_autoptr(GError) error = NULL;
    if (!g_file_set_contents_full(path, contents, length, G_FILE_SET_CONTENTS_CONSISTENT, 0600, &error))
        append_log(ui, error->message);
}

static void update_custom_controls(AulaLinuxUI *ui) {
    if (!ui->reactive_toggle) return;
    gboolean has_selection = FALSE;
    for (int i = 0; i < preview_key_count; i++) has_selection |= ui->key_selected[i];
    gtk_widget_set_sensitive(ui->per_key_set, !ui->busy && has_selection);
    gtk_widget_set_sensitive(ui->per_key_apply, !ui->busy && can_configure_keyboard(ui));
    gtk_widget_set_visible(ui->per_key_note, !can_configure_keyboard(ui));
    gboolean music = selected_index(ui->reactive_source, 0) == 0;
    gboolean connected = music ? ui->keymap_device_count == 1 : can_configure_keyboard(ui);
    gtk_label_set_text(GTK_LABEL(ui->reactive_note), L(music
        ? "Connect exactly one AULA F75 Max by USB-C."
        : "Connect the keyboard by USB-C or through the 2.4G receiver."));
    gtk_widget_set_visible(ui->reactive_note, !connected);
    gtk_widget_set_sensitive(ui->reactive_source, !ui->reactive_cancel);
    gtk_widget_set_sensitive(ui->music_effect_row, !ui->reactive_cancel);
    gtk_widget_set_sensitive(ui->music_brightness_row, !ui->reactive_cancel);
    gtk_widget_set_sensitive(ui->reactive_toggle, ui->reactive_cancel || (!ui->busy && connected));
    gtk_button_set_label(GTK_BUTTON(ui->reactive_toggle), L(ui->reactive_cancel ? "Stop" : "Start"));
}

static void select_rgb_keys(GtkButton *button, gpointer data) {
    AulaLinuxUI *ui = data;
    gboolean all = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(button), "select-all"));
    for (int i = 0; i < preview_key_count; i++) ui->key_selected[i] = all && aula_linux_led_index(i) >= 0;
    gtk_widget_queue_draw(ui->per_key_stage);
    update_custom_controls(ui);
}

static void select_rgb_key(GtkGestureClick *gesture, int presses, double x, double y, gpointer data) {
    (void)gesture; (void)presses;
    AulaLinuxUI *ui = data;
    if (ui->busy) return;
    int width = gtk_widget_get_width(ui->per_key_stage), height = gtk_widget_get_height(ui->per_key_stage);
    double unit = fmin(width / 17.1, height / 7.4);
    if (unit <= 0) return;
    x = (x - (width - 17.1 * unit) / 2) / unit - .55;
    y = (y - (height - 7.4 * unit) / 2) / unit - .5;
    for (int i = 0; i < preview_key_count; i++) {
        PreviewKey key = preview_keys[i];
        if (aula_linux_led_index(i) >= 0 && x >= key.x && x < key.x + key.w && y >= key.y && y < key.y + key.h) {
            ui->key_selected[i] = !ui->key_selected[i];
            gtk_widget_queue_draw(ui->per_key_stage);
            update_custom_controls(ui);
            return;
        }
    }
}

static void set_per_key(GtkButton *button, gpointer data) {
    (void)button;
    AulaLinuxUI *ui = data;
    uint32_t color = selected_color(ui->per_key_color);
    for (int i = 0; i < preview_key_count; i++) if (ui->key_selected[i]) ui->key_colors[i] = color;
    save_per_key(ui);
    gtk_widget_queue_draw(ui->per_key_stage);
}

static void apply_per_key(GtkButton *button, gpointer data) { (void)button; start_command(data, 10); }

static void music_preview_changed(GObject *object, gpointer data) {
    (void)object;
    gtk_widget_queue_draw(GTK_WIDGET(data));
}

static void reactive_source_changed(GtkComboBox *combo, gpointer data) {
    AulaLinuxUI *ui = data;
    gboolean music = gtk_combo_box_get_active(combo) == 0;
    gtk_widget_set_visible(ui->music_preview, music);
    gtk_widget_set_visible(ui->music_effect_row, music);
    gtk_widget_set_visible(ui->music_brightness_row, music);
    gtk_widget_set_visible(ui->cpu_hint, !music);
    update_custom_controls(ui);
}

static void create_custom_lighting(GtkStack *stack, AulaLinuxUI *ui) {
    GtkWidget *keys = vbox_new(10);
    ui->per_key_note = requirement_note("Connect the keyboard by USB-C or through the 2.4G receiver.");
    gtk_box_append(GTK_BOX(keys), ui->per_key_note);
    ui->per_key_stage = keyboard_stage(ui, 4, 300);
    gtk_box_append(GTK_BOX(keys), ui->per_key_stage);
    GtkGesture *click = gtk_gesture_click_new();
    g_signal_connect(click, "released", G_CALLBACK(select_rgb_key), ui);
    gtk_widget_add_controller(ui->per_key_stage, GTK_EVENT_CONTROLLER(click));
    GtkWidget *row = hbox_new(8);
    GtkWidget *all = make_button("Select All", "edit-select-all-symbolic");
    GtkWidget *clear = make_button("Clear Selection", "edit-clear-symbolic");
    g_object_set_data(G_OBJECT(all), "select-all", GINT_TO_POINTER(1));
    g_signal_connect(all, "clicked", G_CALLBACK(select_rgb_keys), ui);
    g_signal_connect(clear, "clicked", G_CALLBACK(select_rgb_keys), ui);
    ui->per_key_color = gtk_color_button_new_with_rgba(&(GdkRGBA){0,1,0,1});
    ui->per_key_set = make_button("Set Colour", "color-select-symbolic");
    g_signal_connect(ui->per_key_set, "clicked", G_CALLBACK(set_per_key), ui);
    gtk_box_append(GTK_BOX(row), all); gtk_box_append(GTK_BOX(row), clear);
    gtk_box_append(GTK_BOX(row), ui->per_key_color); gtk_box_append(GTK_BOX(row), ui->per_key_set);
    gtk_box_append(GTK_BOX(keys), row);
    ui->per_key_apply = make_button("Apply to Keyboard", "emblem-ok-symbolic");
    add_class(ui->per_key_apply, "suggested-action");
    g_signal_connect(ui->per_key_apply, "clicked", G_CALLBACK(apply_per_key), ui);
    gtk_box_append(GTK_BOX(keys), ui->per_key_apply);
    gtk_stack_add_titled(stack, keys, "per-key", L("Per Key"));

    GtkWidget *reactive = vbox_new(12);
    ui->reactive_note = requirement_note("Connect exactly one AULA F75 Max by USB-C.");
    gtk_box_append(GTK_BOX(reactive), ui->reactive_note);
    ui->music_preview = vbox_new(8);
    add_class(ui->music_preview, "stage-backdrop");
    ui->music_stage = keyboard_stage(ui, 5, 300);
    gtk_box_append(GTK_BOX(ui->music_preview), label_new("Preview · simulated music", "muted"));
    gtk_box_append(GTK_BOX(ui->music_preview), ui->music_stage);
    gtk_box_append(GTK_BOX(reactive), ui->music_preview);
    const char *sources[] = {"Music", "CPU Load"};
    ui->reactive_source = make_combo(sources, G_N_ELEMENTS(sources), 0);
    // Keep these indices in sync with MusicLightingEffect.
    const char *effects[] = {"Hybrid Beat Wave", "Spectrum Analyzer", "Bass Ripple",
        "Frequency Zones", "Spectral Waterfall", "Reactive Plasma"};
    ui->music_effect = make_combo(effects, G_N_ELEMENTS(effects), 0);
    ui->music_effect_row = setting_row("Music Effect", ui->music_effect);
    GtkAdjustment *brightness = gtk_spin_button_get_adjustment(GTK_SPIN_BUTTON(ui->rgb_brightness));
    ui->music_brightness_row = setting_row("Brightness Limit", gtk_spin_button_new(brightness, 1, 0));
    g_signal_connect(ui->music_effect, "changed", G_CALLBACK(music_preview_changed), ui->music_stage);
    g_signal_connect_object(brightness, "value-changed", G_CALLBACK(music_preview_changed), ui->music_stage, 0);
    gtk_box_append(GTK_BOX(reactive), setting_row("Reactive Lighting", ui->reactive_source));
    gtk_box_append(GTK_BOX(reactive), ui->music_effect_row);
    gtk_box_append(GTK_BOX(reactive), ui->music_brightness_row);
    ui->cpu_hint = label_new("20% green · 55% yellow · 90% red", "muted");
    gtk_box_append(GTK_BOX(reactive), ui->cpu_hint);
    g_signal_connect(ui->reactive_source, "changed", G_CALLBACK(reactive_source_changed), ui);
    reactive_source_changed(GTK_COMBO_BOX(ui->reactive_source), ui);
    ui->reactive_status = label_new("", "muted");
    gtk_box_append(GTK_BOX(reactive), ui->reactive_status);
    ui->reactive_toggle = make_button("Start", "media-playback-start-symbolic");
    g_signal_connect(ui->reactive_toggle, "clicked", G_CALLBACK(toggle_reactive), ui);
    gtk_box_append(GTK_BOX(reactive), ui->reactive_toggle);
    GtkWidget *quit = make_button("Quit", "application-exit-symbolic");
    gtk_actionable_set_action_name(GTK_ACTIONABLE(quit), "app.quit");
    gtk_box_append(GTK_BOX(reactive), quit);
    gtk_stack_add_titled(stack, reactive, "reactive", L("Reactive"));
    load_per_key(ui);
    update_custom_controls(ui);
}
