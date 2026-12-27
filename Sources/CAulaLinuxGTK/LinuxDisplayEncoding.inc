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

typedef struct {
    unsigned char *stream;
    int fit_mode;
    int frame_count;
    char *error_buffer;
    size_t error_capacity;
} GIFEncodingContext;

static gboolean encode_gif_frame(GdkPixbuf *frame, int delay_ms, void *context, GError **error) {
    GIFEncodingContext *encoding = context;
    if (!render_pixbuf_to_frame(frame, encoding->fit_mode, encoding->stream, encoding->frame_count,
        encoding->error_buffer, encoding->error_capacity)) {
        g_set_error_literal(error, g_quark_from_static_string("aula-gif-error"), 1, encoding->error_buffer);
        return FALSE;
    }
    encoding->stream[1 + encoding->frame_count] = device_delay_byte(delay_ms);
    encoding->frame_count++;
    return TRUE;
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
    gboolean is_gif = aula_gif_is_file(path);
    GdkPixbuf *source = is_gif ? NULL : gdk_pixbuf_new_from_file(path, &error);
    if (!is_gif && !source) {
        snprintf(error_buffer, error_capacity, "Failed to load image: %s", error ? error->message : path);
        g_clear_error(&error);
        return FALSE;
    }

    const int header_length = 256;
    const int frame_bytes = 128 * 128 * 2;
    const int chunk_length = 4096;
    const int max_frames = 255;
    const int max_payload_length = header_length + max_frames * frame_bytes;
    const int max_stream_length = ((max_payload_length + chunk_length - 1) / chunk_length) * chunk_length;
    unsigned char *stream = g_try_malloc0((gsize)max_stream_length);
    if (stream == NULL) {
        g_clear_object(&source);
        snprintf(error_buffer, error_capacity, "Failed to allocate encoded display stream.");
        return FALSE;
    }

    int frame_count = 0;
    if (is_gif) {
        GIFEncodingContext encoding = { stream, fit_mode, 0, error_buffer, error_capacity };
        if (!aula_gif_decode(path, max_frames, encode_gif_frame, &encoding, &error)) {
            snprintf(error_buffer, error_capacity, "Failed to decode GIF: %s", error ? error->message : path);
            g_clear_error(&error);
            g_free(stream);
            return FALSE;
        }
        frame_count = encoding.frame_count;
    } else {
        GdkPixbuf *pixbuf = source;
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
            g_clear_object(&source);
            return FALSE;
        }
        stream[1] = 50;
        frame_count = 1;
    }

    g_clear_object(&source);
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
