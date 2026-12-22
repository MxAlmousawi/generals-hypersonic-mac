#!/bin/bash
# GeneralsX @build BenderAI 02/03/2026 Bundle macOS GeneralsXZH binary + dylibs into a zip archive
# Packages a self-contained .app for local distribution testing.

set -e

# GeneralsX @bugfix BenderAI 09/03/2026 Resolve repository root correctly from scripts/build/macos.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
BUILD_DIR="${PROJECT_ROOT}/build/macos-vulkan"
SDL3_LIB_DIR="${BUILD_DIR}/_deps/sdl3-build"
SDL3_IMAGE_LIB_DIR="${BUILD_DIR}/_deps/sdl3_image-build"
FONTCONFIG_ETC_DIR="${BUILD_DIR}/vcpkg_installed/arm64-osx/etc/fonts"
GAMESPY_LIB="${BUILD_DIR}/libgamespy.dylib"
# GeneralsX @bugfix BenderAI 09/03/2026 Resolve DXVK dylib paths from both install copy and Meson output to avoid stale/incomplete bundles.
DXVK_D3D8_LIB_INSTALL="${BUILD_DIR}/libdxvk_d3d8.0.dylib"
DXVK_D3D9_LIB_INSTALL="${BUILD_DIR}/libdxvk_d3d9.0.dylib"
DXVK_D3D8_LIB_MESON="${BUILD_DIR}/_deps/dxvk-build-macos/src/d3d8/libdxvk_d3d8.0.dylib"
DXVK_D3D9_LIB_MESON="${BUILD_DIR}/_deps/dxvk-build-macos/src/d3d9/libdxvk_d3d9.0.dylib"
BINARY_SRC="${BUILD_DIR}/GeneralsMD/GeneralsXZH"
DXVK_CONF_SRC="${PROJECT_ROOT}/resources/dxvk/dxvk.conf"
OUTPUT_ZIP="${PROJECT_ROOT}/macos-arm64-GeneralsHypersonic.zip"
# Hypersonic @feature (D-310) the mod files to put inside the app: a folder with Hypersonic.big, Install_Final.bmp
# (the green splash) and mod_version.txt (made by the main repo's `python tools/hypersonic.py mac`). Without it the
# app is engine-only, unless HYPERSONIC_REQUIRE_MOD=1 (CI), which then fails.
HYPERSONIC_MOD_DIR="${HYPERSONIC_MOD_DIR:-}"
HYPERSONIC_REQUIRE_MOD="${HYPERSONIC_REQUIRE_MOD:-0}"

DXVK_D3D8_LIB="${DXVK_D3D8_LIB_INSTALL}"
DXVK_D3D9_LIB="${DXVK_D3D9_LIB_INSTALL}"
if [[ ! -f "${DXVK_D3D8_LIB}" && -f "${DXVK_D3D8_LIB_MESON}" ]]; then
    DXVK_D3D8_LIB="${DXVK_D3D8_LIB_MESON}"
fi
if [[ ! -f "${DXVK_D3D9_LIB}" && -f "${DXVK_D3D9_LIB_MESON}" ]]; then
    DXVK_D3D9_LIB="${DXVK_D3D9_LIB_MESON}"
fi

# GeneralsX @bugfix Copilot 19/03/2026 Resolve @rpath/@loader_path deps while collecting external dylibs for portable bundles.
extract_rpaths() {
    local target="$1"
    otool -l "${target}" 2>/dev/null | awk '
        $1 == "cmd" && $2 == "LC_RPATH" { in_rpath = 1; next }
        in_rpath && $1 == "path" { print $2; in_rpath = 0 }
    '
}

