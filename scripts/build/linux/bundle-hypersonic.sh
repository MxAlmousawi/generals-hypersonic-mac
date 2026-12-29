#!/bin/bash
# Hypersonic @build Packs the Linux game with its launcher and the mod into GeneralsHypersonic-linux-x86_64.AppImage
# (one file to double-click) and GeneralsHypersonic-linux-x86_64.tar.gz (the same files, to unpack).
# HYPERSONIC_MOD_DIR: folder with Hypersonic.big (and Install_Final.bmp, mod_version.txt); without it the package has
# only the engine, unless HYPERSONIC_REQUIRE_MOD=1.
#
# Not based on GeneralsX's bundle-linux-zh.sh: that one adds the build machine's FFmpeg with everything it needs, also
# libstdc++ and libdrm. The game has FFmpeg built in, and on a newer distribution those older copies would be loaded
# instead of the ones the player's graphics driver needs.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${HERE}/../../.." && pwd)"
BUILD="${ROOT}/build/linux64-deploy"
OUTPUT="${ROOT}/GeneralsHypersonic-linux-x86_64"
# fixed versions, so that the same source always gives the same package
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage"
APPIMAGETOOL_SHA256="ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0"
RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64"
RUNTIME_SHA256="2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d"
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
APP="${STAGE}/GeneralsHypersonic"
mkdir -p "${APP}"

# without shaderc CMake only prints a note, and the game loses its pixel shaders (no surf, no cloud shadows)
if ! grep -q '^SAGE_SHADERC_LIBRARY:FILEPATH=/' "${BUILD}/CMakeCache.txt"; then
    echo "ERROR: built without shaderc; install it (libshaderc-dev), then configure and build again" >&2
    exit 1
fi

install -m 755 "${BUILD}/GeneralsMD/GeneralsXZH" "${APP}/GeneralsXZH"
install -m 755 "${HERE}/hypersonic.sh" "${APP}/hypersonic.sh"
install -m 644 "${HERE}/how-to-install.txt" "${ROOT}/LICENSE.md" "${ROOT}/resources/dxvk/dxvk.conf" "${APP}/"
python3 "${ROOT}/scripts/tooling/build_big.py" pack "${ROOT}/assets/generalsx-big" "${APP}/generalsx.big"

# loaded at run time, so ldd does not show them
cp -a "${BUILD}"/_deps/dxvk-src/lib/libdxvk_d3d[89].so* "${APP}/"
[[ -f "${BUILD}/Patches/SagePatch/libsage_patch.so" ]] && cp "${BUILD}/Patches/SagePatch/libsage_patch.so" "${APP}/"

# what the game links to, under the name it asks for; the C and C++ runtime always comes from the player's system
while read -r name path; do
    case "${name}" in
        *ld-linux*|libc.so.*|libm.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libstdc++.so.*|libgcc_s.so.*) ;;
        *) [[ "${path}" == /* ]] || { echo "ERROR: ${name} not found" >&2; exit 1; }
           echo "  + ${name}"; cp -L "${path}" "${APP}/${name}" ;;
    esac
done < <(ldd "${BUILD}/GeneralsMD/GeneralsXZH" | awk '$2 == "=>" {print $1, $3}')

MOD="${HYPERSONIC_MOD_DIR:-}"
if [[ -n "${MOD}" && -f "${MOD}/Hypersonic.big" ]]; then
    for f in Hypersonic.big Install_Final.bmp mod_version.txt; do
        [[ -f "${MOD}/${f}" ]] && install -m 644 "${MOD}/${f}" "${APP}/${f}"
    done
elif [[ "${HYPERSONIC_REQUIRE_MOD:-0}" == "1" ]]; then
    echo "ERROR: Hypersonic.big not found in '${MOD}'" >&2
    exit 1
else
    echo "WARNING: no Hypersonic.big, the package has only the engine"
fi

rm -f "${OUTPUT}.tar.gz" "${OUTPUT}.AppImage"
tar -czf "${OUTPUT}.tar.gz" -C "${STAGE}" GeneralsHypersonic

# fetch <url> <sha256> <file>
fetch() {
    curl -fsSL --retry 3 -o "$3" "$1"
    echo "$2  $3" | sha256sum -c --quiet -
}
fetch "${APPIMAGETOOL_URL}" "${APPIMAGETOOL_SHA256}" "${STAGE}/appimagetool"
fetch "${RUNTIME_URL}" "${RUNTIME_SHA256}" "${STAGE}/runtime"
chmod +x "${STAGE}/appimagetool"
ln -s hypersonic.sh "${APP}/AppRun"
install -m 644 "${ROOT}/assets/hypersonic-zh_icon.png" "${APP}/generals-hypersonic.png"
ln -s generals-hypersonic.png "${APP}/.DirIcon"
cat > "${APP}/generals-hypersonic.desktop" << 'DESKTOP'
[Desktop Entry]
Type=Application
Name=Generals Hypersonic
Comment=Zero Hour mod that adds Iran as a fourth faction
Exec=AppRun
Icon=generals-hypersonic
Categories=Game;StrategyGame;
Terminal=false
DESKTOP
# APPIMAGE_EXTRACT_AND_RUN: build machines often have no FUSE
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "${STAGE}/appimagetool" --no-appstream --runtime-file "${STAGE}/runtime" \
    "${APP}" "${OUTPUT}.AppImage"
echo "Bundle complete: ${OUTPUT}.AppImage, ${OUTPUT}.tar.gz"
