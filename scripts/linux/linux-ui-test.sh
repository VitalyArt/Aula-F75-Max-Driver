#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
if ! command -v swiftc >/dev/null 2>&1; then
    source "${SWIFTLY_HOME_DIR:-$HOME/.local/share/swiftly}/env.sh"
fi
# An isolated config and mocked HID keep this check independent of real devices.
test_dir="$(mktemp -d /tmp/aula-ui-test.XXXXXX)"
cc -Wall -Wextra -Werror Tests/LinuxPresentation/BatteryServiceTests.c -o "$test_dir/battery-test"
"$test_dir/battery-test"
export AULA_TEST_OUTPUT="$test_dir"
export XDG_CONFIG_HOME="$test_dir/config"
export GSETTINGS_BACKEND=memory GDK_BACKEND=x11 GSK_RENDERER=cairo GTK_A11Y=none
# No service directories: tests must not activate desktop portals or user services.
cat > "$test_dir/session.conf" <<'XML'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
    <allow own="*"/>
  </policy>
</busconfig>
XML
mkdir -p "$test_dir/config"
swiftc -emit-library -emit-module -module-name AulaCore Sources/AulaCore/*.swift -o "$test_dir/libAulaCore.so" -emit-module-path "$test_dir/AulaCore.swiftmodule"
read -r -a gtk_cflags <<< "$(pkg-config --cflags gtk4 libpulse webkitgtk-6.0)"
read -r -a gtk_libs <<< "$(pkg-config --libs-only-L --libs-only-l gtk4 libpulse webkitgtk-6.0)"
cc -c -Wno-deprecated-declarations -I Sources/CAulaLinuxGTK/include "${gtk_cflags[@]}" Tests/LinuxPresentation/PresentationTests.c -o "$test_dir/ui.o"
cc -c -Wall -Wextra -Werror -I Sources/CAulaLinuxGTK "${gtk_cflags[@]}" Sources/CAulaLinuxGTK/LinuxGIFDecoder.c -o "$test_dir/gif.o"
swiftc -parse-as-library -I "$test_dir" -L "$test_dir" -lAulaCore -Xlinker -rpath -Xlinker "$test_dir" Tests/LinuxPresentation/Support.swift Sources/AulaLinuxApp/PreviewBridge.swift Sources/AulaLinuxApp/KeymapBridge.swift "$test_dir/ui.o" "$test_dir/gif.o" -lgif "${gtk_libs[@]}" -o "$test_dir/ui-test"
# Generate small deterministic fixtures without requiring Pillow.
ffmpeg -loglevel error -f lavfi -i 'testsrc=size=256x128:rate=1' -frames:v 1 "$test_dir/still.bmp"
python3 - "$test_dir/animated.gif" <<'PY'
import struct, sys
# Two 1x1 GIF frames, red then blue, with delays of 100 and 200ms.
data = b'GIF89a' + struct.pack('<HH', 1, 1) + b'\x80\x00\x00' + b'\xff\x00\x00\x00\x00\xff'
# Explicit looping keeps GdkPixbuf's last-frame delay finite on all versions.
data += b'\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00'
for color, delay in [(0, 10), (1, 20)]:
    data += b'\x21\xf9\x04\x00' + struct.pack('<H', delay) + b'\x00\x00'
    data += b'\x2c\x00\x00\x00\x00\x01\x00\x01\x00\x00'
    data += b'\x02\x02' + bytes([0x44 if color == 0 else 0x4c, 0x01]) + b'\x00'
open(sys.argv[1], 'wb').write(data + b'\x3b')
PY
if [[ "${AULA_TEST_WEBGL:-0}" == 1 ]]; then
    ln -s "$PWD/Sources/AulaF75MaxDriver/Resources/F75" "$test_dir/F75"
fi
dbus-run-session --config-file="$test_dir/session.conf" -- xvfb-run -a -s '-screen 0 1200x900x24' "$test_dir/ui-test" "$test_dir/still.bmp" "$test_dir/animated.gif"
printf 'Screenshots and test artifacts: %s\n' "$test_dir"
