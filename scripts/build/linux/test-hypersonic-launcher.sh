#!/bin/bash
# Checks how hypersonic.sh finds the game, with made-up home folders (run by CI).
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAILED=0
game() { mkdir -p "$1" "$2"; : > "$1/${3:-INIZH.big}"; : > "$2/${4:-INI.big}"; }
# check <name> <home> <expected zh> <expected gen> [env ...]; empty = must not be found
check() {
    local name="$1" home="$2" want="" out; [[ -n "$3" ]] && want="Hypersonic: Zero Hour folder: $3|Hypersonic: Generals folder: $4"; shift 4
    out="$(env -u CNC_GENERALS_ZH_PATH -u CNC_GENERALS_PATH -u XDG_DATA_HOME HOME="$home" HYPERSONIC_FIND_ONLY=1 HYPERSONIC_NO_DIALOG=1 "$@" \
        bash "$HERE/hypersonic.sh" 2>/dev/null </dev/null | paste -sd '|')"
    if [[ "$out" == "$want" ]]; then echo "ok   $name"; else echo "FAIL $name: got '$out', expected '$want'"; FAILED=1; fi
}
Z="Command & Conquer Generals - Zero Hour"; G="Command and Conquer Generals"
h="$T/gx"; game "$h/GeneralsX/GeneralsZH" "$h/GeneralsX/Generals"
check "GeneralsX folders" "$h" "$h/GeneralsX/GeneralsZH" "$h/GeneralsX/Generals"
h="$T/steam"; d="$h/.local/share/Steam/steamapps/common"; game "$d/$Z" "$d/$G"; game "$d/$Z/Mods/Other" "$d/$G/Mods/Other"
check "Steam, copies in Mods ignored" "$h" "$d/$Z" "$d/$G"
check "remembered folders" "$h" "$d/$Z" "$d/$G"
mv "$d/$Z" "$d/Moved"; check "moved since the last start" "$h" "$d/Moved" "$d/$G"
h="$T/lib"; d="$T/second disk/steamapps/common"; game "$d/$Z" "$d/$G"; mkdir -p "$h/.local/share/Steam/steamapps"
printf '"libraryfolders"\n{\n\t"1"\n\t{\n\t\t"path"\t\t"%s"\n\t}\n}\n' "$T/second disk" > "$h/.local/share/Steam/steamapps/libraryfolders.vdf"
check "Steam library on another disk" "$h" "$d/$Z" "$d/$G"
h="$T/case"; d="$h/Games/Old PC"; game "$d/ZH" "$d/ZH/ZH_Generals" "inizh.BIG" "ini.big"
check "Generals inside Zero Hour, other letter case" "$h" "$d/ZH" "$d/ZH/ZH_Generals"
h="$T/none"; mkdir -p "$h"; check "no game" "$h" "" ""
h="$T/half"; mkdir -p "$h/Games/ZH"; : > "$h/Games/ZH/INIZH.big"; check "Generals missing" "$h" "" ""
h="$T/hand"; mkdir -p "$h"; game "$T/a b" "$T/c"
check "folders set by hand" "$h" "$T/a b" "$T/c" CNC_GENERALS_ZH_PATH="$T/a b" CNC_GENERALS_PATH="$T/c"
check "remembered from the start by hand" "$h" "$T/a b" "$T/c"
# the window that asks, with a stand-in for zenity: "picks" the lines of $PICKS one after the other
mkdir -p "$T/bin"; cat > "$T/bin/zenity" << 'Z'
#!/bin/bash
[[ "$1" == "--file-selection" ]] || exit 0
line="$(head -n 1 "$PICKS")"; sed -i 1d "$PICKS"
[[ -n "$line" ]] && printf '%s\n' "$line"
Z
chmod +x "$T/bin/zenity"
ask() { check "$@" HYPERSONIC_NO_DIALOG=0 DISPLAY=:made-up PATH="$T/bin:$PATH" PICKS="$T/picks"; }
game "$T/disk/zh" "$T/disk/gen"
h="$T/ask"; mkdir -p "$h"; printf '%s\n' "$T/none" "$T/disk/zh" "$T/disk/gen" > "$T/picks"
ask "window: a wrong folder, then the right ones" "$h" "$T/disk/zh" "$T/disk/gen"
h="$T/quit"; mkdir -p "$h"; : > "$T/picks"; ask "window: cancelled" "$h" "" ""
exit $FAILED
