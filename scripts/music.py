#!/usr/bin/env python3
# Music Assistant (https://music-assistant.io) for the shell (services/Music.qml): its API over
# a WebSocket, this device as one of its players (Sendspin, through the same address and login,
# so only the web port has to be reachable), and the current song over MPRIS for media keys.
#   music.py STATE_DIR
# STATE_DIR keeps this player's key, which is its identity on the server. Needs aiosendspin,
# sendspin and dbus-next (scripts/music-python, see nix/music-python.nix).
#
# Commands arrive on stdin, one JSON object a line; the end of stdin ends it:
#   {"cmd": "login", "url": "https://…", "token": "…", "name": "…"}   first; name: this player's,
#                                              the host name without one
#   {"cmd": "call", "id": 1, "command": "players/all", "args": {…}}   an API command
#   {"cmd": "mpris", "song": {"title", "artist", "album", "art", "length", "position",
#     "playing"}}                              what MPRIS shows, null for nothing; times in s
# Events go to stdout the same way:
#   {"event": "connected", "clock": S}         logged in; S: the server's clock minus ours
#   {"event": "disconnected", "message", "final"}   final: the login is wrong, no more tries
#   {"event": "local", "id": "…"}              this device's player is there ("": it's gone)
#   {"event": "local-error", "message"}
#   {"event": "result", "id", "result"} or {"event": "result", "id", "error"}
#   {"event": "server", "name", "object", "data"}   what happened there: players, queues, sources
#   {"event": "media", "action": "toggle" | "play" | "pause" | "next" | "previous" | "stop" |
#     "seek", "value": S}                      a media key (seek: to that second)

import asyncio
import contextlib
import inspect
import json
import logging
import os
import socket
import sys
import time
from pathlib import Path

import aiohttp

# Server events passed on.
EVENTS = {
    "player_added", "player_updated", "player_removed", "queue_added", "queue_updated",
    "queue_time_updated", "providers_updated", "music_sync_completed",
}
# Longest wait between tries to reconnect, and for an API answer.
MAX_BACKOFF, ANSWER_TIMEOUT = 30, 45


def emit(event, **data):
    print(json.dumps({"event": event, **data}), flush=True)


class LoginFailed(Exception):
    pass


class Api:
    def __init__(self, session, url, token):
        self.session, self.token = session, token
        self.url = url.replace("http", "ws", 1)
        self.ws = None
        self.last_id = 0
        self.waiting = {}
        self.ready = asyncio.Event()

    async def run(self):
        backoff = 1
        while True:
            message = "The connection was closed"
            try:
                async with self.session.ws_connect(f"{self.url}/ws", heartbeat=30, max_msg_size=0) as ws:
                    self.ws = ws
                    reader = asyncio.create_task(self.read(ws))
                    try:
                        await self.login()
                        backoff = 1
                        await reader
                    finally:
                        reader.cancel()
                        with contextlib.suppress(asyncio.CancelledError, Exception):
                            await reader
            except LoginFailed as e:
                emit("disconnected", message=str(e), final=True)
                return
            except (aiohttp.ClientError, OSError, TimeoutError, ConnectionError) as e:
                message = str(e) or "Can't reach the server"
            finally:
                self.ws = None
                self.ready.clear()
                for future, _ in self.waiting.values():
                    if not future.done():
                        future.set_exception(ConnectionError("Not connected"))
                self.waiting.clear()
            emit("disconnected", message=message, final=False)
            await asyncio.sleep(backoff)
            backoff = min(backoff * 2, MAX_BACKOFF)

    async def login(self):
        try:
            answer = await self.call("auth", {"token": self.token, "device_name": "moqs"})
        except RuntimeError as e:
            raise LoginFailed(f"Music Assistant refused the token: {e}") from e
        if not (answer or {}).get("authenticated"):
            raise LoginFailed("Music Assistant refused the token")
        # Song positions come with the server's time; half the round trip is close enough.
        clock = 0
        with contextlib.suppress(RuntimeError):
            before = time.time()
            now = await self.call("time", {})
            if isinstance(now, (int, float)):
                clock = now - (before + time.time()) / 2
        self.ready.set()
        emit("connected", clock=clock)

    async def read(self, ws):
        async for msg in ws:
            if msg.type is not aiohttp.WSMsgType.TEXT:
                continue
            data = json.loads(msg.data)
            if "event" in data:
                if data["event"] in EVENTS:
                    emit("server", name=data["event"], object=data.get("object_id"), data=data.get("data"))
                continue
            if data.get("message_id") not in self.waiting:
                continue
            future, parts = self.waiting[data["message_id"]]
            if future.done():
                continue
            if data.get("error_code") is not None:
                future.set_exception(RuntimeError(data.get("details") or f"Error {data['error_code']}"))
            elif data.get("partial"):
                parts.extend(data.get("result") or [])
            else:
                result = data.get("result")
                future.set_result(parts + (result or []) if parts else result)

    async def call(self, command, args):
        if self.ws is None or self.ws.closed:
            raise ConnectionError("Not connected")
        self.last_id += 1
        key = str(self.last_id)
        future = asyncio.get_running_loop().create_future()
        self.waiting[key] = (future, [])
        try:
            await self.ws.send_str(json.dumps({"message_id": key, "command": command, "args": args}))
            async with asyncio.timeout(ANSWER_TIMEOUT):
                return await future
        except TimeoutError as e:
            raise RuntimeError("Music Assistant didn't answer") from e
        finally:
            self.waiting.pop(key, None)


