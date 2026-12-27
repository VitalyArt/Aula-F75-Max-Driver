#ifndef AULA_LINUX_GIF_DECODER_H
#define AULA_LINUX_GIF_DECODER_H

#include <gdk-pixbuf/gdk-pixbuf.h>

// The callback borrows the composited frame until it returns.
typedef gboolean (*AulaGIFFrameCallback)(GdkPixbuf *frame, int delay_ms, void *context, GError **error);

gboolean aula_gif_is_file(const char *path);
gboolean aula_gif_decode(const char *path, int max_frames, AulaGIFFrameCallback callback,
    void *context, GError **error);

#endif