resolve_dep_path() {
    local target="$1"
    local dep="$2"
    local executable_dir="$3"
    local loader_dir dep_name rpath candidate

    loader_dir="$(dirname "${target}")"

    if [[ "${dep}" == /* ]]; then
        [[ -f "${dep}" ]] && { echo "${dep}"; return 0; }
        return 1
    fi

    if [[ "${dep}" == @loader_path/* ]]; then
        candidate="${loader_dir}/${dep#@loader_path/}"
        [[ -f "${candidate}" ]] && { echo "${candidate}"; return 0; }
        return 1
    fi

    if [[ "${dep}" == @executable_path/* ]]; then
        candidate="${executable_dir}/${dep#@executable_path/}"
        [[ -f "${candidate}" ]] && { echo "${candidate}"; return 0; }
        return 1
    fi

    if [[ "${dep}" == @rpath/* ]]; then
        dep_name="${dep#@rpath/}"

        # GeneralsX @bugfix Copilot 24/03/2026 Resolve @rpath deps already staged in the same lib directory before scanning LC_RPATH.
        candidate="${loader_dir}/${dep_name}"
        [[ -f "${candidate}" ]] && { echo "${candidate}"; return 0; }

        while IFS= read -r rpath; do
            [[ -z "${rpath}" ]] && continue
            rpath="${rpath//@loader_path/${loader_dir}}"
            rpath="${rpath//@executable_path/${executable_dir}}"
            candidate="${rpath}/${dep_name}"
            [[ -f "${candidate}" ]] && { echo "${candidate}"; return 0; }
        done < <(extract_rpaths "${target}")

        for candidate in \
            "/opt/homebrew/lib/${dep_name}" \
            "/usr/local/lib/${dep_name}"; do
            [[ -f "${candidate}" ]] && { echo "${candidate}"; return 0; }
        done

        if command -v brew >/dev/null 2>&1; then
            local brew_prefix
            brew_prefix="$(brew --prefix 2>/dev/null || true)"
            if [[ -n "${brew_prefix}" ]]; then
                for candidate in \
                    "${brew_prefix}/lib/${dep_name}" \
                    "${brew_prefix}/opt/webp/lib/${dep_name}"; do
                    [[ -f "${candidate}" ]] && { echo "${candidate}"; return 0; }
                done
            fi
        fi
    fi

    return 1
}

collect_external_dylibs() {
    local lib_dir="$1"
    shift
    local roots=("$@")
    local executable_dir

    executable_dir="$(dirname "${roots[0]}")"

    if ! command -v otool >/dev/null 2>&1; then
        echo "WARNING: otool not available; skipping external dylib collection"
        return 0
    fi

    local pending_file processed_file
    pending_file="${STAGE_DIR}/.bundle_pending.txt"
    processed_file="${STAGE_DIR}/.bundle_processed.txt"
    : > "${pending_file}"
    : > "${processed_file}"

    local root
    for root in "${roots[@]}"; do
        if [[ -f "${root}" ]]; then
            echo "${root}" >> "${pending_file}"
        fi
    done

    while [[ -s "${pending_file}" ]]; do
        local target
        target="$(head -n 1 "${pending_file}")"
        tail -n +2 "${pending_file}" > "${pending_file}.next" && mv "${pending_file}.next" "${pending_file}"

        if grep -Fqx "${target}" "${processed_file}"; then
            continue
        fi
        echo "${target}" >> "${processed_file}"

        local dep resolved_dep
        while IFS= read -r dep; do
            [[ -z "${dep}" ]] && continue
            # Skip known system libraries based on the raw otool entry before resolution.
            if [[ "${dep}" == /System/Library/* ]] || [[ "${dep}" == /usr/lib/* ]]; then
                continue
            fi
            resolved_dep="$(resolve_dep_path "${target}" "${dep}" "${executable_dir}" || true)"
            if [[ -z "${resolved_dep}" ]]; then
                # GeneralsX @bugfix Copilot 20/03/2026 Warn when a non-system dep cannot be resolved instead of silently dropping it.
                echo "WARNING: Unable to resolve dependency '${dep}' for target '${target}'" >&2
                continue
            fi
            [[ ! -f "${resolved_dep}" ]] && continue

            local dep_name dep_dst
            dep_name="$(basename "${resolved_dep}")"
            dep_dst="${lib_dir}/${dep_name}"

            if [[ ! -f "${dep_dst}" ]]; then
                echo "  + external ${dep_name} (from ${resolved_dep})"
                # GeneralsX @bugfix Copilot 20/03/2026 Dereference symlinks so we copy the actual dylib, not a dangling symlink.
                cp -L "${resolved_dep}" "${dep_dst}"
            fi

            if ! grep -Fqx "${dep_dst}" "${processed_file}" && ! grep -Fqx "${dep_dst}" "${pending_file}"; then
                echo "${dep_dst}" >> "${pending_file}"
            fi
        done < <(otool -L "${target}" 2>/dev/null | awk 'NR>1 {print $1}')
    done
}

# Locate installed Vulkan SDK:
#  1) Prefer explicit env vars (VULKAN_SDK, then VULKAN_SDK_ROOT)
#  2) Fall back to ~/VulkanSDK/*/macOS by convention
# GeneralsX @bugfix Copilot 20/03/2026 Honor VULKAN_SDK/VULKAN_SDK_ROOT before scanning ~/VulkanSDK.
if [[ -n "${VULKAN_SDK:-}" ]] && [[ -f "${VULKAN_SDK}/lib/libvulkan.dylib" ]]; then
    VULKAN_SDK_ROOT="${VULKAN_SDK}"
elif [[ -n "${VULKAN_SDK_ROOT:-}" ]] && [[ -f "${VULKAN_SDK_ROOT}/lib/libvulkan.dylib" ]]; then
    : # pre-exported VULKAN_SDK_ROOT is valid; keep as-is
else
    VULKAN_SDK_ROOT=""
    for sdk_candidate in "${HOME}/VulkanSDK"/*/macOS; do
        if [[ -f "${sdk_candidate}/lib/libvulkan.dylib" ]]; then
            VULKAN_SDK_ROOT="${sdk_candidate}"
        fi
    done
fi

# GeneralsX @feature Copilot 19/03/2026 Produce a macOS .app bundle with internal runtime env defaults.
# Hypersonic @feature (D-310) the app is "Generals Hypersonic.app"; the binary inside is GeneralsHypersonic
APP_NAME="Generals Hypersonic"
APP_DIR_NAME="${APP_NAME}.app"
BIN_NAME="GeneralsHypersonic"
INCLUDE_EXTERNAL_DYLIBS="${GX_BUNDLE_INCLUDE_EXTERNAL_DYLIBS:-1}"

echo "Bundling ${APP_NAME} (macOS ARM64)"

# Validate binary
if [[ ! -f "${BINARY_SRC}" ]]; then
    echo "ERROR: Binary not found at ${BINARY_SRC}"
    echo "Build first: ./scripts/build/macos/build-macos-zh.sh"
    exit 1
fi
if [[ ! -s "${BINARY_SRC}" ]]; then
    echo "ERROR: Binary at ${BINARY_SRC} is empty - build may have failed"
    exit 1
fi

# Prepare temp staging directory
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT
APP_DIR="${STAGE_DIR}/${APP_DIR_NAME}"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
BIN_DIR="${RESOURCES_DIR}/bin"
LIB_DIR="${RESOURCES_DIR}/lib"
mkdir -p "${MACOS_DIR}" "${BIN_DIR}" "${LIB_DIR}"

# Info.plist
cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Generals Hypersonic</string>
    <key>CFBundleDisplayName</key>
    <string>Generals Hypersonic</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.mxalmousawi.generalshypersonic</string>
    <key>CFBundleVersion</key>
    <string>1.0.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleExecutable</key>
    <string>run.sh</string>
    <key>CFBundleIconFile</key>
    <string>hypersonic-zh_icon.png</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.strategy-games</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Hypersonic looks for your Generals and Zero Hour folders here.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>Hypersonic looks for your Generals and Zero Hour folders here.</string>
    <key>NSDesktopFolderUsageDescription</key>
    <string>Hypersonic looks for your Generals and Zero Hour folders here.</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>Hypersonic looks for your Generals and Zero Hour folders here.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Hypersonic finds and joins games on your local network.</string>
</dict>
</plist>
PLIST

echo "  Staging files to ${APP_DIR}..."

# Binary
echo "  + ${BIN_NAME}"
cp "${BINARY_SRC}" "${BIN_DIR}/${BIN_NAME}"
chmod +x "${BIN_DIR}/${BIN_NAME}"

# Icon
echo "  + Icon (hypersonic-zh_icon.png, the Iran emblem)"
cp "${PROJECT_ROOT}/assets/hypersonic-zh_icon.png" "${RESOURCES_DIR}/"

# SDL3
echo "  + libSDL3"
cp "${SDL3_LIB_DIR}"/libSDL3.0.dylib "${LIB_DIR}/"
ln -sf libSDL3.0.dylib "${LIB_DIR}/libSDL3.dylib"

echo "  + libSDL3_image"
cp "${SDL3_IMAGE_LIB_DIR}"/libSDL3_image.0.4.0.dylib "${LIB_DIR}/"
ln -sf libSDL3_image.0.4.0.dylib "${LIB_DIR}/libSDL3_image.0.dylib"
ln -sf libSDL3_image.0.4.0.dylib "${LIB_DIR}/libSDL3_image.dylib"

# GameSpy
echo "  + libgamespy"
cp "${GAMESPY_LIB}" "${LIB_DIR}/"

# DXVK
if [[ ! -f "${DXVK_D3D9_LIB}" || ! -f "${DXVK_D3D8_LIB}" ]]; then
    echo "ERROR: Required DXVK dylibs were not found in expected locations:"
    echo "  d3d9 install: ${DXVK_D3D9_LIB_INSTALL}"
    echo "  d3d8 install: ${DXVK_D3D8_LIB_INSTALL}"
    echo "  d3d9 meson:   ${DXVK_D3D9_LIB_MESON}"
    echo "  d3d8 meson:   ${DXVK_D3D8_LIB_MESON}"
    echo "Build DXVK first: cmake --build build/macos-vulkan --target dxvk_d3d8_install"
    exit 1
fi
echo "  + libdxvk_d3d9"
cp "${DXVK_D3D9_LIB}" "${LIB_DIR}/libdxvk_d3d9.0.dylib"
ln -sf libdxvk_d3d9.0.dylib "${LIB_DIR}/libdxvk_d3d9.dylib"
echo "  + libdxvk_d3d8"
cp "${DXVK_D3D8_LIB}" "${LIB_DIR}/libdxvk_d3d8.0.dylib"
ln -sf libdxvk_d3d8.0.dylib "${LIB_DIR}/libdxvk_d3d8.dylib"

# SagePatch (optional, gated by RTS_BUILD_OPTION_SAGE_PATCH at configure time).
SAGE_PATCH_LIB="${BUILD_DIR}/Patches/SagePatch/libsage_patch.dylib"
if [[ -f "${SAGE_PATCH_LIB}" ]]; then
    echo "  + libsage_patch (SagePatch QoL)"
    cp "${SAGE_PATCH_LIB}" "${LIB_DIR}/libsage_patch.dylib"
fi

if [[ "${INCLUDE_EXTERNAL_DYLIBS}" == "1" ]]; then
    echo "  + scanning for external dylibs (Homebrew/system extras)"
    collect_external_dylibs "${LIB_DIR}" \
        "${BIN_DIR}/${BIN_NAME}" \
        "${LIB_DIR}/libSDL3.0.dylib" \
        "${LIB_DIR}/libSDL3_image.0.4.0.dylib" \
        "${LIB_DIR}/libgamespy.dylib" \
        "${LIB_DIR}/libdxvk_d3d8.0.dylib" \
        "${LIB_DIR}/libdxvk_d3d9.0.dylib"
else
    echo "  + skipping external dylib scan (GX_BUNDLE_INCLUDE_EXTERNAL_DYLIBS=${INCLUDE_EXTERNAL_DYLIBS})"
fi

# Vulkan + MoltenVK
if [[ -n "${VULKAN_SDK_ROOT}" ]]; then
    echo "  + libvulkan + libMoltenVK (from ${VULKAN_SDK_ROOT})"
    cp "${VULKAN_SDK_ROOT}/lib/libvulkan.dylib" "${LIB_DIR}/"
    cp "${VULKAN_SDK_ROOT}/lib/libvulkan.1.dylib" "${LIB_DIR}/" 2>/dev/null || true
    cp "${VULKAN_SDK_ROOT}/lib/libMoltenVK.dylib" "${LIB_DIR}/"
    cat > "${RESOURCES_DIR}/MoltenVK_icd.json" <<'EOF'
{
    "file_format_version": "1.0.0",
    "ICD": {
        "library_path": "./lib/libMoltenVK.dylib",
        "api_version": "1.4.0",
        "is_portability_driver": true
    }
}
EOF
else
    # GeneralsX @build Copilot 20/03/2026 Fail bundle when Vulkan SDK is missing unless explicitly allowed.
    if [[ "${GX_ALLOW_MISSING_VULKAN_IN_BUNDLE:-0}" == "1" ]]; then
        echo "WARNING: Vulkan SDK not found at ~/VulkanSDK/*/macOS - Vulkan libs will be missing from bundle"
        echo "  GX_ALLOW_MISSING_VULKAN_IN_BUNDLE=1 set; producing bundle without Vulkan for local experiments"
        echo "  Note: This .app/.zip may be non-functional on machines without a system Vulkan/MoltenVK install."
    else
        echo "ERROR: Vulkan SDK not found at ~/VulkanSDK/*/macOS - Vulkan libs cannot be copied into bundle" >&2
        echo "  Install from: https://vulkan.lunarg.com/ and ensure VULKAN_SDK_ROOT is set," >&2
        echo "  or set GX_ALLOW_MISSING_VULKAN_IN_BUNDLE=1 to intentionally produce a non-Vulkan bundle." >&2
        exit 1
    fi
fi

# DXVK config
if [[ -f "${DXVK_CONF_SRC}" ]]; then
    echo "  + dxvk.conf"
    cp "${DXVK_CONF_SRC}" "${RESOURCES_DIR}/dxvk.conf"
else
    echo "WARNING: ${DXVK_CONF_SRC} not found - terrain shaders may fail on macOS"
fi

# GeneralsX @feature fbraz3 14/10/2026 Bundle generalsx.big archive
echo "  + generalsx.big"
GENERALSX_BIG="${BUILD_DIR}/generalsx.big"
python3 "${PROJECT_ROOT}/scripts/tooling/build_big.py" pack "${PROJECT_ROOT}/assets/generalsx-big" "${GENERALSX_BIG}"
if [[ -f "${GENERALSX_BIG}" ]]; then
    # Hypersonic @feature (D-310) next to the binary: the engine mounts it from there (BIGFileSystem::loadMods),
    # nothing is copied into the player's Zero Hour folder (D-134)
    cp "${GENERALSX_BIG}" "${BIN_DIR}/generalsx.big"
fi

# Hypersonic @feature (D-310) the mod, inside the app before the signing step below (nothing may be added after it)
if [[ -n "${HYPERSONIC_MOD_DIR}" && -f "${HYPERSONIC_MOD_DIR}/Hypersonic.big" ]]; then
    echo "  + Hypersonic.big (mod $(cat "${HYPERSONIC_MOD_DIR}/mod_version.txt" 2>/dev/null || echo unknown))"
    cp "${HYPERSONIC_MOD_DIR}/Hypersonic.big" "${BIN_DIR}/Hypersonic.big"
    if [[ -f "${HYPERSONIC_MOD_DIR}/Install_Final.bmp" ]]; then
        cp "${HYPERSONIC_MOD_DIR}/Install_Final.bmp" "${BIN_DIR}/Install_Final.bmp"
    fi
    if [[ -f "${HYPERSONIC_MOD_DIR}/mod_version.txt" ]]; then
        cp "${HYPERSONIC_MOD_DIR}/mod_version.txt" "${RESOURCES_DIR}/mod_version.txt"
    fi
elif [[ "${HYPERSONIC_REQUIRE_MOD}" == "1" ]]; then
    echo "ERROR: HYPERSONIC_REQUIRE_MOD=1 but no Hypersonic.big in HYPERSONIC_MOD_DIR='${HYPERSONIC_MOD_DIR}'" >&2
    exit 1
else
    echo "WARNING: no Hypersonic.big (HYPERSONIC_MOD_DIR unset): engine-only app"
fi

# GeneralsX @bugfix Copilot 24/03/2026 Bundle Fontconfig config so FreeType/Fontconfig font matching works in app launcher runtime.
# GeneralsX @bugfix Copilot 24/03/2026 Guard Fontconfig conf.d copy so missing directory does not break bundling under set -e.
if [[ -f "${FONTCONFIG_ETC_DIR}/fonts.conf" ]]; then
    echo "  + Fontconfig config"
    mkdir -p "${RESOURCES_DIR}/fontconfig"
    cp "${FONTCONFIG_ETC_DIR}/fonts.conf" "${RESOURCES_DIR}/fontconfig/fonts.conf"
    rm -rf "${RESOURCES_DIR}/fontconfig/conf.d"
    if [[ -d "${FONTCONFIG_ETC_DIR}/conf.d" ]]; then
        cp -R "${FONTCONFIG_ETC_DIR}/conf.d" "${RESOURCES_DIR}/fontconfig/conf.d"
    else
        echo "WARNING: ${FONTCONFIG_ETC_DIR}/conf.d not found - using default Fontconfig configuration; font matching may differ at runtime"
    fi
else
    echo "WARNING: ${FONTCONFIG_ETC_DIR}/fonts.conf not found - in-game font lookup may fail on macOS"
fi

# GeneralsX @feature felipebraz 26/09/2026 Bundle universal fonts into application resources.
mkdir -p "${RESOURCES_DIR}/fonts"
if [[ -d "${PROJECT_ROOT}/assets/fonts" ]]; then
    echo "  + Bundled fonts"
    cp "${PROJECT_ROOT}/assets/fonts"/*.ttf "${RESOURCES_DIR}/fonts/"
    cp "${PROJECT_ROOT}/assets/fonts/LICENSE.liberation" "${RESOURCES_DIR}/fonts/"
    cp "${PROJECT_ROOT}/assets/fonts/LICENSE.fontawesome" "${RESOURCES_DIR}/fonts/"
else
    echo "ERROR: ${PROJECT_ROOT}/assets/fonts directory not found - cannot bundle fonts" >&2
    exit 1
fi

# App launcher wrapper
echo "  + App launcher"
cat > "${MACOS_DIR}/run.sh" << 'WRAPPER'
#!/bin/bash
# GeneralsX @feature Copilot 19/03/2026 - App launcher with bundled runtime + default asset paths
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONTENTS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
BIN_DIR="${RESOURCES_DIR}/bin"
LIB_DIR="${RESOURCES_DIR}/lib"

export DYLD_LIBRARY_PATH="${LIB_DIR}:${BIN_DIR}:${DYLD_LIBRARY_PATH:-}"

# SagePatch (optional QoL: F11 screenshot, Scroll Lock cursor lock, Ctrl+PgUp/Dn
# brightness, Ctrl+1..5 window snap). Only loaded when the bundled dylib is
# present and SAGE_PATCH_DISABLED is not set. Also seeds the engine INI loader
# via Resources/Data/INI/GameData/SagePatch.ini.
if [[ -f "${LIB_DIR}/libsage_patch.dylib" && "${SAGE_PATCH_DISABLED:-0}" != "1" ]]; then
    if [[ -n "${DYLD_INSERT_LIBRARIES:-}" ]]; then
        export DYLD_INSERT_LIBRARIES="${LIB_DIR}/libsage_patch.dylib:${DYLD_INSERT_LIBRARIES}"
    else
        export DYLD_INSERT_LIBRARIES="${LIB_DIR}/libsage_patch.dylib"
    fi
fi

# GeneralsX @bugfix fbraz3 20/03/2026 DXVK requires this env var on non-Win32; SDL3 matches game windowing layer
export DXVK_WSI_DRIVER="SDL3"

# DXVK HUD: kept opt-in. MoltenVK on macOS 26 cannot compile DXVK's HUD
# pipeline shader (gl_DrawID / SPIR-V DrawIndex has no MSL equivalent yet).
# Defaulting it on causes the swap chain blit pipeline to fail. Users wanting
# an FPS overlay set DXVK_HUD=fps themselves.
export DXVK_HUD="${DXVK_HUD:-0}"

if [[ -f "${RESOURCES_DIR}/MoltenVK_icd.json" ]]; then
    export VK_ICD_FILENAMES="${RESOURCES_DIR}/MoltenVK_icd.json"
    # GeneralsX @bugfix fbraz3 20/03/2026 Vulkan Loader 1.3.236+ uses VK_DRIVER_FILES; keep VK_ICD_FILENAMES for older loaders
    export VK_DRIVER_FILES="${RESOURCES_DIR}/MoltenVK_icd.json"
fi

# Hypersonic @feature (D-329) find the player's game folders by itself, or ask for them in a window. Replaces GeneralsX's
# fixed ~/GeneralsX paths (still the first place that is searched). System tools must not get the app's libraries.
HYP_LOG_DIR="${HOME}/Library/Application Support/Generals Hypersonic"
HYP_LOG="${HYP_LOG_DIR}/last_start.txt"
mkdir -p "${HYP_LOG_DIR}"
for _arg in "$@"; do
    [[ "${_arg}" == "-headless" ]] && export HYPERSONIC_NO_DIALOG=1
done
_dyld_path="${DYLD_LIBRARY_PATH:-}"; _dyld_insert="${DYLD_INSERT_LIBRARIES:-}"
unset DYLD_LIBRARY_PATH DYLD_INSERT_LIBRARIES
{ date; sw_vers 2>/dev/null; uname -m; cat "${RESOURCES_DIR}/mod_version.txt" 2>/dev/null; } > "${HYP_LOG}" 2>/dev/null
source "${RESOURCES_DIR}/find-game-files.sh"
if ! hyp_find_game_files >> "${HYP_LOG}"; then
    tail -n 2 "${HYP_LOG}"
    echo "Hypersonic: the game folders were not found"
    exit 1
fi
tail -n 2 "${HYP_LOG}"
export DYLD_LIBRARY_PATH="${_dyld_path}"
[[ -n "${_dyld_insert}" ]] && export DYLD_INSERT_LIBRARIES="${_dyld_insert}"

# Backward compatibility for existing runtime readers
if [[ -z "${CNC_GENERALS_INSTALLPATH:-}" ]]; then
    export CNC_GENERALS_INSTALLPATH="${CNC_GENERALS_PATH}"
fi

if [[ -f "${RESOURCES_DIR}/dxvk.conf" ]]; then
    export DXVK_CONFIG_FILE="${RESOURCES_DIR}/dxvk.conf"
fi

# GeneralsX @bugfix Copilot 24/03/2026 Set bundled Fontconfig config path to avoid "Cannot load default config file: (null)" on macOS.
if [[ -f "${RESOURCES_DIR}/fontconfig/fonts.conf" ]]; then
    export FONTCONFIG_FILE="${RESOURCES_DIR}/fontconfig/fonts.conf"
    export FONTCONFIG_PATH="${RESOURCES_DIR}/fontconfig"
fi

# GeneralsX @bugfix felipebraz 26/09/2026 Export GX_BUNDLE_FONTS so engine resolves staged fonts when CWD changes to asset root.
if [[ -d "${RESOURCES_DIR}/fonts" ]]; then
    export GX_BUNDLE_FONTS="${RESOURCES_DIR}/fonts"
fi

# Run from the detected Zero Hour asset root when available.
if [[ -d "${CNC_GENERALS_ZH_PATH}" ]]; then
    cd "${CNC_GENERALS_ZH_PATH}"

    # Hypersonic @feature (D-310, D-134) nothing is copied into the Zero Hour folder: GeneralsX's generalsx.big stays
    # in the app next to the binary and the engine mounts it from there.

    # SagePatch INI override: the engine now auto-creates SagePatch.ini with
    # defaults in the user data directory on first run.
fi

# Hypersonic @feature (D-310) load the mod from the app with -mod (an absolute path), unless the command line names
# one; HYPERSONIC_BIG=/path/to/Hypersonic.big tries another build of the mod without a new app.
MOD_ARGS=()
_has_mod=0
for _arg in "$@"; do
    [[ "${_arg}" == "-mod" ]] && _has_mod=1
done
_mod_big="${HYPERSONIC_BIG:-${BIN_DIR}/Hypersonic.big}"
if [[ "${_has_mod}" == "0" && -f "${_mod_big}" ]]; then
    MOD_ARGS=(-mod "${_mod_big}")
fi

# Hypersonic @bugfix (D-329) the game must be the very process macOS started for this app (exec, no pipe): as a child of
# this script it is a second program that macOS may never make the active one (no Esc, no game cursors). After exec this
# script is gone, so two helpers watch the game's process ($$ stays its number). They are started from a passing shell, so they are
# not the game's children, and they must not get the app's libraries.
if [[ "${HYPERSONIC_NO_DIALOG:-0}" != "1" ]]; then
    # never close without a word: a start that ends with an error within 30 s shows where the log is
    ( (
        unset DYLD_LIBRARY_PATH DYLD_INSERT_LIBRARIES
        _n=0
        while kill -0 $$ 2>/dev/null; do
            [[ "${_n}" -ge 30 ]] && exit 0
            sleep 1; _n=$((_n + 1))
        done
        sleep 1
        grep -q "Exiting with code 0" "${HYP_LOG}" && exit 0
        _answer="$(/usr/bin/osascript -e 'activate' -e 'button returned of (display dialog "The game closed right after starting. Please send the file last_start.txt to the mod developer." with title "Generals Hypersonic" buttons {"Close", "Show File"} default button "Show File")' 2>/dev/null)"
        [[ "${_answer}" == "Show File" ]] && /usr/bin/open -R "${HYP_LOG}"
    ) < /dev/null > /dev/null 2>&1 & )
    # which program does macOS see as the active one while the game runs?
    ( (
        unset DYLD_LIBRARY_PATH DYLD_INSERT_LIBRARIES
        for _t in 20 60 180; do
            for ((_n = 0; _n < _t; _n++)); do
                sleep 1
                kill -0 $$ 2>/dev/null || exit 0
            done
            { echo "[FRONT] the game is process $$, in front is:"; /usr/bin/lsappinfo info "$(/usr/bin/lsappinfo front)" | head -6; } >> "${HYP_LOG}" 2>&1
        done
    ) < /dev/null > /dev/null 2>&1 & )
fi
exec "${BIN_DIR}/GeneralsHypersonic" "${MOD_ARGS[@]}" "$@" > >(
    grep --line-buffered -v -e "Unimplemented render state D3DRS_PATCHSEGMENTS" -e "No accelerated colorspace conversion" | tee -a "${HYP_LOG}"
) 2>&1
WRAPPER
chmod +x "${MACOS_DIR}/run.sh"
cp "${SCRIPT_DIR}/find-game-files.sh" "${RESOURCES_DIR}/find-game-files.sh"


# GeneralsX @bugfix Meeseeks 07/12/2026 Ad-hoc sign bundled dylibs, inner Mach-O binary, and .app bundle (Issue #486).
# codesign --deep skips Contents/Resources/{bin,lib}, so inner Mach-O binaries must be signed explicitly before sealing the bundle.
echo "  + Ad-hoc signing bundled libraries and binary"
while IFS= read -r -d '' dylib_path; do
    chmod u+w "${dylib_path}"
    codesign --force --sign - "${dylib_path}"
    codesign --verify --strict "${dylib_path}"
done < <(find "${LIB_DIR}" -type f -name "*.dylib" -print0)

chmod u+w "${BIN_DIR}/${BIN_NAME}"
codesign --force --sign - "${BIN_DIR}/${BIN_NAME}"
codesign --verify --strict "${BIN_DIR}/${BIN_NAME}"

codesign --force --sign - "${APP_DIR}"
codesign --verify --deep --strict "${APP_DIR}"

# Helper CLI launcher for terminal-based local tests.
echo "  + run.sh"
cat > "${STAGE_DIR}/run.sh" << 'RUNNER'
#!/bin/bash
# GeneralsX @feature Copilot 19/03/2026 Helper runner for launching the generated .app from terminal.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec "${SCRIPT_DIR}/Generals Hypersonic.app/Contents/MacOS/run.sh" "$@"
RUNNER
chmod +x "${STAGE_DIR}/run.sh"

# Create zip containing only the .app bundle directly at the root
# GeneralsX @bugfix Meeseeks 14/09/2026 Package .app directly at zip root to prevent nested folders on extract.
echo ""
echo "Creating ${OUTPUT_ZIP}..."
rm -f "${OUTPUT_ZIP}"
cp "${SCRIPT_DIR}/how-to-install.txt" "${STAGE_DIR}/How to install.txt"
(cd "${STAGE_DIR}" && zip -y -r "${OUTPUT_ZIP}" "${APP_DIR_NAME}" "How to install.txt")

echo ""
echo "Bundle complete: ${OUTPUT_ZIP}"
echo "Contents:"
unzip -l "${OUTPUT_ZIP}" | sed '1,3d;$d'
echo ""
echo "To use locally:"
echo "  1) unzip ${OUTPUT_ZIP}"
echo "  2) run: ./${APP_DIR_NAME}/Contents/MacOS/run.sh -win"
echo "  3) or open: open ${APP_DIR_NAME}"
echo ""
echo "Runtime env defaults inside app launcher:"
echo '  CNC_GENERALS_PATH=$HOME/GeneralsX/Generals'
echo '  CNC_GENERALS_ZH_PATH=$HOME/GeneralsX/GeneralsZH (fallback: $HOME/GeneralsX/GeneralsMD)'
