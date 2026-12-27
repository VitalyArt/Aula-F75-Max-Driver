#!/usr/bin/env bash
set -euo pipefail
test_dir="$(mktemp -d /tmp/aula-gif-test.XXXXXX)"
trap 'rm -rf "$test_dir"' EXIT
python3 Tests/LinuxPresentation/gif_fixtures.py "$test_dir"
read -r -a gif_cflags <<< "$(pkg-config --cflags gdk-pixbuf-2.0)"
read -r -a gif_libs <<< "$(pkg-config --libs gdk-pixbuf-2.0)"
"${CC:-cc}" -Wall -Wextra -Werror -I Sources/CAulaLinuxGTK "${gif_cflags[@]}" \
    Sources/CAulaLinuxGTK/LinuxGIFDecoder.c Tests/LinuxPresentation/GIFDecoderTests.c \
    -o "$test_dir/gif-test" "${gif_libs[@]}" -lgif
"$test_dir/gif-test" "$test_dir" "$@"
"${CC:-cc}" -Wall -Wextra -Werror -I Sources/CAulaLinuxGTK "${gif_cflags[@]}" \
    Sources/CAulaLinuxGTK/LinuxGIFDecoder.c Tests/LinuxPresentation/GIFEncodingTests.c \
    -o "$test_dir/encoding-test" "${gif_libs[@]}" -lgif -lm
GIO_USE_VFS=local dbus-run-session -- "$test_dir/encoding-test" "$test_dir" "$@"
