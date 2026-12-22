#!/bin/bash
# GeneralsX @feature Copilot 19/03/2026 - App launcher with bundled runtime + default asset paths
# Hypersonic @bugfix (D-330) run by the app's main program (launcher.c), which becomes the game afterwards:
#   start.sh <result file> <process id of the game> [arguments of the game]
# Exported variables, the working folder and the arguments go to the result file; no result file = nothing starts.
RESULT_FILE="$1"; GAME_PID="$2"; shift 2
RESOURCES_DIR="$(cd "$(dirname "$0")" && pwd)"
CONTENTS_DIR="$(cd "${RESOURCES_DIR}/.." && pwd)"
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

# Two helpers watch the game's process. They are started from a passing shell, so they are not the game's children, and they
# must not get the app's libraries.
if [[ "${HYPERSONIC_NO_DIALOG:-0}" != "1" ]]; then
    # never close without a word: a start that ends with an error within 30 s shows where the log is
    ( (
        unset DYLD_LIBRARY_PATH DYLD_INSERT_LIBRARIES
        _n=0
        while kill -0 "${GAME_PID}" 2>/dev/null; do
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
                kill -0 "${GAME_PID}" 2>/dev/null || exit 0
            done
            { echo "[FRONT] the game is process ${GAME_PID}, in front is:"; /usr/bin/lsappinfo info "$(/usr/bin/lsappinfo front)" | head -6; } >> "${HYP_LOG}" 2>&1
        done
    ) < /dev/null > /dev/null 2>&1 & )
fi
export HYPERSONIC_LOG="${HYP_LOG}"
{
    printf '%s\0' "${PWD}" "$((${#MOD_ARGS[@]} + $#))"
    [[ ${#MOD_ARGS[@]} -gt 0 ]] && printf '%s\0' "${MOD_ARGS[@]}"
    [[ $# -gt 0 ]] && printf '%s\0' "$@"
    # bash itself writes them: a system tool would lose the DYLD_ variables
    while IFS= read -r _name; do
        [[ "${_name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && "${_name}" != "_" ]] && printf '%s=%s\0' "${_name}" "${!_name}"
    done < <(compgen -e)
} > "${RESULT_FILE}"
exit 0
