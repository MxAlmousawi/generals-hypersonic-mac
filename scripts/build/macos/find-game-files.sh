# Hypersonic @feature (D-329) finds the player's Zero Hour and Generals folders, so that nobody has to move files or
# use Terminal. Sourced by the app's run.sh; must work with the bash 3.2 of macOS.
#
# Order: CNC_GENERALS_ZH_PATH / CNC_GENERALS_PATH when set, the folders remembered from the last start, the usual
# places, Spotlight, the whole home folder, everywhere without exceptions, and at last a window that asks for the folder.
# Sets and exports both. The log says which folders macOS did not let us read (D-330).
# HYPERSONIC_NO_DIALOG=1: never opens a window (build checks).

HYP_DATA_DIR="${HOME}/Library/Application Support/Generals Hypersonic"
HYP_SAVED="${HYP_DATA_DIR}/game_folders.txt"
HYP_LIST="${HYP_DATA_DIR}/search.txt"

# hyp_has <folder> <file>: the file (any letter case) lies directly in the folder
hyp_has() {
    [[ -n "$1" && -d "$1" ]] || return 1
    [[ -n "$(find "$1/" -maxdepth 1 -iname "$2" 2>/dev/null | head -n 1)" ]]
}

hyp_is_zh() { hyp_has "$1" "INIZH.big"; }
hyp_is_gen() { hyp_has "$1" "INI.big"; }

# hyp_search_all <folder> <depth> <file>: as hyp_search, but looks inside apps (a Windows wrapper holds the game in one) and
# mods too, and takes links. For a folder the player chose.
hyp_search_all() {
    [[ -n "$1" && -d "$1" ]] || return 1
    local hit
    hit="$(find "$1/" -maxdepth "$2" -name ".Trash" -prune -o \( -type f -o -type l \) -iname "$3" -print 2>/dev/null | head -n 1)"
    [[ -n "${hit}" ]] || return 1
    hit="${hit%/*}"
    printf '%s\n' "${hit//\/\///}"
}

# hyp_blocked <folder>: it is there, but macOS does not let us look inside
hyp_blocked() { [[ -d "$1" ]] && ! ls "$1/" >/dev/null 2>&1; }

# hyp_search <folder> <depth> <file>: prints the folder of the first match (mods and the Trash are skipped)
hyp_search() {
    [[ -n "$1" && -d "$1" ]] || return 1
    local hit
    hit="$(find "$1/" -maxdepth "$2" \( -name ".Trash" -o -iname "Mods" -o -name "node_modules" -o -name "*.app" \) -prune \
        -o -type f -iname "$3" -print 2>/dev/null | head -n 1)"
    [[ -n "${hit}" ]] || return 1
    hit="${hit%/*}"
    printf '%s\n' "${hit//\/\///}"
}

