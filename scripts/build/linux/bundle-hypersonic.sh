#!/bin/bash
# Hypersonic @build Packs the Linux game with its launcher and the mod into GeneralsHypersonic-linux-x86_64.tar.gz.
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
OUTPUT="${ROOT}/GeneralsHypersonic-linux-x86_64.tar.gz"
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

tar -czf "${OUTPUT}" -C "${STAGE}" GeneralsHypersonic
echo "Bundle complete: ${OUTPUT}"
