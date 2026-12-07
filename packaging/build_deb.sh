#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ROOT_DIR}"

VERSION=$(grep -m1 "version:" "${ROOT_DIR}/meson.build" | sed -E "s/.*'([^']+)'.*/\1/")
BUILD_DIR="${ROOT_DIR}/build-deb"
STAGE_DIR="${ROOT_DIR}/build-deb-stage"

echo "==> Building Valinor v${VERSION} (with Sulimo subproject)..."
rm -rf "${BUILD_DIR}" "${STAGE_DIR}"
meson setup "${BUILD_DIR}" --prefix=/usr --buildtype=release
ninja -C "${BUILD_DIR}"
DESTDIR="${STAGE_DIR}" ninja -C "${BUILD_DIR}" install

mkdir -p "${STAGE_DIR}/DEBIAN"
chmod 755 "${STAGE_DIR}/DEBIAN"

cat <<EOF > "${STAGE_DIR}/DEBIAN/control"
Package: valinor
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: amd64
Depends: libc6, libglib2.0-0t64 | libglib2.0-0, libgtk-4-1, libadwaita-1-0
Recommends: mesa-vulkan-drivers
Maintainer: Antonio <antux912012@users.noreply.github.com>
Homepage: https://github.com/Antux912012/Valinor
Description: Valinor Multi-Engine Desktop LLM App (powered by Sulimo)
 Pure Vala + C11 + GTK4/Libadwaita desktop LLM application (Nord UI)
 shipping Sulimo as its default zero-overhead inference engine and
 supporting external engines via lock-free SPSC shared memory IPC.
EOF

DEB_PATH="${ROOT_DIR}/valinor_${VERSION}_amd64.deb"
dpkg-deb --build --root-owner-group "${STAGE_DIR}" "${DEB_PATH}"
rm -rf "${BUILD_DIR}" "${STAGE_DIR}"
echo "==> Built ${DEB_PATH}"
