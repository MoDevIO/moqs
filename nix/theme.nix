# services.moqs.theme: the shell's files with a theme's laid over them.
#
# A theme is a directory, given as a path, a flake input, or a flake reference string fetched
# with builtins.fetchTree ("git+https://…", "git+file:///…", "github:owner/repo",
# "path:/…", "tarball+https://…"). Its files replace the shell's own:
#   - a theme with a theme/ folder: everything in it, mirroring the shell's layout
#     (theme/config/Theme.qml, theme/assets/…, theme/modules/bar/Clock.qml, …);
#   - otherwise its config/, modules/ and assets/ folders, so a whole fork of moqs (such as
#     hk-shell) works as a theme too. services/, shell.qml and greeter.qml stay moqs's.
# Files the theme doesn't have stay as they are, so a theme can be one file
# (config/Theme.qml) or a whole new look.
{ lib, runCommand }:

base: theme:

let
  isRef = t: builtins.isString t && builtins.match "[a-z][a-z0-9+.-]*:.*" t != null;

  src =
    if isRef theme then
      # In pure evaluation (flakes) the reference has to be locked: add ?rev=… (git) or
      # ?narHash=… (path:, tarball+), or use a flake input instead.
      (builtins.fetchTree theme).outPath
    else if builtins.isString theme && lib.hasPrefix "/" theme then
      # A plain path string: copied into the store (impure evaluation only).
      builtins.path {
        path = theme;
        name = "moqs-theme";
      }
    else
      theme;
in
if theme == null then
  base
else
  runCommand "moqs-themed" { } ''
    cp -r ${base} $out
    chmod -R u+w $out

    theme=${src}
    if [ -d "$theme/theme" ]; then
      cp -rT --no-preserve=mode "$theme/theme" $out
    else
      found=
      for dir in config modules assets; do
        if [ -d "$theme/$dir" ]; then
          cp -rT --no-preserve=mode "$theme/$dir" "$out/$dir"
          found=1
        fi
      done
      if [ -z "$found" ]; then
        echo "services.moqs.theme: $theme has no theme/, config/, modules/ or assets/ folder" >&2
        exit 1
      fi
    fi
  ''
