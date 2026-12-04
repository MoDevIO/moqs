#!/bin/sh
# Starts the shell in the theme picked in the control centre (services/Themes.qml).
#   launch.sh QUICKSHELL SHELL_DIR [LINK]
# QUICKSHELL is the quickshell (or qs) to run, SHELL_DIR the shell's own files. With LINK (a
# symlink that ~/.config/quickshell points at, as the Home Manager module sets up), LINK is
# pointed at the files to run and quickshell runs its default config, so `qs ipc call …`
# finds it without -p whatever the theme; without, it runs them with -p.
#
# The pick is kept in $XDG_STATE_HOME/moqs/theme: a theme folder's path, or nothing for the
# default. A theme's files are laid over the shell's in a copy under
# $XDG_CACHE_HOME/moqs/themes/NAME, which the shell then runs from:
#   - a theme with a theme/ folder: everything in it, mirroring the shell's layout;
#   - otherwise its config/, modules/ and assets/ folders, so a whole fork of moqs works
#     as a theme. services/, shell.qml and greeter.qml stay the shell's.
# The copy says which shell it came from (.moqs-base) and which theme it is (.moqs-theme).
# A theme's background (background.png, .jpg, .jpeg or .webp in its folder) goes in
# .moqs-background, for the shell to set as the wallpaper.
set -eu

quickshell=$1
base=$(cd "$2" && pwd -P)
link=${3:-}

# Runs the shell from DIR.
run() {
    if [ -n "$link" ]; then
        mkdir -p "$(dirname "$link")"
        ln -sfn "$1" "$link"
        exec "$quickshell"
    fi
    exec "$quickshell" -p "$1"
}

state=${XDG_STATE_HOME:-$HOME/.local/state}/moqs/theme
theme=$(head -n 1 "$state" 2>/dev/null || true)

if [ -z "$theme" ] || [ ! -d "$theme" ]; then
    run "$base"
fi

name=$(basename "$theme")
copy=${XDG_CACHE_HOME:-$HOME/.cache}/moqs/themes/$name

rm -rf "$copy"
mkdir -p "$copy"
cp -rT --no-preserve=mode "$base" "$copy"

if [ -d "$theme/theme" ]; then
    cp -rT --no-preserve=mode "$theme/theme" "$copy"
else
    for dir in config modules assets; do
        if [ -d "$theme/$dir" ]; then
            cp -rT --no-preserve=mode "$theme/$dir" "$copy/$dir"
        fi
    done
fi

# The theme's background, for the shell to set (services/Wallpaper.qml).
for bg in "$theme"/background.png "$theme"/background.jpg "$theme"/background.jpeg "$theme"/background.webp; do
    if [ -f "$bg" ]; then
        printf '%s\n' "$bg" > "$copy/.moqs-background"
        break
    fi
done

printf '%s\n' "$base" > "$copy/.moqs-base"
printf '%s\n' "$name" > "$copy/.moqs-theme"

run "$copy"
