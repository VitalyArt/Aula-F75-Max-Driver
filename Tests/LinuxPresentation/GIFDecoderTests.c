#include "LinuxGIFDecoder.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

typedef struct {
    const char *fixture;
    int count;
    GChecksum *checksum;
} Check;

static void pixel(GdkPixbuf *frame, int x, int y, int red, int green, int blue, int alpha) {
    const unsigned char *p = gdk_pixbuf_read_pixels(frame) + y * gdk_pixbuf_get_rowstride(frame) + x * 4;
    assert(p[0] == red && p[1] == green && p[2] == blue && p[3] == alpha);
}

static gboolean check_frame(GdkPixbuf *frame, int delay, void *context, GError **error) {
    (void)error;
    Check *check = context;
    int index = check->count++;
    g_checksum_update(check->checksum, gdk_pixbuf_read_pixels(frame), gdk_pixbuf_get_byte_length(frame));
    if (!strcmp(check->fixture, "repeat.gif")) {
        assert(delay == (index + 1) * 10);
        pixel(frame, 0, 0, index == 2 ? 0 : 255, 0, index == 2 ? 255 : 0, 255);
    } else if (!strcmp(check->fixture, "return.GIF")) {
        const int colors[][3] = {{255,0,0}, {0,0,255}, {255,0,0}, {0,255,0}};
        pixel(frame, 0, 0, colors[index][0], colors[index][1], colors[index][2], 255);
    } else if (!strcmp(check->fixture, "single.data")) {
        assert(delay == 0);
    } else if (!strcmp(check->fixture, "control-reset.gif")) {
        assert(delay == (index == 0 ? 40 : 0));
        pixel(frame, 0, 0, index == 0 ? 255 : 0, 0, 0, 255);
    } else if (!strcmp(check->fixture, "composition.gif")) {
        for (int y = 0; y < 2; y++) {
            for (int x = 0; x < 3; x++) {
                if (index == 1 && x == 1 && y == 0) { pixel(frame, x, y, 0, 255, 0, 255); }
                else if (index == 2 && x == 0 && y == 1) { pixel(frame, x, y, 0, 0, 255, 255); }
                else if (index == 3 && x == 0 && y == 1) { pixel(frame, x, y, 0, 0, 0, 255); }
                else { pixel(frame, x, y, 255, 0, 0, 255); }
            }
        }
    } else if (!strcmp(check->fixture, "transparent.gif")) {
        pixel(frame, 0, 0, 0, 0, 0, 0);
        pixel(frame, 1, 0, 255, 0, 0, 255);
    } else if (!strcmp(check->fixture, "interlace.gif")) {
        const int colors[][3] = {{0,0,255}, {0,255,0}, {255,0,0}, {0,0,255}};
        for (int y = 0; y < 4; y++) {
            for (int x = 0; x < 2; x++) { pixel(frame, x, y, colors[y][0], colors[y][1], colors[y][2], 255); }
        }
    } else if (!strcmp(check->fixture, "sample")) {
        assert(gdk_pixbuf_get_width(frame) == 500 && gdk_pixbuf_get_height(frame) == 440);
        assert(delay == 30);
    }
    return TRUE;
}

static gboolean reject_frame(GdkPixbuf *frame, int delay, void *context, GError **error) {
    (void)frame; (void)delay; (void)context;
    g_set_error_literal(error, g_quark_from_static_string("test"), 1, "Rejected frame");
    return FALSE;
}

static void run(const char *root, const char *name, int expected, int limit) {
    char *path = g_build_filename(root, name, NULL);
    Check check = {name, 0, g_checksum_new(G_CHECKSUM_SHA256)};
    GError *error = NULL;
    assert(aula_gif_is_file(path));
    gboolean success = aula_gif_decode(path, limit, check_frame, &check, &error);
    if (expected < 0) { assert(!success && error); }
    else {
        if (!success) { fprintf(stderr, "%s: %s\n", name, error ? error->message : "unknown failure"); }
        assert(success && !error && check.count == expected);
    }
    g_clear_error(&error);
    g_checksum_free(check.checksum);
    g_free(path);
}

int main(int argc, char **argv) {
    assert(argc >= 2);
    run(argv[1], "repeat.gif", 3, 255);
    run(argv[1], "return.GIF", 4, 255);
    run(argv[1], "single.data", 1, 255);
    run(argv[1], "legacy.gif", 1, 255);
    run(argv[1], "control-reset.gif", 2, 255);
    run(argv[1], "composition.gif", 4, 255);
    run(argv[1], "transparent.gif", 1, 255);
    run(argv[1], "interlace.gif", 1, 255);
    run(argv[1], "limit.gif", 255, 255);
    run(argv[1], "limit.gif", 256, 256);
    const char *invalid[] = {"bounds.gif", "large.gif", "pixels.gif", "empty.gif", "truncated.gif", "damaged.gif", "palette.gif", "no-palette.gif"};
    for (guint i = 0; i < G_N_ELEMENTS(invalid); i++) { run(argv[1], invalid[i], -1, 255); }
    char *path = g_build_filename(argv[1], "repeat.gif", NULL);
    GError *error = NULL;
    assert(!aula_gif_decode(path, 255, reject_frame, NULL, &error));
    assert(error && !strcmp(error->message, "Rejected frame"));
    g_clear_error(&error);
    g_free(path);
    assert(!aula_gif_is_file("/no/such/file.gif"));
    if (argc > 2) {
        Check check = {"sample", 0, g_checksum_new(G_CHECKSUM_SHA256)};
        assert(aula_gif_decode(argv[2], 255, check_frame, &check, &error));
        assert(!error && check.count == 181);
        printf("Sample: %d frames, SHA256 %s\n", check.count, g_checksum_get_string(check.checksum));
        g_checksum_free(check.checksum);
    }
    puts("GIF decoder tests passed.");
    return 0;
}