class LoggedInSession:
    """What SendspinClient connects with: Music Assistant's web port wants the login first."""

    def __init__(self, session, token):
        self.session, self.token = session, token

    async def ws_connect(self, url, **options):
        ws = await self.session.ws_connect(url, max_msg_size=0, **options)
        try:
            await ws.send_str(json.dumps({"type": "auth", "token": self.token}))
            async with asyncio.timeout(15):
                answer = await ws.receive()
            if answer.type is not aiohttp.WSMsgType.TEXT or json.loads(answer.data).get("type") != "auth_ok":
                raise ConnectionError("Music Assistant refused this player's login")
        except BaseException:
            await ws.close()
            raise
        return ws

    async def close(self):
        pass


class LocalPlayer:
    """This device as a player."""

    def __init__(self, api, session, url, token, name, state):
        self.api, self.session, self.token, self.name = api, session, token, name
        self.url = f"{url.replace('http', 'ws', 1)}/sendspin"
        self.state = state
        self.volume_file = state / "volume.json"

    async def run(self):
        # Imported here: without the audio libraries the rest still works, for other players.
        from aiosendspin.client import SendspinClient
        from aiosendspin.models.core import DeviceInfo
        from aiosendspin.models.player import ClientHelloPlayerSupport
        from aiosendspin.models.types import PlayerCommand, Roles
        from aiosendspin.noise import FileClientPairingStore, Identity, b64url_decode, b64url_encode
        from aiosendspin.noise.driver import HandshakeAbortedError
        from sendspin.audio_connector import AudioStreamHandler
        from sendspin.audio_devices import detect_supported_audio_formats

        key = self.state / "player-key"
        if key.exists():
            identity = Identity.from_private_bytes(b64url_decode(key.read_text().strip()))
        else:
            identity = Identity.generate()
            with open(os.open(key, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
                f.write(b64url_encode(identity.private_bytes))
        pairing = self.state / "pairing.json"
        try:
            store = await FileClientPairingStore.open(pairing)
        except (ValueError, TypeError, KeyError):
            # Written by a newer aiosendspin; pair() makes a new pairing.
            pairing.unlink()
            store = await FileClientPairingStore.open(pairing)

        volume = {"volume": 100, "muted": False}
        with contextlib.suppress(OSError, ValueError):
            volume.update(json.loads(self.volume_file.read_text()))

        device = find_output()
        audio = AudioStreamHandler(audio_device=device, volume=volume["volume"], muted=volume["muted"],
                                   on_volume_change=self.keep_volume)
        commands = [PlayerCommand.VOLUME, PlayerCommand.MUTE]
        options = {}
        if "output_delay_ms" in inspect.signature(SendspinClient).parameters:
            # aiosendspin 10 and later announce these apart from the hello.
            options["state_supported_commands"] = commands
        client = SendspinClient(
            identity=identity,
            client_name=self.name,
            roles=[Roles.PLAYER],
            pairing_store=store,
            session=LoggedInSession(self.session, self.token),
            # "Web Player" is how the server knows a player that belongs to this login: it's
            # paired without asking, and gone from its lists when the shell isn't running.
            device_info=DeviceInfo(product_name="Web Player", manufacturer="moqs", software_version="moqs"),
            player_support=ClientHelloPlayerSupport(
                supported_formats=detect_supported_audio_formats(device),
                buffer_capacity=16_000_000,
                supported_commands=commands,
            ),
            initial_volume=audio.volume,
            initial_muted=audio.muted,
            **options,
        )

        def on_command(payload):
            command = payload.player
            if command is None:
                return
            if command.command == PlayerCommand.VOLUME and command.volume is not None:
                audio.set_volume(command.volume, muted=audio.muted)
            elif command.command == PlayerCommand.MUTE and command.mute is not None:
                audio.set_volume(audio.volume, muted=command.mute)

        client.add_server_command_listener(on_command)
        audio.attach_client(client)
        backoff = 1
        try:
            while True:
                await self.api.ready.wait()
                gone = asyncio.Event()
                remove = client.add_disconnect_listener(gone.set)
                try:
                    await client.connect(self.url)
                    await self.pair(client, store, identity)
                    backoff = 1
                    emit("local", id=identity.peer_id)
                    await gone.wait()
                    emit("local", id="")
                except (aiohttp.ClientError, OSError, TimeoutError, RuntimeError, HandshakeAbortedError) as e:
                    emit("local-error", message=str(e) or type(e).__name__)
                finally:
                    remove()
                    await audio.handle_disconnect()
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, MAX_BACKOFF)
        finally:
            await audio.shutdown()
            await client.disconnect()

    async def pair(self, client, store, identity):
        """Pairs with the server unless that's done: it plays only to players it knows."""
        from aiosendspin.noise import pairing_token
        from aiosendspin.noise.keys import generate_psk, psk_id_for
        from aiosendspin.noise.trust_store import PairingPsk

        psk = await store.pairing_psk()
        if psk is None:
            secret = generate_psk()
            psk = PairingPsk(psk_id=psk_id_for(secret), psk=secret)
            await store.set_pairing_psk(psk)
        # Renamed in aiosendspin 10.
        encode = getattr(pairing_token, "encode_psk_token", None) or pairing_token.encode_token
        token = encode(pairing_token.PSKPairingToken(client_id=identity.peer_id, pairing_psk=psk.psk))
        await self.api.call("sendspin/pair_web_player", {"pairing_token": token})

    def keep_volume(self, volume, muted):
        with contextlib.suppress(OSError):
            self.volume_file.write_text(json.dumps({"volume": volume, "muted": muted}))


def find_output():
    """The sound server, so the sound follows the output picked in the shell."""
    from sendspin.audio_devices import resolve_audio_device

    for name in ("pipewire", "pulse", None):
        with contextlib.suppress(ValueError):
            return resolve_audio_device(name)
    raise RuntimeError("No audio output found")


class Mpris:
    """The song the shell shows, wherever it plays, for media keys and playerctl."""

    def __init__(self):
        self.bus = None
        self.player = None
        self.shown = False
        self.name = f"org.mpris.MediaPlayer2.moqs.instance{os.getpid()}"

    async def start(self):
        from dbus_next.aio import MessageBus

        root, self.player = mpris_interfaces()
        self.bus = await MessageBus().connect()
        self.bus.export("/org/mpris/MediaPlayer2", root)
        self.bus.export("/org/mpris/MediaPlayer2", self.player)

    async def show(self, song):
        if self.bus is None:
            return
        self.player.update(song)
        # On the bus only with a song, so media keys don't pick an empty player.
        if bool(song) != self.shown:
            self.shown = bool(song)
            await (self.bus.request_name(self.name) if song else self.bus.release_name(self.name))


def mpris_interfaces():
    from dbus_next import PropertyAccess, Variant
    from dbus_next.service import ServiceInterface, dbus_property, method, signal

    read = PropertyAccess.READ

    class Root(ServiceInterface):
        def __init__(self):
            super().__init__("org.mpris.MediaPlayer2")

        @dbus_property(access=read)
        def Identity(self) -> "s":
            return "Music Assistant"

        @dbus_property(access=read)
        def CanQuit(self) -> "b":
            return False

        @dbus_property(access=read)
        def CanRaise(self) -> "b":
            return False

        @dbus_property(access=read)
        def HasTrackList(self) -> "b":
            return False

        @dbus_property(access=read)
        def SupportedUriSchemes(self) -> "as":
            return []

        @dbus_property(access=read)
        def SupportedMimeTypes(self) -> "as":
            return []

        @method()
        def Quit(self):
            pass

        @method()
        def Raise(self):
            pass

    class Player(ServiceInterface):
        def __init__(self):
            super().__init__("org.mpris.MediaPlayer2.Player")
            self.song, self.at = {}, time.monotonic()

        def update(self, song):
            before = (self.PlaybackStatus, self.meta())
            expected = self.seconds()
            self.song, self.at = song or {}, time.monotonic()
            changed = {}
            if self.PlaybackStatus != before[0]:
                changed["PlaybackStatus"] = self.PlaybackStatus
            if self.meta() != before[1]:
                changed["Metadata"] = self.Metadata
            elif abs(self.seconds() - expected) > 2:
                self.Seeked()
            if changed:
                self.emit_properties_changed(changed)

        def seconds(self):
            passed = time.monotonic() - self.at if self.song.get("playing") else 0
            return (self.song.get("position") or 0) + passed

        def meta(self):
            return [self.song.get(k) for k in ("title", "artist", "album", "art", "length")]

        @dbus_property(access=read)
        def PlaybackStatus(self) -> "s":
            return "Stopped" if not self.song else "Playing" if self.song.get("playing") else "Paused"

        @dbus_property(access=read)
        def Metadata(self) -> "a{sv}":
            title, artist, album, art, length = self.meta()
            track = abs(hash((title, artist, album)))
            out = {"mpris:trackid": Variant("o", f"/moqs/track/{track}")}
            if title:
                out["xesam:title"] = Variant("s", title)
            if artist:
                out["xesam:artist"] = Variant("as", [artist])
            if album:
                out["xesam:album"] = Variant("s", album)
            if art:
                out["mpris:artUrl"] = Variant("s", art)
            if length:
                out["mpris:length"] = Variant("x", int(length * 1e6))
            return out

        @dbus_property(access=read)
        def Position(self) -> "x":
            return int(self.seconds() * 1e6)

        @dbus_property(access=read)
        def Rate(self) -> "d":
            return 1.0

        @dbus_property(access=read)
        def MinimumRate(self) -> "d":
            return 1.0

        @dbus_property(access=read)
        def MaximumRate(self) -> "d":
            return 1.0

        @dbus_property(access=read)
        def CanGoNext(self) -> "b":
            return True

        @dbus_property(access=read)
        def CanGoPrevious(self) -> "b":
            return True

        @dbus_property(access=read)
        def CanPlay(self) -> "b":
            return True

        @dbus_property(access=read)
        def CanPause(self) -> "b":
            return True

        @dbus_property(access=read)
        def CanSeek(self) -> "b":
            return True

        @dbus_property(access=read)
        def CanControl(self) -> "b":
            return True

        @method()
        def Next(self):
            emit("media", action="next")

        @method()
        def Previous(self):
            emit("media", action="previous")

        @method()
        def Pause(self):
            emit("media", action="pause")

        @method()
        def PlayPause(self):
            emit("media", action="toggle")

        @method()
        def Stop(self):
            emit("media", action="stop")

        @method()
        def Play(self):
            emit("media", action="play")

        @method()
        def Seek(self, offset: "x"):
            emit("media", action="seek", value=max(0, self.seconds() + offset / 1e6))

        @method()
        def SetPosition(self, track: "o", position: "x"):
            emit("media", action="seek", value=max(0, position / 1e6))

        @signal()
        def Seeked(self) -> "x":
            return int(self.seconds() * 1e6)

    return Root(), Player()


async def answer(api, message):
    try:
        emit("result", id=message["id"], result=await api.call(message["command"], message.get("args") or {}))
    except (RuntimeError, ConnectionError, aiohttp.ClientError) as e:
        emit("result", id=message["id"], error=str(e))


async def main(state):
    state.mkdir(parents=True, exist_ok=True, mode=0o700)
    reader = asyncio.StreamReader(limit=2**24)
    await asyncio.get_running_loop().connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin)
    tasks = set()

    def spawn(coroutine, failed=None):
        def done(task):
            tasks.discard(task)
            if not task.cancelled() and task.exception():
                logging.error("Failed", exc_info=task.exception())
                if failed:
                    emit(failed, message=str(task.exception()) or type(task.exception()).__name__)

        task = asyncio.create_task(coroutine)
        tasks.add(task)
        task.add_done_callback(done)

    mpris = Mpris()
    try:
        await mpris.start()
    except Exception:
        logging.warning("No media keys", exc_info=True)

    api = None
    async with aiohttp.ClientSession() as session:
        while line := await reader.readline():
            message = json.loads(line)
            if message["cmd"] == "login" and api is None:
                url = message["url"].rstrip("/")
                api = Api(session, url, message["token"])
                spawn(api.run())
                spawn(LocalPlayer(api, session, url, message["token"], message.get("name") or socket.gethostname(), state).run(), "local-error")
            elif message["cmd"] == "call" and api is not None:
                spawn(answer(api, message))
            elif message["cmd"] == "mpris":
                await mpris.show(message["song"])
        running = list(tasks)
        for task in running:
            task.cancel()
        await asyncio.gather(*running, return_exceptions=True)


if __name__ == "__main__":
    # What the sound shows up as in volume lists; read by PipeWire's ALSA plugin.
    os.environ.setdefault("PIPEWIRE_ALSA", '{ application.name = "Music Assistant" node.name = "moqs-music" media.name = "Music" }')
    logging.basicConfig(level=os.environ.get("MOQS_MUSIC_LOG", "ERROR"), stream=sys.stderr)
    asyncio.run(main(Path(sys.argv[1])))
