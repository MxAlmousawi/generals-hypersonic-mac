#!/bin/bash
# Checks find-game-files.sh with made-up home folders (run by CI on macOS with /bin/bash, also works in Git Bash).
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"; trap 'rm -rf "$T"' EXIT
FAILED=0
game() { mkdir -p "$1" "$2"; : > "$1/${3:-INIZH.big}"; : > "$2/${4:-INI.big}"; }
# check <name> <home> <expected zh> <expected gen> [env ...]; empty = must not be found
check() {
    local name="$1" home="$2" zh="$3" gen="$4" out want; shift 4
    out="$(env -u CNC_GENERALS_ZH_PATH -u CNC_GENERALS_PATH HOME="$home" HYPERSONIC_NO_DIALOG=1 "$@" /bin/bash -c \
        'mdfind() { return 0; }; . "$0"; hyp_find_game_files >/dev/null && printf "%s|%s" "$CNC_GENERALS_ZH_PATH" "$CNC_GENERALS_PATH"' "$HERE/find-game-files.sh")"
    want="$zh|$gen"; [[ -z "$zh" ]] && want=""
    if [[ "$out" == "$want" ]]; then echo "ok   $name"; else echo "FAIL $name: got '$out', expected '$want'"; FAILED=1; fi
}
Z="Command and Conquer Generals Zero Hour"; G="Command and Conquer Generals"
h="$T/x"; game "$h/GeneralsX/GeneralsZH" "$h/GeneralsX/Generals"
check "GeneralsX folders" "$h" "$h/GeneralsX/GeneralsZH" "$h/GeneralsX/Generals"
h="$T/go"; d="$h/Documents/Generals Online"; game "$d/$Z" "$d/$G"
check "Generals Online (Steam download)" "$h" "$d/$Z" "$d/$G"
check "remembered folder, second start" "$h" "$d/$Z" "$d/$G"
mv "$d" "$h/Documents/Moved games"; d="$h/Documents/Moved games"
check "game moved since the last start" "$h" "$d/$Z" "$d/$G"
h="$T/deep"; d="$h/stuff/old pc/games/C&C (2003)"; game "$d/$Z" "$d/$G" "inizh.BIG" "ini.big"
check "anywhere in the home folder, other letter case" "$h" "$d/$Z" "$d/$G"
h="$T/in"; d="$h/Games/ZH"; game "$d" "$d/ZH_Generals"
check "Generals inside Zero Hour" "$h" "$d" "$d/ZH_Generals"
h="$T/mods"; d="$h/Documents/Generals Online"; game "$d/$Z" "$d/$G"; game "$d/$Z/Mods/Other" "$d/$G/Mods/Other"; game "$h/.Trash/a" "$h/.Trash/b"
check "copies in Mods and Trash ignored" "$h" "$d/$Z" "$d/$G"
h="$T/none"; mkdir -p "$h/Documents"; check "no game at all" "$h" "" ""
h="$T/half"; mkdir -p "$h/Games/$Z"; : > "$h/Games/$Z/INIZH.big"; check "Generals missing" "$h" "" ""
h="$T/wrap"; d="$h/Applications/Generals.app/Contents/SharedSupport/prefix/drive_c/Program Files/EA Games/Command & Conquer/Generals and Zero Hour"; game "$d/$Z" "$d/$G"
check "inside a Windows wrapper app" "$h" "$d/$Z" "$d/$G"
h="$T/hand"; mkdir -p "$h"; game "$T/a b" "$T/c"
check "folders set by hand, first start" "$h" "$T/a b" "$T/c" CNC_GENERALS_ZH_PATH="$T/a b" CNC_GENERALS_PATH="$T/c"
check "remembered from the start by hand" "$h" "$T/a b" "$T/c"
check "folders set by hand win" "$T/go" "$T/a b" "$T/c" CNC_GENERALS_ZH_PATH="$T/a b" CNC_GENERALS_PATH="$T/c"
d="$T/go/Documents/Moved games"
check "wrong folders set by hand" "$T/go" "$d/$Z" "$d/$G" CNC_GENERALS_ZH_PATH="$T/none" CNC_GENERALS_PATH="$T/none"
exit $FAILED
