#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

if ! command -v dpkg-deb >/dev/null 2>&1; then
    printf '%s\n' 'Missing Linux packaging dependency: dpkg-deb'
    exit 1
fi

if ! python3 -c 'from PIL import Image' >/dev/null 2>&1; then
    printf '%s\n' \
        'Missing Linux packaging dependency: python3-pil' \
        'Install dependencies on Ubuntu with:' \
        '  sudo apt install python3-pil'
    exit 1
fi

arch="$(dpkg --print-architecture)"
version="$(python3 scripts/release/identity.py --field debian_version)"

deb_path="${LINUX_DEB:-}"
if [ -z "$deb_path" ]; then
    deb_path="${BUILD_DIR}/${LINUX_PACKAGE_NAME}_${version}_${arch}.deb"
fi

root="${BUILD_DIR}/deb-root"
install_dir="${root}${LINUX_INSTALL_PREFIX}"
binary=".build/${CONFIGURATION}/${LINUX_PRODUCT}"

rm -rf "$root"
mkdir -p \
    "${root}/DEBIAN" \
    "${install_dir}/lib" \
    "${root}/usr/bin" \
    "${root}/usr/share/doc/${LINUX_PACKAGE_NAME}" \
    "${root}/usr/share/applications" \
    "${root}/usr/share/icons/hicolor/256x256/apps" \
    "${root}/usr/share/pixmaps" \
    "${root}/usr/share/metainfo" \
    "${root}/usr/share/glib-2.0/schemas" \
    "${root}/etc/modprobe.d" \
    "${root}/etc/udev/rules.d"

printf '%s\n' "${AULA_RELEASE_VERSION:-$(python3 scripts/release/build-version.py)}" > "${install_dir}/version.txt"
cp -R Sources/AulaF75MaxDriver/Resources/F75 "${install_dir}/F75"
install -m 0755 "$binary" "${install_dir}/${LINUX_PRODUCT}"
# SwiftPM's native and Swift Build backends use different bundle extensions.
resources=".build/${CONFIGURATION}/${RELEASE_BASE_NAME}_AulaLinuxApp.resources"
if [ ! -d "$resources" ]; then
    resources=".build/${CONFIGURATION}/${RELEASE_BASE_NAME}_AulaLinuxApp.bundle"
fi
cp -R "$resources" "${install_dir}/"

# Bundle the Swift runtime that the Linux executable loads at startup.
# The binary depends on more than libswift* (for example libBlocksRuntime
# and libdispatch), so copy every resolved library from the Swift toolchain.
ldd "$binary" | awk '$3 ~ /\/swift\// { print $3 }' | while read -r lib; do
    if [ -n "$lib" ] && [ -f "$lib" ]; then install -m 0644 "$lib" "${install_dir}/lib/"; fi
done

printf '%s\n' \
    '#!/bin/sh' \
    "export LD_LIBRARY_PATH=\"${LINUX_INSTALL_PREFIX}/lib:\${LD_LIBRARY_PATH:-}\"" \
    "exec \"${LINUX_INSTALL_PREFIX}/${LINUX_PRODUCT}\" \"\$@\"" \
    > "${root}/usr/bin/${LINUX_PRODUCT}"
chmod 0755 "${root}/usr/bin/${LINUX_PRODUCT}"

install -m 0644 "packaging/linux/aula-f75-max-driver.desktop" "${root}/usr/share/applications/${LINUX_DESKTOP_ID}.desktop"
install -m 0644 "assets/app-icon.png" "${root}/usr/share/icons/hicolor/256x256/apps/${LINUX_DESKTOP_ID}.png"
install -m 0644 "assets/app-icon.png" "${root}/usr/share/pixmaps/${LINUX_DESKTOP_ID}.png"
appstream_metainfo="${root}/usr/share/metainfo/${LINUX_APPSTREAM_ID}.metainfo.xml"
install -m 0644 "packaging/linux/aula-f75-max-driver.metainfo.xml" "$appstream_metainfo"
install -m 0644 "packaging/linux/60-aula-f75-max.rules" "${root}/etc/udev/rules.d/"
install -m 0644 "packaging/linux/vitalyart.aula-f75-max-driver.gschema.xml" "${root}/usr/share/glib-2.0/schemas/"
install -m 0644 "Sources/AulaF75MaxDriver/Resources/F75-Credits.txt" "${root}/usr/share/doc/${LINUX_PACKAGE_NAME}/F75-Credits.txt"
install -m 0644 "LICENSE" "${root}/usr/share/doc/${LINUX_PACKAGE_NAME}/copyright"

mkdir -p "${root}/usr/libexec" "${root}/usr/lib/systemd/system" "${root}/usr/lib/modules-load.d"
"${CC:-cc}" -O2 -Wall -Wextra tools/linux/aula-battery.c -o "${root}/usr/libexec/aula-battery" -l:libsystemd.so.0
install -m 0644 packaging/linux/aula-battery.{socket,service} "${root}/usr/lib/systemd/system/"
install -m 0644 packaging/linux/aula-battery.conf "${root}/usr/lib/modules-load.d/"
install -m 0755 packaging/linux/deb-prerm "${root}/DEBIAN/prerm"

installed_size="$(du -sk "$root" | awk '{ print $1 }')"
build_date="$(date -u +%F)"
sed \
    -e "s/@PACKAGE_NAME@/${LINUX_PACKAGE_NAME}/g" \
    -e "s/@VERSION@/${version}/g" \
    -e "s/@ARCH@/${arch}/g" \
    -e "s/@INSTALLED_SIZE@/${installed_size}/g" \
    -e "s/@BUILD_DATE@/${build_date}/g" \
    "packaging/linux/deb-control.in" > "${root}/DEBIAN/control"
python3 scripts/linux/render-metainfo.py \
    "packaging/linux/aula-f75-max-driver.metainfo.xml" \
    "$appstream_metainfo" \
    "$version" \
    "$build_date"
scripts/linux/embed-deb-icon.py "${root}/DEBIAN/control" "assets/app-icon.png"

install -m 0644 "packaging/linux/aula-f75-max.conf" "${root}/etc/modprobe.d/"
install -m 0644 "packaging/linux/deb-conffiles" "${root}/DEBIAN/conffiles"

install -m 0755 "packaging/linux/deb-postinst" "${root}/DEBIAN/postinst"
install -m 0755 "packaging/linux/deb-postrm" "${root}/DEBIAN/postrm"
mkdir -p "$(dirname "$deb_path")"
dpkg-deb --build --root-owner-group "$root" "$deb_path"
printf '%s\n' "Built $deb_path"
