# Python for scripts/music.py, the music panel's connection and player: Sendspin (Music
# Assistant's own player protocol) and D-Bus for media keys.
{ python3 }:

python3.withPackages (p: [
  p.aiosendspin
  p.sendspin
  p.dbus-next
])
