#include "LinuxGIFDecoder.h"
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef struct { double x, y, zoom; } PhotoCrop;
typedef struct { int x, y, side; } CropBounds;
#include "LinuxDisplayEncoding.inc"

static void check(const char *path, int expected_frames, int expected_delay) {
    for (int fit = 0; fit < 3; fit++) {
        unsigned char *bytes = NULL;
        int length = 0;
        char error[512] = {0};
        gboolean success = encode_display_image(path, fit, (PhotoCrop){0}, &bytes, &length, error, sizeof(error));
        if (!success) { fprintf(stderr, "%s: %s\n", path, error); }
        assert(success && bytes && bytes[0] == expected_frames);
        assert(length % 4096 == 0 && length >= 256 + expected_frames * 128 * 128 * 2);
        if (expected_delay >= 0) {
            for (int i = 0; i < expected_frames; i++) { assert(bytes[1 + i] == expected_delay); }
        }
        if (expected_frames == 3) {
            assert(bytes[1] == 5 && bytes[2] == 10 && bytes[3] == 15);
            assert(!memcmp(bytes + 256, bytes + 256 + 32768, 32768));
            assert(memcmp(bytes + 256, bytes + 256 + 65536, 32768));
        }
        g_free(bytes);
    }
}

int main(int argc, char **argv) {
    assert(argc >= 2);
    const char *names[] = {"repeat.gif", "return.GIF", "single.data", "limit.gif"};
    const int counts[] = {3, 4, 1, 255}, delays[] = {-1, 5, 50, 5};
    for (guint i = 0; i < G_N_ELEMENTS(names); i++) {
        char *path = g_build_filename(argv[1], names[i], NULL);
        check(path, counts[i], delays[i]);
        g_free(path);
    }
    char *path = g_build_filename(argv[1], "truncated.gif", NULL);
    unsigned char *bytes = NULL;
    int length = 0;
    char error[512] = {0};
    assert(!encode_display_image(path, 0, (PhotoCrop){0}, &bytes, &length, error, sizeof(error)));
    assert(!bytes && length == 0 && strstr(error, "GIF"));
    g_free(path);
    // A normal still image continues through GdkPixbuf and supports cropping.
    path = g_build_filename(argv[1], "still.png", NULL);
    GdkPixbuf *still = gdk_pixbuf_new(GDK_COLORSPACE_RGB, FALSE, 8, 4, 2);
    gdk_pixbuf_fill(still, 0xff0000ff);
    assert(gdk_pixbuf_save(still, path, "png", NULL, NULL));
    g_object_unref(still);
    check(path, 1, 50);
    assert(encode_display_image(path, 0, (PhotoCrop){.5, .5, 2}, &bytes, &length, error, sizeof(error)));
    assert(bytes[0] == 1);
    g_free(bytes);
    g_free(path);
    if (argc > 2) { check(argv[2], 181, 15); puts("Sample encoding: 181 frames in all fit modes."); }
    puts("GIF encoding tests passed.");
}
