#!/usr/bin/env bash
# Run only in a fresh ubuntu:24.04 Docker container; never installs on the host.
set -euo pipefail
if [[ ! -f /.dockerenv || "$(id -u)" != 0 || $# -lt 1 ]]; then
    echo 'Usage (inside a fresh Ubuntu 24.04 Docker container): bash check_deb_install.sh /path/app.deb [/reports]' >&2
    exit 1
fi
. /etc/os-release
if [[ "$ID" != ubuntu || "$VERSION_ID" != 24.04 ]]; then
    echo 'This installation check requires Ubuntu 24.04.' >&2
    exit 1
fi
deb_path="$(realpath "$1")"
report_dir="${2:-/tmp/aula-deb-install}"
mkdir -p "$report_dir"
# Print the relevant log if a redirected command fails, including in CI.
trap 'status=$?; for log in apt-install.log ldd.txt test-tools-install.log app-stderr.log; do if [[ -f "$report_dir/$log" ]]; then tail -n 30 "$report_dir/$log" >&2; fi; done; exit "$status"' ERR
cat /etc/os-release > "$report_dir/os-release.txt"
dpkg-query -W -f='${binary:Package}\t${Version}\n' > "$report_dir/packages-before.tsv"
export DEBIAN_FRONTEND=noninteractive
apt-get update > "$report_dir/apt-update.log" 2>&1
apt-get install -y "$deb_path" > "$report_dir/apt-install.log" 2>&1
apt-get check > "$report_dir/apt-check.log" 2>&1
dpkg --audit > "$report_dir/dpkg-audit.txt"
test ! -s "$report_dir/dpkg-audit.txt"
dpkg-query -W -f='${binary:Package}\t${Version}\t${Status}\n' \
    aula-f75-max-driver libgtk-4-1 libgif7 libhidapi-hidraw0 libpulse0 libcurl4t64 \
    > "$report_dir/app-dependencies.tsv"
dpkg-query -W -f='${binary:Package}\t${Version}\n' > "$report_dir/packages-after-install.tsv"
LD_LIBRARY_PATH=/opt/aula-f75-max-driver/lib \
    ldd /opt/aula-f75-max-driver/AulaF75MaxDriverLinux > "$report_dir/ldd.txt"
if grep 'not found' "$report_dir/ldd.txt"; then exit 1; fi
echo 'DEB installation and shared-library checks passed.'

# Install test infrastructure only after auditing the application's dependencies.
apt-get install -y --no-install-recommends xvfb xauth dbus-daemon x11-utils \
    > "$report_dir/test-tools-install.log" 2>&1
useradd --create-home --shell /bin/bash aula-install-test
chmod a+w "$report_dir"
cat > "$report_dir/launch.sh" <<'SH'
#!/bin/bash
set -euo pipefail
# Docker blocks the nested namespaces WebKitGTK needs for its D-Bus proxy.
# Limit this override to the installed app in this disposable test container.
WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1 \
    AulaF75MaxDriverLinux > "$REPORT_DIR/app-stdout.log" 2> "$REPORT_DIR/app-stderr.log" &
app_pid=$!
trap 'kill "$app_pid" 2>/dev/null || true; wait "$app_pid" 2>/dev/null || true' EXIT
for attempt in $(seq 1 30); do
    if ! kill -0 "$app_pid" 2>/dev/null; then
        cat "$REPORT_DIR/app-stderr.log"
        echo 'Application exited before showing its window.' >&2
        exit 1
    fi
    xwininfo -root -tree > "$REPORT_DIR/windows.txt"
    if grep -q 'Aula F75 Max Driver' "$REPORT_DIR/windows.txt"; then
        sleep 3
        kill -0 "$app_pid"
        echo 'PASS: installed application opened its GTK window as a normal user.'
        exit 0
    fi
    sleep 1
done
cat "$REPORT_DIR/app-stderr.log"
echo 'No application window appeared within 30 seconds.' >&2
exit 1
SH
runuser -u aula-install-test -- env REPORT_DIR="$report_dir" GIO_USE_VFS=local \
    GSETTINGS_BACKEND=memory GDK_BACKEND=x11 GSK_RENDERER=cairo GTK_A11Y=none \
    dbus-run-session -- xvfb-run -a -s '-screen 0 1280x900x24' \
    bash "$report_dir/launch.sh" | tee "$report_dir/result.txt"