hyp_spotlight() {
    command -v mdfind >/dev/null 2>&1 || return 1
    local hit
    while IFS= read -r hit; do
        case "${hit}" in */.Trash/*|*/[Mm]ods/*) continue ;; esac
        if [[ "$(basename "${hit}" | tr '[:lower:]' '[:upper:]')" == "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')" && -f "${hit}" ]]; then
            printf '%s\n' "${hit%/*}"
            return 0
        fi
    done < <(mdfind -name "$1" 2>/dev/null)
    return 1
}

# hyp_locate <file>: the usual places first (no permission question for most of them), then everything
hyp_locate() {
    local place
    for place in \
        "${HOME}/GeneralsX" \
        "${HOME}/Documents/Generals Online" \
        "${HOME}/Library/Application Support/Steam/steamapps/common" \
        "${HOME}/Games" \
        "/Applications" \
        "${HOME}/Applications"; do
        hyp_search "${place}" 4 "$1" && return 0
    done
    hyp_spotlight "$1" && return 0
    for place in "${HOME}/Documents" "${HOME}/Downloads" "${HOME}/Desktop"; do
        hyp_search "${place}" 6 "$1" && return 0
    done
    hyp_everywhere "$1"
}

# hyp_everywhere <file>: the whole home folder and other disks. One pass for both files, kept for the second call. Copies
# inside mods and apps count only when there is no other.
hyp_everywhere() {
    local place hit
    if [[ ! -f "${HYP_LIST}" ]]; then
        mkdir -p "${HYP_DATA_DIR}"
        for place in "${HOME}" "/Users/Shared" /Volumes/*; do
            # the start disk is a link in /Volumes
            [[ -d "${place}" && ! -L "${place}" ]] || continue
            find "${place}/" -maxdepth 20 \( -name ".Trash" -o -name "node_modules" \) -prune -o \( -type f -o -type l \) \
                \( -iname "INIZH.big" -o -iname "INI.big" \) -print 2>/dev/null
        done > "${HYP_LIST}"
    fi
    hit="$(grep -i "/$1\$" "${HYP_LIST}" | grep -v -i -e "/Mods/" -e "\.app/" | head -n 1)"
    [[ -n "${hit}" ]] || hit="$(grep -i "/$1\$" "${HYP_LIST}" | head -n 1)"
    [[ -n "${hit}" ]] || return 1
    hit="${hit%/*}"
    printf '%s\n' "${hit//\/\///}"
}

# Generals usually lies next to Zero Hour (or inside it: ZH_Generals)
hyp_locate_gen() {
    if [[ -n "${HYP_ZH}" ]]; then
        hyp_search "${HYP_ZH}" 2 "INI.big" && return 0
        # not the whole home folder when Zero Hour lies directly in it
        if [[ "${HYP_ZH%/*}" != "${HOME}" ]]; then
            hyp_search "${HYP_ZH%/*}" 2 "INI.big" && return 0
        fi
    fi
    hyp_locate "INI.big"
}

# hyp_ask <text>: prints the chosen folder; fails when the player quits
hyp_ask() {
    /usr/bin/osascript - "$1" <<'OSA' 2>/dev/null
on run argv
    activate
    set answer to display dialog (item 1 of argv) with title "Generals Hypersonic" buttons {"Quit", "Choose Folder"} default button "Choose Folder" cancel button "Quit"
    set picked to choose folder with prompt "Choose the folder of the game" with showing package contents
    return POSIX path of picked
end run
OSA
}

# hyp_tell_blocked <folder>: macOS refuses the folder. Terminal has its own permission, so the mod can start from there.
hyp_tell_blocked() {
    local answer command_file="${HYP_DATA_DIR}/Start Hypersonic.command"
    answer="$(/usr/bin/osascript - "$1" 2>/dev/null <<'OSA'
on run argv
    activate
    return button returned of (display dialog "macOS does not let Hypersonic read this folder:" & return & (item 1 of argv) & return & return & "Press Start with Terminal and then Allow. Or open Settings, turn the folder on for Generals Hypersonic and start the mod again." with title "Generals Hypersonic" buttons {"Quit", "Open Settings", "Start with Terminal"} default button "Start with Terminal")
end run
OSA
)"
    case "${answer}" in
        "Open Settings") /usr/bin/open "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders" ;;
        "Start with Terminal")
            printf '#!/bin/bash\nexec %q\n' "${CONTENTS_DIR}/MacOS/run.sh" > "${command_file}" && chmod +x "${command_file}" &&
                /usr/bin/open -a Terminal "${command_file}" ;;
    esac
}

hyp_find_game_files() {
    HYP_ZH="${CNC_GENERALS_ZH_PATH:-}"
    HYP_GEN="${CNC_GENERALS_PATH:-}"
    local set_by_hand=0 picked="" before text zh gen
    # a folder set by hand counts only when the game is really there
    [[ -z "${HYP_ZH}" ]] || hyp_is_zh "${HYP_ZH}" || { echo "Hypersonic: no INIZH.big in ${HYP_ZH}"; HYP_ZH=""; }
    [[ -z "${HYP_GEN}" ]] || hyp_is_gen "${HYP_GEN}" || { echo "Hypersonic: no INI.big in ${HYP_GEN}"; HYP_GEN=""; }
    [[ -n "${HYP_ZH}" ]] && set_by_hand=1

    if [[ "${set_by_hand}" == "0" && -f "${HYP_SAVED}" ]]; then
        { IFS= read -r zh; IFS= read -r gen; } < "${HYP_SAVED}"
        hyp_is_zh "${zh}" && HYP_ZH="${zh}"
        [[ -z "${HYP_GEN}" ]] && hyp_is_gen "${gen}" && HYP_GEN="${gen}"
    fi
    rm -f "${HYP_LIST}"
    [[ -n "${HYP_ZH}" ]] || HYP_ZH="$(hyp_locate "INIZH.big")"
    [[ -n "${HYP_GEN}" ]] || HYP_GEN="$(hyp_locate_gen)"
    if [[ -z "${HYP_ZH}" || -z "${HYP_GEN}" ]]; then
        for zh in "${HOME}/Documents" "${HOME}/Downloads" "${HOME}/Desktop"; do
            hyp_blocked "${zh}" && echo "Hypersonic: macOS does not let the app read ${zh}"
        done
    fi

    while [[ "${HYPERSONIC_NO_DIALOG:-0}" != "1" ]] && [[ -z "${HYP_ZH}" || -z "${HYP_GEN}" ]]; do
        if [[ -z "${HYP_ZH}" && -z "${HYP_GEN}" ]]; then
            text="I can't find Command & Conquer Generals and Zero Hour on this Mac. The mod needs your own copy of both games. Choose the folder that holds them."
        elif [[ -z "${HYP_ZH}" ]]; then
            text="I found Generals, but not Zero Hour (the folder with the file INIZH.big). Choose the Zero Hour folder."
        else
            text="I found Zero Hour, but not the original Generals (the folder with the file INI.big). Choose the Generals folder."
        fi
        [[ -z "${picked}" ]] || text="There is no game in the folder you chose:
${picked}

${text}"
        picked="$(hyp_ask "${text}")"
        [[ -n "${picked}" ]] || return 1
        [[ "${picked}" == "/" ]] || picked="${picked%/}"
        if hyp_blocked "${picked}"; then
            echo "Hypersonic: chosen folder, macOS does not let the app read it: ${picked}"
            hyp_tell_blocked "${picked}"
            return 1
        fi
        before="${HYP_ZH}|${HYP_GEN}"
        # the plain search first: it skips the copies in Mods folders
        [[ -n "${HYP_ZH}" ]] || HYP_ZH="$(hyp_search "${picked}" 5 "INIZH.big" || hyp_search_all "${picked}" 12 "INIZH.big")"
        [[ -n "${HYP_GEN}" ]] || HYP_GEN="$(hyp_search "${picked}" 5 "INI.big" || hyp_search_all "${picked}" 12 "INI.big")"
        if [[ "${before}" == "${HYP_ZH}|${HYP_GEN}" ]]; then
            echo "Hypersonic: chosen folder without the game: ${picked}; it holds:"
            ls -la "${picked}" 2>&1 | head -n 25
        else
            picked=""
        fi
    done

    echo "Hypersonic: Zero Hour folder: ${HYP_ZH:-NOT FOUND}"
    echo "Hypersonic: Generals folder: ${HYP_GEN:-NOT FOUND}"
    [[ -n "${HYP_ZH}" && -n "${HYP_GEN}" ]] || return 1
    # D-330: also remember folders set by hand (Terminal) when there is nothing good to remember yet
    if [[ "${set_by_hand}" == "1" ]]; then
        zh=""; gen=""
        [[ -f "${HYP_SAVED}" ]] && { IFS= read -r zh; IFS= read -r gen; } < "${HYP_SAVED}"
        hyp_is_zh "${zh}" && hyp_is_gen "${gen}" || set_by_hand=0
    fi
    if [[ "${set_by_hand}" == "0" ]]; then
        mkdir -p "${HYP_DATA_DIR}" && printf '%s\n%s\n' "${HYP_ZH}" "${HYP_GEN}" > "${HYP_SAVED}"
    fi
    export CNC_GENERALS_ZH_PATH="${HYP_ZH}"
    export CNC_GENERALS_PATH="${HYP_GEN}"
    return 0
}
