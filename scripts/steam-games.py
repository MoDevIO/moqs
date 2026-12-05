#!/usr/bin/env python3
# Prints the installed Steam games as JSON, for the games menu (services/Games.qml):
#   [{ "id", "name", "lastPlayed" (seconds), "capsule", "hero", "logo", "header" }]
# The pictures are paths into Steam's library cache, "" where Steam hasn't fetched one.
# Steam's own tools (Proton, the runtimes, redistributables) are left out.

import json
import os
import re
import sys

HOME = os.path.expanduser("~")
ROOTS = [
    os.path.join(HOME, ".local/share/Steam"),
    os.path.join(HOME, ".steam/steam"),
    os.path.join(HOME, ".var/app/com.valvesoftware.Steam/.local/share/Steam"),
]
TOOLS = re.compile(r"^(Proton|Steam Linux Runtime|Steamworks Common|Steam Audio|SteamVR)", re.I)
FIELD = re.compile(r'^\s*"(\w+)"\s+"((?:[^"\\]|\\.)*)"', re.M)
# Picture names in the cache, newer layout (in a hashed folder) and older (flat).
PICTURES = {
    "capsule": ("library_capsule.jpg", "library_600x900.jpg", "library_600x900_2x.jpg"),
    "hero": ("library_hero.jpg",),
    "logo": ("logo.png",),
    "header": ("header.jpg", "library_header.jpg"),
}


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def pictures(root, appid):
    cache = os.path.join(root, "appcache/librarycache")
    found = {}
    folder = os.path.join(cache, appid)
    for dirpath, _, files in os.walk(folder):
        for kind, names in PICTURES.items():
            for name in names:
                if name in files and kind not in found:
                    found[kind] = os.path.join(dirpath, name)
    for kind, names in PICTURES.items():
        for name in names:
            flat = os.path.join(cache, f"{appid}_{name}")
            if kind not in found and os.path.exists(flat):
                found[kind] = flat
    return {kind: found.get(kind, "") for kind in PICTURES}


def main():
    games = {}
    seen_roots = set()
    for root in ROOTS:
        real = os.path.realpath(root)
        if real in seen_roots or not os.path.isdir(real):
            continue
        seen_roots.add(real)
        libraries = {os.path.join(real, "steamapps")}
        for path in re.findall(r'"path"\s+"([^"]+)"', read(os.path.join(real, "steamapps/libraryfolders.vdf"))):
            libraries.add(os.path.join(path.replace("\\\\", "\\"), "steamapps"))
        for lib in libraries:
            try:
                names = os.listdir(lib)
            except OSError:
                continue
            for name in names:
                if not (name.startswith("appmanifest_") and name.endswith(".acf")):
                    continue
                fields = dict(FIELD.findall(read(os.path.join(lib, name))))
                appid, title = fields.get("appid", ""), fields.get("name", "")
                if not appid or not title or TOOLS.match(title):
                    continue
                # Bit 4 is "fully installed"; a game still downloading isn't playable yet.
                if not int(fields.get("StateFlags", "0") or 0) & 4:
                    continue
                last = int(fields.get("LastPlayed", "0") or 0)
                if appid in games and games[appid]["lastPlayed"] >= last:
                    continue
                games[appid] = {"id": appid, "name": title, "lastPlayed": last, **pictures(real, appid)}
    json.dump(list(games.values()), sys.stdout)


if __name__ == "__main__":
    main()
