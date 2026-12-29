#!/bin/bash
# Hypersonic @feature Linux launcher: finds the player's Zero Hour and Generals folders and starts the game with the
# Hypersonic.big next to it. Nothing is copied into the game folders (as on Windows and macOS).
#
# Folders: CNC_GENERALS_ZH_PATH / CNC_GENERALS_PATH when set, the ones remembered from the last start, then the usual
# places (GeneralsX, every Steam library, ~/Games, Wine). Arguments go to the game, e.g. ./hypersonic.sh -win
# HYPERSONIC_FIND_ONLY=1: print the folders and stop (used by test-hypersonic-launcher.sh).
APP_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
DATA_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/Generals Hypersonic"
SAVED="${DATA_DIR}/game_folders.txt"

# has <folder> <file>: the file (any letter case) lies directly in the folder
has() { [[ -d "$1" && -n "$(find -L "$1/" -maxdepth 1 -type f -iname "$2" -print -quit 2>/dev/null)" ]]; }

# search <folder> <depth> <file>: prints the folder of the first match; copies inside mods do not count
search() {
    [[ -d "$1" ]] || return 1
    local hit
    hit="$(find -L "$1/" -maxdepth "$2" -iname "Mods" -prune -o -type f -iname "$3" -print -quit 2>/dev/null)"
    [[ -n "${hit}" ]] || return 1
    hit="${hit%/*}"
    printf '%s\n' "${hit//\/\///}"
}

# The "common" folder of every Steam library (native and Flatpak Steam, also on other disks)
steam_libraries() {
    local root path
    for root in "${HOME}/.local/share/Steam" "${HOME}/.steam/steam" "${HOME}/.var/app/com.valvesoftware.Steam/.local/share/Steam"; do
        [[ -d "${root}/steamapps" ]] || continue
        printf '%s\n' "${root}/steamapps/common"
        while IFS= read -r path; do
            printf '%s\n' "${path}/steamapps/common"
        done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "${root}/steamapps/libraryfolders.vdf" 2>/dev/null)
    done
}

# locate <file>
locate_game() {
    local place
    search "${HOME}/GeneralsX" 3 "$1" && return 0
    while IFS= read -r place; do
        search "${place}" 3 "$1" && return 0
    done < <(steam_libraries)
    search "${HOME}/Games" 8 "$1" && return 0
    search "${HOME}/.wine/drive_c" 6 "$1"
}

ZH="${CNC_GENERALS_ZH_PATH:-}"
GEN="${CNC_GENERALS_PATH:-}"
if [[ -f "${SAVED}" ]]; then
    { IFS= read -r saved_zh; IFS= read -r saved_gen; } < "${SAVED}"
    has "${ZH}" "INIZH.big" || ZH="${saved_zh}"
    has "${GEN}" "INI.big" || GEN="${saved_gen}"
fi
has "${ZH}" "INIZH.big" || ZH="$(locate_game "INIZH.big")"
# Generals usually lies next to Zero Hour, or inside it (ZH_Generals)
if [[ -n "${ZH}" ]] && ! has "${GEN}" "INI.big"; then
    GEN="$(search "${ZH}" 2 "INI.big" || search "${ZH%/*}" 2 "INI.big" || locate_game "INI.big")"
fi
if [[ -z "${ZH}" || -z "${GEN}" ]]; then
    missing="Zero Hour"
    [[ -n "${ZH}" ]] && missing="Generals (the base game)"
    echo "Generals Hypersonic: ${missing} was not found." >&2
    echo "Name both folders once, they are remembered:" >&2
    echo "  CNC_GENERALS_ZH_PATH=\"/path/to/Zero Hour\" CNC_GENERALS_PATH=\"/path/to/Generals\" $0" >&2
    exit 1
fi
mkdir -p "${DATA_DIR}"
printf '%s\n%s\n' "${ZH}" "${GEN}" > "${SAVED}"
echo "Hypersonic: Zero Hour folder: ${ZH}"
echo "Hypersonic: Generals folder: ${GEN}"
[[ "${HYPERSONIC_FIND_ONLY:-0}" == "1" ]] && exit 0

export CNC_GENERALS_ZH_PATH="${ZH}" CNC_GENERALS_PATH="${GEN}" CNC_GENERALS_INSTALLPATH="${GEN}/"
export LD_LIBRARY_PATH="${APP_DIR}${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
export DXVK_WSI_DRIVER="SDL3"
export DXVK_HUD="${DXVK_HUD:-0}"
[[ -f "${APP_DIR}/dxvk.conf" ]] && export DXVK_CONFIG_FILE="${DXVK_CONFIG_FILE:-${APP_DIR}/dxvk.conf}"
if [[ -f "${APP_DIR}/libsage_patch.so" && "${SAGE_PATCH_DISABLED:-0}" != "1" ]]; then
    export LD_PRELOAD="${APP_DIR}/libsage_patch.so${LD_PRELOAD:+:${LD_PRELOAD}}"
fi

cd "${ZH}" || exit 1
exec "${APP_DIR}/GeneralsXZH" "$@"
