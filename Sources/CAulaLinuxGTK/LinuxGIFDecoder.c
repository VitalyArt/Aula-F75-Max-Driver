#include "LinuxGIFDecoder.h"

#include <gif_lib.h>
#include <stdio.h>
#include <string.h>

// Two RGBA canvases use at most 128 MiB, independently of the frame count.
#define AULA_GIF_MAX_DIMENSION 8192
#define AULA_GIF_MAX_PIXELS (16u * 1024u * 1024u)

static gboolean gif_error(GError **error, const char *message) {
    g_set_error_literal(error, g_quark_from_static_string("aula-gif-error"), 1, message);
    return FALSE;
}

gboolean aula_gif_is_file(const char *path) {
    unsigned char signature[6];
    FILE *file = fopen(path, "rb");
    if (!file) { return FALSE; }
    size_t length = fread(signature, 1, sizeof(signature), file);
    fclose(file);
    return length == sizeof(signature) &&
        (!memcmp(signature, "GIF87a", 6) || !memcmp(signature, "GIF89a", 6));
}

static void fill_rect(unsigned char *canvas, int stride, int left, int top,
    int width, int height, const unsigned char color[4]) {
    for (int y = top; y < top + height; y++) {
        for (int x = left; x < left + width; x++) {
            memcpy(canvas + y * stride + x * 4, color, 4);
        }
    }
}

static gboolean draw_row(GifFileType *gif, GifPixelType *row, unsigned char *canvas,
    int stride, int y, ColorMapObject *palette, int transparent, GError **error) {
    if (DGifGetLine(gif, row, gif->Image.Width) == GIF_ERROR) {
        return gif_error(error, "Failed to read GIF frame pixels.");
    }
    unsigned char *dest = canvas + (gif->Image.Top + y) * stride + gif->Image.Left * 4;
    for (int x = 0; x < gif->Image.Width; x++, dest += 4) {
        int index = row[x];
        if (index == transparent) { continue; }
        if (index >= palette->ColorCount) {
            return gif_error(error, "GIF frame contains an invalid palette index.");
        }
        GifColorType color = palette->Colors[index];
        dest[0] = color.Red;
        dest[1] = color.Green;
        dest[2] = color.Blue;
        dest[3] = 255;
    }
    return TRUE;
}

