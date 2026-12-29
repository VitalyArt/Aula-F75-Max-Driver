#!/usr/bin/env bash
set -euo pipefail

if ! command -v pkg-config >/dev/null 2>&1; then
    printf '%s\n' \
        'Missing Linux build dependency: pkg-config' \
        'Install dependencies on Ubuntu with:' \
        '  sudo apt install libgtk-4-dev libwebkitgtk-6.0-dev libgif-dev libhidapi-dev libpulse-dev pkg-config' \
        'Install dependencies on Fedora with:' \
        '  sudo dnf install gtk4-devel webkitgtk6.0-devel giflib-devel hidapi-devel pulseaudio-libs-devel pkgconf-pkg-config'
    exit 1
fi

# giflib does not ship a pkg-config file on every supported distribution.
if ! printf '#include <gif_lib.h>\nint main(void) { int error; return DGifOpenFileName("", &error) != 0; }\n' | \
    "${CC:-cc}" -x c - -lgif -o /dev/null 2>/dev/null; then
    printf '%s\n' \
        'Missing Linux build dependency: giflib headers or library' \
        'Install on Ubuntu with: sudo apt install libgif-dev' \
        'Install on Fedora/Nobara with: sudo dnf install giflib-devel'
    exit 1
fi

if ! pkg-config --exists gtk4 webkitgtk-6.0 hidapi-hidraw libpulse; then
    printf '%s\n' \
        'Missing Linux build dependencies: GTK4, HIDAPI or PulseAudio development files' \
        'Install dependencies on Ubuntu with:' \
        '  sudo apt install libgtk-4-dev libwebkitgtk-6.0-dev libgif-dev libhidapi-dev libpulse-dev pkg-config' \
        'Install dependencies on Fedora with:' \
        '  sudo dnf install gtk4-devel webkitgtk6.0-devel giflib-devel hidapi-devel pulseaudio-libs-devel pkgconf-pkg-config'
    exit 1
fi
