# Python for scripts/music.py, the music panel's connection and player: Sendspin (Music
# Assistant's own player protocol) and D-Bus for media keys.
{ python3 }:

python3.withPackages (p: [
  p.aiosendspin
  # Only its audio output is used. nixpkgs can have an aiosendspin newer than sendspin's
  # terminal and server parts work with, and then their tests fail the build.
  (p.sendspin.overridePythonAttrs {
    doCheck = false;
    dontCheckRuntimeDeps = true;
  })
  p.dbus-next
])