gboolean aula_gif_decode(const char *path, int max_frames, AulaGIFFrameCallback callback,
    void *context, GError **error) {
    int code = 0;
    GifFileType *gif = DGifOpenFileName(path, &code);
    if (!gif) { return gif_error(error, "Failed to open GIF image."); }
    gboolean success = FALSE;
    unsigned char *canvas = NULL, *previous = NULL;
    GifPixelType *row = NULL;
    int frame_count = 0;
    int width = gif->SWidth, height = gif->SHeight;
    if (max_frames <= 0 || !callback || width <= 0 || height <= 0 ||
        width > AULA_GIF_MAX_DIMENSION || height > AULA_GIF_MAX_DIMENSION ||
        (gsize)width > AULA_GIF_MAX_PIXELS / (gsize)height) {
        gif_error(error, "GIF canvas exceeds the supported size (8192 per side, 16 megapixels).");
        goto cleanup;
    }
    int stride = width * 4;
    gsize canvas_size = (gsize)stride * height;
    canvas = g_try_malloc0(canvas_size);
    row = g_try_malloc((gsize)width * sizeof(*row));
    if (!canvas || !row) {
        gif_error(error, "Failed to allocate GIF canvas.");
        goto cleanup;
    }
    unsigned char background[4] = { 0, 0, 0, 0 };
    if (gif->SColorMap && gif->SBackGroundColor >= 0 && gif->SBackGroundColor < gif->SColorMap->ColorCount) {
        GifColorType color = gif->SColorMap->Colors[gif->SBackGroundColor];
        background[0] = color.Red; background[1] = color.Green; background[2] = color.Blue;
        background[3] = 255;
    }
    GraphicsControlBlock control = { .TransparentColor = NO_TRANSPARENT_COLOR };
    while (frame_count < max_frames) {
        GifRecordType type;
        if (DGifGetRecordType(gif, &type) == GIF_ERROR) {
            gif_error(error, "GIF image is truncated or damaged.");
            goto cleanup;
        }
        if (type == TERMINATE_RECORD_TYPE) {
            if (!frame_count) { gif_error(error, "GIF image contains no frames."); goto cleanup; }
            success = TRUE;
            goto cleanup;
        }
        if (type == EXTENSION_RECORD_TYPE) {
            int extension_code;
            GifByteType *extension;
            if (DGifGetExtension(gif, &extension_code, &extension) == GIF_ERROR) {
                gif_error(error, "Failed to read GIF extension."); goto cleanup;
            }
            if (extension_code == GRAPHICS_EXT_FUNC_CODE) {
                if (!extension || DGifExtensionToGCB(extension[0], extension + 1, &control) == GIF_ERROR ||
                    control.DisposalMode > DISPOSE_PREVIOUS) {
                    gif_error(error, "Invalid GIF graphics control extension."); goto cleanup;
                }
            }
            while (extension) {
                if (DGifGetExtensionNext(gif, &extension) == GIF_ERROR) {
                    gif_error(error, "GIF extension is truncated."); goto cleanup;
                }
            }
            // A plain-text rendering block also consumes a graphics control extension.
            if (extension_code == PLAINTEXT_EXT_FUNC_CODE) {
                control = (GraphicsControlBlock){ .TransparentColor = NO_TRANSPARENT_COLOR };
            }
            continue;
        }
        if (type != IMAGE_DESC_RECORD_TYPE || DGifGetImageDesc(gif) == GIF_ERROR) {
            gif_error(error, "Failed to read GIF frame descriptor."); goto cleanup;
        }
        GifImageDesc image = gif->Image;
        if (image.Width <= 0 || image.Height <= 0 || image.Left < 0 || image.Top < 0 ||
            image.Width > width || image.Height > height ||
            image.Left > width - image.Width || image.Top > height - image.Height) {
            gif_error(error, "GIF frame lies outside its canvas."); goto cleanup;
        }
        ColorMapObject *palette = image.ColorMap ? image.ColorMap : gif->SColorMap;
        if (!palette || !palette->Colors || palette->ColorCount <= 0 ||
            (control.TransparentColor != NO_TRANSPARENT_COLOR && control.TransparentColor >= palette->ColorCount)) {
            gif_error(error, "GIF frame has an invalid color palette."); goto cleanup;
        }
        unsigned char clear[4];
        memcpy(clear, background, 4);
        if (control.TransparentColor != NO_TRANSPARENT_COLOR) { memset(clear, 0, 4); }
        if (!frame_count) { fill_rect(canvas, stride, 0, 0, width, height, clear); }
        if (control.DisposalMode == DISPOSE_PREVIOUS) {
            if (!previous) { previous = g_try_malloc(canvas_size); }
            if (!previous) { gif_error(error, "Failed to allocate GIF restore canvas."); goto cleanup; }
            memcpy(previous, canvas, canvas_size);
        }
        if (image.Interlace) {
            const int starts[] = { 0, 4, 2, 1 }, steps[] = { 8, 8, 4, 2 };
            for (int pass = 0; pass < 4; pass++) {
                for (int y = starts[pass]; y < image.Height; y += steps[pass]) {
                    if (!draw_row(gif, row, canvas, stride, y, palette, control.TransparentColor, error)) { goto cleanup; }
                }
            }
        } else {
            for (int y = 0; y < image.Height; y++) {
                if (!draw_row(gif, row, canvas, stride, y, palette, control.TransparentColor, error)) { goto cleanup; }
            }
        }
        GdkPixbuf *frame = gdk_pixbuf_new_from_data(canvas, GDK_COLORSPACE_RGB, TRUE, 8,
            width, height, stride, NULL, NULL);
        if (!frame) { gif_error(error, "Failed to allocate GIF frame."); goto cleanup; }
        gboolean accepted = callback(frame, control.DelayTime * 10, context, error);
        g_object_unref(frame);
        if (!accepted) { goto cleanup; }
        frame_count++;
        if (control.DisposalMode == DISPOSE_BACKGROUND) {
            fill_rect(canvas, stride, image.Left, image.Top, image.Width, image.Height, clear);
        } else if (control.DisposalMode == DISPOSE_PREVIOUS) {
            memcpy(canvas, previous, canvas_size);
        }
        control = (GraphicsControlBlock){ .TransparentColor = NO_TRANSPARENT_COLOR };
    }
    success = TRUE; // The device stores at most max_frames; do not decode the rest.
cleanup:
    g_free(row);
    g_free(previous);
    g_free(canvas);
    if (DGifCloseFile(gif, &code) == GIF_ERROR && success) {
        success = gif_error(error, "Failed to close GIF image.");
    }
    return success;
}
