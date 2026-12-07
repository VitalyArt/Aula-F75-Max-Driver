typedef struct {
    AulaLinuxUI *ui;
    GdkPixbuf *photo;
    GtkWidget *canvas;
    GtkRange *zoom;
    PhotoCrop crop, drag_start;
} CropEditor;

static gboolean selected_photo(AulaLinuxUI *ui) {
    if (!ui->selected_image_path || !ui->display_frames || ui->display_frames->len != 1) return FALSE;
    const char *extension = strrchr(ui->selected_image_path, '.');
    return !extension || g_ascii_strcasecmp(extension, ".gif") != 0;
}

static void draw_crop(GtkDrawingArea *area, cairo_t *cr, int width, int height, gpointer data) {
    (void)area;
    CropEditor *editor = data;
    CropBounds rect = crop_bounds(editor->crop, editor->photo);
    double edge = MIN(width, height);
    cairo_translate(cr, (width - edge) / 2, (height - edge) / 2);
    cairo_rectangle(cr, 0, 0, edge, edge);
    cairo_clip(cr);
    cairo_scale(cr, edge / rect.side, edge / rect.side);
    cairo_set_source_rgb(cr, 0, 0, 0);
    cairo_paint(cr);
    gdk_cairo_set_source_pixbuf(cr, editor->photo, -rect.x, -rect.y);
    cairo_paint(cr);
}

static void crop_drag_begin(GtkGestureDrag *drag, double x, double y, gpointer data) {
    (void)drag; (void)x; (void)y;
    CropEditor *editor = data;
    editor->drag_start = editor->crop;
}

static void clamp_crop(CropEditor *editor) {
    double width = gdk_pixbuf_get_width(editor->photo);
    double height = gdk_pixbuf_get_height(editor->photo);
    double half = MIN(width, height) / (2 * editor->crop.zoom);
    editor->crop.x = CLAMP(editor->crop.x, half / width, 1 - half / width);
    editor->crop.y = CLAMP(editor->crop.y, half / height, 1 - half / height);
    gtk_widget_queue_draw(editor->canvas);
}

static void crop_drag_update(GtkGestureDrag *drag, double x, double y, gpointer data) {
    (void)drag;
    CropEditor *editor = data;
    double width = gdk_pixbuf_get_width(editor->photo);
    double height = gdk_pixbuf_get_height(editor->photo);
    double edge = MIN(gtk_widget_get_width(editor->canvas), gtk_widget_get_height(editor->canvas));
    double scale = edge * editor->crop.zoom / MIN(width, height);
    editor->crop.x = editor->drag_start.x - x / (scale * width);
    editor->crop.y = editor->drag_start.y - y / (scale * height);
    clamp_crop(editor);
}

static void crop_zoom_changed(GtkRange *range, gpointer data) {
    CropEditor *editor = data;
    editor->crop.zoom = gtk_range_get_value(range);
    clamp_crop(editor);
}

static void crop_response(GtkDialog *dialog, int response, gpointer data) {
    CropEditor *editor = data;
    if (response == GTK_RESPONSE_ACCEPT) {
        editor->ui->photo_crop = editor->crop;
        prepare_screen(editor->ui);
    }
    gtk_window_destroy(GTK_WINDOW(dialog));
}

static void crop_editor_free(gpointer data) {
    CropEditor *editor = data;
    g_object_unref(editor->photo);
    g_free(editor);
}

static void on_edit_crop(GtkButton *button, gpointer data) {
    (void)button;
    AulaLinuxUI *ui = data;
    if (!selected_photo(ui) || ui->busy) return;
    g_autoptr(GdkPixbuf) source = gdk_pixbuf_new_from_file_at_scale(ui->selected_image_path, 1024, 1024, TRUE, NULL);
    GdkPixbuf *photo = source ? gdk_pixbuf_apply_embedded_orientation(source) : NULL;
    if (!photo) { append_log(ui, L("Choose a still photo to crop.")); return; }
    CropEditor *editor = g_new0(CropEditor, 1);
    editor->ui = ui;
    editor->photo = photo;
    editor->crop = ui->photo_crop.zoom > 0 ? ui->photo_crop : (PhotoCrop){.5, .5, 1};
    GtkWidget *dialog = gtk_dialog_new_with_buttons(L("Crop Photo"), ui->window, GTK_DIALOG_MODAL | GTK_DIALOG_DESTROY_WITH_PARENT,
        L("Cancel"), GTK_RESPONSE_CANCEL, L("Apply Crop"), GTK_RESPONSE_ACCEPT, NULL);
    g_object_set_data_full(G_OBJECT(dialog), "crop-editor", editor, crop_editor_free);
    GtkBox *content = GTK_BOX(gtk_dialog_get_content_area(GTK_DIALOG(dialog)));
    editor->canvas = gtk_drawing_area_new();
    gtk_widget_set_size_request(editor->canvas, 320, 320);
    gtk_drawing_area_set_draw_func(GTK_DRAWING_AREA(editor->canvas), draw_crop, editor, NULL);
    GtkGesture *drag = gtk_gesture_drag_new();
    g_signal_connect(drag, "drag-begin", G_CALLBACK(crop_drag_begin), editor);
    g_signal_connect(drag, "drag-update", G_CALLBACK(crop_drag_update), editor);
    gtk_widget_add_controller(editor->canvas, GTK_EVENT_CONTROLLER(drag));
    gtk_box_append(content, editor->canvas);
    GtkWidget *zoom = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 1, 8, .05);
    editor->zoom = GTK_RANGE(zoom);
    gtk_range_set_value(editor->zoom, editor->crop.zoom);
    g_signal_connect(zoom, "value-changed", G_CALLBACK(crop_zoom_changed), editor);
    gtk_box_append(content, setting_row("Zoom", zoom));
    g_signal_connect(dialog, "response", G_CALLBACK(crop_response), editor);
    gtk_window_present(GTK_WINDOW(dialog));
}

static void on_clear_crop(GtkButton *button, gpointer data) {
    (void)button;
    AulaLinuxUI *ui = data;
    ui->photo_crop = (PhotoCrop){0};
    prepare_screen(ui);
}
