#!/usr/bin/env python3
# LocalSend (https://localsend.org, protocol v2.2) for the shell (services/LocalSend.qml):
# finds devices on the local network, sends files and text to them and receives theirs.
#   localsend.py NAME DOWNLOAD_DIR STATE_DIR
# NAME is what others see ("" for the host name). STATE_DIR keeps this device's certificate,
# whose hash is its identity; openssl makes it once (scripts/openssl if there, or on PATH).
#
# Commands arrive on stdin, one JSON object a line; the end of stdin ends it:
#   {"cmd": "receive", "on": true}             be visible and take files, after asking
#   {"cmd": "browse", "on": true}              look for devices
#   {"cmd": "answer", "id": "…", "accept": true}   the answer to a "request"
#   {"cmd": "send", "to": DEVICE, "files": ["/path", …], "text": "…"}   files, or else text
# Events go to stdout the same way:
#   {"event": "devices", "devices": [{"id", "name", "addr", "port", "protocol", "type"}]}
#   {"event": "request", "id", "sender", "files": [NAME, …], "size": BYTES}
#   {"event": "withdrawn", "id"}               the request is over without an answer
#   {"event": "received", "sender", "files": [PATH, …], "missing": N}
#   {"event": "text", "sender", "text"}
#   {"event": "accepted"} {"event": "progress", "sent", "total"}
#   {"event": "sent", "result": "delivered" | "declined" | "failed", "detail"}
#   {"event": "error", "message"}

import hashlib
import hmac
import http.client
import json
import mimetypes
import os
import re
import secrets
import select
import shutil
import signal
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit

GROUP, PORT = "224.0.0.167", 53317
API = "/api/localsend/v2"
CHUNK = 256 * 1024
# Seconds a device stays listed after it was last heard; it's asked every ANNOUNCE_EVERY.
DEVICE_TTL, ANNOUNCE_EVERY = 12, 3
# How long someone gets to accept: us, and the other side.
ANSWER_TIMEOUT, ACCEPT_TIMEOUT = 60, 90
# A transfer without a byte for this long is over.
IDLE_TIMEOUT = 30
SMALL_BODY, FILE_LIST_BODY = 64 * 1024, 16 * 1024 * 1024
MAX_FILES = 10000
# Longer texts are taken as a file.
MAX_TEXT = 100_000

# Control characters, and the ones that reverse text to disguise a name.
UNPRINTABLE = re.compile("[\x00-\x1f\x7f-\x9f\u200e\u200f\u2028-\u202e\u2066-\u2069]")

emit_lock = threading.Lock()


def emit(event, **data):
    with emit_lock:
        print(json.dumps({"event": event, **data}), flush=True)


class Refused(Exception):
    """An HTTP error to answer a request with."""

    def __init__(self, status, message):
        super().__init__(message)
        self.status, self.message = status, message


class SendFailed(Exception):
    pass


def clean(text, limit=100):
    return UNPRINTABLE.sub("", str(text)).strip()[:limit]


def clean_path(name):
    """A received file's name as a relative path: folders are kept, ways out of them aren't."""
    parts = []
    for part in str(name).replace("\\", "/").split("/"):
        part = UNPRINTABLE.sub("", part).strip()
        if part in ("", ".", ".."):
            continue
        # File systems take 255 bytes; leave room for " (2)".
        stem, ext = os.path.splitext(part)
        ext = ext if len(ext.encode()) <= 20 else ""
        stem = part[: len(part) - len(ext)] if ext else part
        stem = stem.encode()[: 200 - len(ext.encode())].decode(errors="ignore")
        parts.append(stem + ext)
    return "/".join(parts) or "file"


# This device


def make_certificate(state_dir):
    """The certificate and key in state_dir, made if they aren't there, and the hash."""
    cert, key = state_dir / "cert.pem", state_dir / "key.pem"
    if not (cert.exists() and key.exists()):
        state_dir.mkdir(parents=True, exist_ok=True)
        openssl = Path(__file__).parent / "openssl"
        openssl = str(openssl) if openssl.exists() else shutil.which("openssl")
        if not openssl:
            raise RuntimeError("LocalSend needs openssl")
        # mkdtemp's folder, and so the key while it's written, is only ours.
        tmp = Path(tempfile.mkdtemp(dir=state_dir))
        try:
            config = tmp / "openssl.cnf"
            config.write_text(
                "[req]\ndistinguished_name = dn\nx509_extensions = ext\nprompt = no\n"
                "[dn]\nCN = LocalSend User\n[ext]\nbasicConstraints = CA:FALSE\n"
            )
            made = subprocess.run(
                [openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256"]
                + ["-days", "3650", "-config", str(config)]
                + ["-keyout", str(tmp / "key.pem"), "-out", str(tmp / "cert.pem")],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
            )
            if made.returncode:
                raise RuntimeError(f"openssl: {made.stderr.strip().splitlines()[-1:]}")
            os.chmod(tmp / "key.pem", 0o600)
            os.replace(tmp / "key.pem", key)
            os.replace(tmp / "cert.pem", cert)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    der = ssl.PEM_cert_to_DER_cert(cert.read_text())
    return str(cert), str(key), hashlib.sha256(der).hexdigest().upper()


class LocalSend:
    def __init__(self, name, downloads, state_dir):
        self.name = clean(name) or socket.gethostname()
        self.downloads = Path(downloads)
        cert, key, self.fingerprint = make_certificate(Path(state_dir))

        self.server_tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.server_tls.load_cert_chain(cert, key)
        # Everyone's certificate is self-signed: its hash is compared instead (connect()).
        # Ours goes along, as the official app only takes files from who shows one.
        self.client_tls = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        self.client_tls.check_hostname = False
        self.client_tls.verify_mode = ssl.CERT_NONE
        self.client_tls.load_cert_chain(cert, key)

        self.lock = threading.RLock()
        self.receiving = False
        self.browsing = False
        self.announce_left = 0  # announcements still to send when not browsing
        self.next_announce = 0
        self.wake = threading.Event()  # has tick() look at once
        self.devices = {}  # fingerprint -> device, with "seen"
        self.listed = []
        self.answered = {}  # address -> when we last answered its announcement
        self.pending = None  # the request being asked about
        self.session = None  # the transfer coming in
        self.sending = False
        self.unfinished = set()  # files being written, removed when we're stopped

        self.server = self.start_server()
        self.port = self.server.server_address[1]
        self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        # Shared with the LocalSend app, should it run as well.
        self.udp.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.udp.bind(("", PORT))

        for work in (self.server.serve_forever, self.listen, self.tick):
            threading.Thread(target=work, daemon=True).start()

    def start_server(self):
        # Another port is fine if the usual one is taken: it's part of the announcement.
        for port in [*range(PORT, PORT + 10), 0]:
            try:
                return Server(("", port), self)
            except OSError:
                if port == 0:
                    raise

    def info(self, **extra):
        return {
            "alias": self.name,
            "version": "2.2",
            "deviceModel": "Linux",
            "deviceType": "desktop",
            "fingerprint": self.fingerprint,
            "port": self.port,
            "protocol": "https",
            "download": False,
            **extra,
        }

    # Discovery

    def join(self):
        """Listens on every network; returns them as struct ip_mreqn."""
        # The group, our own address (any) and the interface.
        group = socket.inet_aton(GROUP) + bytes(4)
        networks = [group + struct.pack("=i", index) for index, _ in socket.if_nameindex()]
        for mreqn in networks:
            try:
                # Networks come and go, so join each time; joined already is an error.
                self.udp.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreqn)
            except OSError:
                pass
        return networks

    def multicast(self, announce):
        """Tells every network about us; with announce, the devices there answer."""
        message = json.dumps(self.info(announce=announce)).encode()
        for mreqn in self.join():
            try:
                self.udp.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, mreqn)
                self.udp.sendto(message, (GROUP, PORT))
            except OSError:
                pass

    def listen(self):
        while True:
            data, (addr, _) = self.udp.recvfrom(65536)
            try:
                message = json.loads(data)
                known = self.heard(addr, message)
            except (ValueError, AttributeError):
                continue
            # Only visible while receiving.
            if not known or not message.get("announce") or not self.receiving:
                continue
            now = time.monotonic()
            if now - self.answered.get(addr, -10) < 1:
                continue
            self.answered[addr] = now
            threading.Thread(target=self.answer_announcement, args=(known,), daemon=True).start()

    def answer_announcement(self, device):
        try:
            conn = self.connect(device, 5)
            try:
                self.post(conn, "/register", self.info()).read()
            finally:
                conn.close()
        except (OSError, http.client.HTTPException, SendFailed):
            with self.lock:
                self.multicast(False)

    def heard(self, addr, info):
        """Notes the device that sent this info; None if it's us or makes no sense."""
        fingerprint, port = info.get("fingerprint"), info.get("port", PORT)
        if not isinstance(fingerprint, str) or not 0 < len(fingerprint) <= 200:
            return None
        if fingerprint.upper() == self.fingerprint:
            return None
        if type(port) is not int or not 0 < port < 65536:
            return None
        device = {
            "id": fingerprint,
            "name": clean(info.get("alias") or "") or addr,
            "addr": addr,
            "port": port,
            "protocol": "http" if info.get("protocol") == "http" else "https",
            "type": clean(info.get("deviceType") or "desktop", 20),
        }
        with self.lock:
            if fingerprint in self.devices or len(self.devices) < 200:
                self.devices[fingerprint] = {**device, "seen": time.monotonic()}
            self.list_devices()
        return device

    def list_devices(self):
        listed = [
            {k: v for k, v in d.items() if k != "seen"}
            for d in sorted(self.devices.values(), key=lambda d: (d["name"].lower(), d["id"]))
        ]
        if listed != self.listed:
            self.listed = listed
            emit("devices", devices=listed)

    def tick(self):
        """Once a second: announce, and forget devices and transfers that went quiet."""
        rejoin = 0
        while True:
            self.wake.clear()
            now = time.monotonic()
            with self.lock:
                if (self.browsing or self.announce_left) and now >= self.next_announce:
                    self.next_announce = now + ANNOUNCE_EVERY
                    self.announce_left = max(0, self.announce_left - 1)
                    self.multicast(True)
                elif now >= rejoin:
                    rejoin = now + 10
                    self.join()
                for key in [k for k, d in self.devices.items() if now - d["seen"] > DEVICE_TTL]:
                    del self.devices[key]
                self.list_devices()
                self.answered = {a: t for a, t in self.answered.items() if now - t < 10}
                s = self.session
                if s and not s["active"] and now - s["last"] > IDLE_TIMEOUT:
                    self.end_session()
            self.wake.wait(1)

    # Commands

    def run(self, command):
        cmd = command.get("cmd")
        if cmd == "receive":
            with self.lock:
                was, self.receiving = self.receiving, bool(command["on"])
                if self.receiving and not was:
                    # Shows up in lists that are open already; a few times, as one gets lost.
                    self.announce_left, self.next_announce = 3, 0
                    self.wake.set()
        elif cmd == "browse":
            with self.lock:
                self.browsing, self.next_announce = bool(command["on"]), 0
                self.wake.set()
        elif cmd == "answer":
            with self.lock:
                if self.pending and self.pending["id"] == command.get("id"):
                    self.pending["accept"] = bool(command.get("accept"))
                    self.pending["answered"].set()
        elif cmd == "send":
            threading.Thread(target=self.send, args=(command,), daemon=True).start()

    # Sending

    def connect(self, device, timeout):
        """A connection to the device, once it has shown the certificate it announced."""
        if device["protocol"] == "http":
            conn = http.client.HTTPConnection(device["addr"], device["port"], timeout=timeout)
            conn.connect()
            return conn
        conn = http.client.HTTPSConnection(
            device["addr"], device["port"], timeout=timeout, context=self.client_tls
        )
        # Reconnecting by itself would skip the check.
        conn.auto_open = 0
        conn.connect()
        shown = hashlib.sha256(conn.sock.getpeercert(binary_form=True)).hexdigest()
        if shown.upper() != device["id"].upper():
            conn.close()
            raise SendFailed("The device's certificate isn't the one it announced")
        return conn

    def post(self, conn, path, data=None):
        body = b"" if data is None else json.dumps(data).encode()
        conn.request("POST", API + path, body, {"Content-Type": "application/json"})
        return conn.getresponse()

    def send(self, command):
        with self.lock:
            if self.sending:
                return
            self.sending = True
        try:
            result, detail = self.transfer(command["to"], command.get("files"), command.get("text"))
        except SendFailed as e:
            result, detail = "failed", str(e)
        except TimeoutError:
            result, detail = "failed", "The device stopped answering"
        except (OSError, http.client.HTTPException, ValueError) as e:
            result, detail = "failed", getattr(e, "strerror", None) or str(e) or "Couldn't send"
        except Exception as e:
            result, detail = "failed", f"Couldn't send ({type(e).__name__})"
        self.sending = False
        emit("sent", result=result, detail=detail)

    def collect(self, paths):
        """[(name, path, size)] of the files, and those in folders under the folder's name."""
        found = []

        def add(name, path):
            if not os.access(path, os.R_OK):
                raise SendFailed(f"Can't read {name}")
            found.append((name, path, os.path.getsize(path)))

        for path in paths:
            path = os.path.abspath(path)
            top = os.path.dirname(path)
            if os.path.isfile(path):
                add(os.path.basename(path), path)
                continue
            for folder, subfolders, names in os.walk(path):
                subfolders.sort()
                for name in sorted(names):
                    file = os.path.join(folder, name)
                    # Not links, which may lead anywhere, nor sockets and the like.
                    if os.path.isfile(file) and not os.path.islink(file):
                        add(os.path.relpath(file, top), file)
        if not found:
            raise SendFailed("No files to send")
        return found

    def transfer(self, device, paths, text):
        if paths:
            sources = {str(i): f for i, f in enumerate(self.collect(paths))}
        else:
            text = (text or "").encode()
            sources = {"0": (f"{secrets.token_hex(4)}.txt", text, len(text))}
        files = {}
        for key, (name, _, size) in sources.items():
            kind = mimetypes.guess_type(name)[0] or "application/octet-stream"
            files[key] = {"id": key, "fileName": name, "size": size, "fileType": kind}
        if not paths:
            # A preview is what makes it a message rather than a file.
            files["0"].update(fileType="text/plain", preview=text.decode())

        conn = self.connect(device, 10)
        try:
            conn.sock.settimeout(ACCEPT_TIMEOUT)
            try:
                res = self.post(conn, "/prepare-upload", {"info": self.info(), "files": files})
            except TimeoutError:
                conn.close()
                self.cancel(device, None)
                raise SendFailed("Nobody accepted") from None
            body = res.read(FILE_LIST_BODY)
        finally:
            conn.close()
        if res.status == 204:
            return "delivered", ""
        if res.status == 403:
            return "declined", ""
        if res.status != 200:
            raise SendFailed(
                {
                    401: "The device asks for a PIN, which isn't supported",
                    409: "The device is busy with another transfer",
                    429: "The device had too many requests; try again later",
                }.get(res.status, f"The device answered with error {res.status}")
            )
        answer = json.loads(body)
        session, tokens = str(answer["sessionId"]), answer["files"]
        accepted = [key for key in sources if key in tokens]
        if not accepted:
            return "declined", ""

        emit("accepted")
        progress = Progress(sum(sources[key][2] for key in accepted))
        conn = self.connect(device, IDLE_TIMEOUT)
        try:
            for key in accepted:
                if conn.sock is None:
                    # The device closed it after the last file.
                    conn = self.connect(device, IDLE_TIMEOUT)
                self.upload(conn, session, key, str(tokens[key]), sources[key], progress)
        except BaseException:
            self.cancel(device, session)
            raise
        finally:
            conn.close()
        skipped = len(sources) - len(accepted)
        return "delivered", f"{len(accepted)} of {len(sources)} files" if skipped else ""

    def upload(self, conn, session, key, token, source, progress):
        name, content, size = source
        query = urlencode({"sessionId": session, "fileId": key, "token": token})
        conn.putrequest("POST", f"{API}/upload?{query}")
        conn.putheader("Content-Type", "application/octet-stream")
        conn.putheader("Content-Length", str(size))
        try:
            conn.endheaders()
            if isinstance(content, bytes):
                conn.send(content)
                progress.add(size)
            else:
                with open(content, "rb") as file:
                    left = size
                    while left:
                        data = file.read(min(CHUNK, left))
                        if not data:
                            raise SendFailed(f"{name} changed while it was sent")
                        conn.send(data)
                        left -= len(data)
                        progress.add(len(data))
        except (BrokenPipeError, ConnectionResetError, ssl.SSLEOFError):
            raise SendFailed("The device cancelled the transfer") from None
        res = conn.getresponse()
        res.read()
        if res.status != 200:
            raise SendFailed(
                "The device cancelled the transfer"
                if res.status in (403, 409)
                else f"The device couldn't save {name}"
            )

    def cancel(self, device, session):
        try:
            conn = self.connect(device, 5)
            try:
                self.post(conn, "/cancel" + (f"?{urlencode({'sessionId': session})}" if session else ""))
            finally:
                conn.close()
        except (OSError, http.client.HTTPException, SendFailed):
            pass

    # Receiving; Handler calls these.

    def ask(self, addr, request, connection):
        """Answers a prepare-upload: the session and tokens, or None for a text."""
        try:
            sender = clean(request["info"].get("alias") or "") or addr
            files = {
                str(key): {
                    "name": clean_path(f["fileName"]),
                    "size": f["size"],
                    "sha256": f.get("sha256"),
                    "token": secrets.token_urlsafe(24),
                    "state": "waiting",
                }
                for key, f in request["files"].items()
            }
            if not files or len(files) > MAX_FILES:
                raise ValueError
            if any(type(f["size"]) is not int or f["size"] < 0 for f in files.values()):
                raise ValueError
        except (KeyError, TypeError, AttributeError, ValueError):
            raise Refused(400, "Invalid body") from None

        pending = {
            "id": secrets.token_urlsafe(16),
            "addr": addr,
            "accept": False,
            "answered": threading.Event(),
        }
        with self.lock:
            if not self.receiving:
                raise Refused(403, "Rejected")
            if self.pending or self.session:
                raise Refused(409, "Blocked by another session")
            first = next(iter(request["files"].values()))
            text = first.get("preview")
            if len(files) == 1 and isinstance(text, str) and 0 < len(text) <= MAX_TEXT:
                if str(first.get("fileType")).startswith("text"):
                    emit("text", sender=sender, text=text.replace("\x00", ""))
                    return None
            self.pending = pending

        size = sum(f["size"] for f in files.values())
        emit("request", id=pending["id"], sender=sender, files=[f["name"] for f in files.values()], size=size)
        until = time.monotonic() + ANSWER_TIMEOUT
        while not pending["answered"].wait(0.3):
            # Nothing more is due from the sender, so there being something means it hung up.
            gone = select.select([connection], [], [], 0)[0]
            if gone or time.monotonic() > until:
                break
        with self.lock:
            self.pending = None
            if not pending["answered"].is_set() or pending.get("cancelled"):
                emit("withdrawn", id=pending["id"])
            elif pending["accept"]:
                self.session = {
                    "id": pending["id"],
                    "addr": addr,
                    "sender": sender,
                    "files": files,
                    "active": 0,
                    "last": time.monotonic(),
                    "saved": [],
                }
                tokens = {key: f["token"] for key, f in files.items()}
                return {"sessionId": pending["id"], "files": tokens}
        raise Refused(403, "Rejected")

    def receive(self, addr, query, body):
        """Saves one file of the running transfer."""
        try:
            session_id, key, token = (query[k][0] for k in ("sessionId", "fileId", "token"))
        except KeyError:
            raise Refused(400, "Missing parameters") from None
        with self.lock:
            session = self.session
            file = session and session["files"].get(key)
            if (
                not file
                or session["id"] != session_id
                or session["addr"] != addr
                or not hmac.compare_digest(file["token"].encode(), token.encode())
                or file["state"] != "waiting"
            ):
                raise Refused(403, "Invalid token or IP address")
            file["state"] = "active"
            session["active"] += 1
        path = None
        try:
            path = self.save(session, file, body)
        except OSError as e:
            if not isinstance(e, (ConnectionError, TimeoutError, ssl.SSLError)):
                emit("error", message=f"Can't save {file['name']}: {e.strerror or e}")
            raise Refused(500, "Can't save the file") from None
        finally:
            with self.lock:
                session["active"] -= 1
                session["last"] = time.monotonic()
                file["state"] = "done" if path else "failed"
                if path:
                    session["saved"].append(path)
                if session is self.session and not any(
                    f["state"] in ("waiting", "active") for f in session["files"].values()
                ):
                    self.end_session()

    def save(self, session, file, body):
        """Writes the body to a new file in the download folder; returns its path."""
        target = self.downloads / file["name"]
        # A link among the folders could lead out.
        if not target.parent.resolve().is_relative_to(self.downloads.resolve()):
            raise Refused(500, "Can't save the file")
        target.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=target.parent, prefix=".localsend-")
        self.unfinished.add(tmp)
        try:
            digest, size = hashlib.sha256(), 0
            with os.fdopen(fd, "wb") as out:
                for data in body:
                    size += len(data)
                    if size > file["size"]:
                        raise Refused(400, "More data than announced")
                    if session is not self.session:
                        raise Refused(403, "Cancelled")
                    session["last"] = time.monotonic()
                    digest.update(data)
                    out.write(data)
            if size != file["size"]:
                raise Refused(400, "Less data than announced")
            if file["sha256"] and str(file["sha256"]).lower() != digest.hexdigest():
                raise Refused(422, "Checksum mismatch")
            # mkstemp's files are private; give it the usual permissions.
            umask = os.umask(0)
            os.umask(umask)
            os.chmod(tmp, 0o666 & ~umask)
            # Never over a file that's there: "name (1).ext" and so on.
            path, n = target, 0
            while True:
                try:
                    open(path, "x").close()
                    break
                except FileExistsError:
                    n += 1
                    path = target.with_name(f"{target.stem} ({n}){target.suffix}")
            os.replace(tmp, path)
            return str(path)
        except BaseException:
            if os.path.exists(tmp):
                os.unlink(tmp)
            raise
        finally:
            self.unfinished.discard(tmp)

    def end_session(self):
        """Reports what arrived; with files missing if it was cut short. Needs the lock."""
        s, self.session = self.session, None
        emit("received", sender=s["sender"], files=s["saved"], missing=len(s["files"]) - len(s["saved"]))

    def cancelled(self, addr, session_id):
        with self.lock:
            p, s = self.pending, self.session
            if p and p["addr"] == addr and session_id in (None, p["id"]):
                p["cancelled"] = True
                p["answered"].set()
            elif s and s["addr"] == addr and s["id"] == session_id:
                self.end_session()


    def quit(self, *_):
        for tmp in list(self.unfinished):
            try:
                os.unlink(tmp)
            except OSError:
                pass
        # Threads may be mid-transfer; nobody's listening any more, so don't wait for them.
        os._exit(0)


class Progress:
    """Reports bytes sent, ten times a second at most."""

    def __init__(self, total):
        self.sent, self.total, self.last = 0, total, 0

    def add(self, n):
        self.sent += n
        now = time.monotonic()
        if now - self.last >= 0.1 or self.sent == self.total:
            self.last = now
            emit("progress", sent=self.sent, total=self.total)


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, app):
        self.app = app
        super().__init__(address, Handler)

    # The TLS handshake happens in the request's own thread, so a slow one holds up nobody.
    def finish_request(self, request, client_address):
        request.settimeout(IDLE_TIMEOUT)
        with self.app.server_tls.wrap_socket(request, server_side=True) as tls:
            self.RequestHandlerClass(tls, client_address, self)

    # Dropped connections and port scans aren't worth a word.
    def handle_error(self, request, client_address):
        pass


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        self.handle_request("GET")

    def do_POST(self):
        self.handle_request("POST")

    def handle_request(self, method):
        self.unread = True
        app, addr = self.server.app, self.client_address[0]
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        try:
            route = (method, url.path.removeprefix(API))
            if route == ("GET", "/info"):
                self.unread = False
                self.answer(200, app.info())
            elif route == ("POST", "/register"):
                app.heard(addr, self.json(SMALL_BODY))
                self.answer(200, app.info())
            elif route == ("POST", "/prepare-upload"):
                answer = app.ask(addr, self.json(FILE_LIST_BODY), self.connection)
                self.answer(200 if answer else 204, answer)
            elif route == ("POST", "/upload"):
                app.receive(addr, query, self.body())
                self.answer(200)
            elif route == ("POST", "/cancel"):
                app.cancelled(addr, query.get("sessionId", [None])[0])
                self.answer(200)
            else:
                raise Refused(404, "Not found")
        except Refused as e:
            self.answer(e.status, {"message": e.message})

    def answer(self, status, data=None):
        body = b"" if data is None else json.dumps(data).encode()
        self.send_response(status)
        if status != 204:
            self.send_header("Content-Length", str(len(body)))
        if body:
            self.send_header("Content-Type", "application/json")
        if self.unread:
            # What's left of the body would be taken for the next request.
            self.send_header("Connection", "close")
            self.close_connection = True
        self.end_headers()
        self.wfile.write(body)
        if self.unread:
            self.linger()

    def linger(self):
        """Closing with data unread would reset the connection, and the answer with it."""
        try:
            self.connection.shutdown(socket.SHUT_WR)
            until = time.monotonic() + 2
            while (left := until - time.monotonic()) > 0:
                self.connection.settimeout(left)
                if not self.connection.recv(CHUNK):
                    break
        except OSError:
            pass

    def json(self, limit):
        data = b""
        for chunk in self.body():
            data += chunk
            if len(data) > limit:
                raise Refused(413, "Too large")
        try:
            value = json.loads(data)
        except ValueError:
            value = None
        if not isinstance(value, dict):
            raise Refused(400, "Invalid body")
        return value

    def body(self):
        """The request's body in pieces, with a length or chunked."""
        if "chunked" in self.headers.get("Transfer-Encoding", "").lower():
            while size := self.chunk_size():
                yield from self.read(size)
                self.rfile.readline(1024)
            while self.rfile.readline(8192).strip():
                pass
        else:
            length = self.headers.get("Content-Length") or "0"
            if not length.isascii() or not length.isdigit():
                raise Refused(400, "Invalid length")
            yield from self.read(int(length))
        self.unread = False

    def chunk_size(self):
        try:
            size = int(self.rfile.readline(1024).split(b";")[0], 16)
        except ValueError:
            size = -1
        if size < 0:
            raise Refused(400, "Invalid chunk")
        return size

    def read(self, size):
        while size:
            data = self.rfile.read1(min(CHUNK, size))
            if not data:
                raise ConnectionResetError("The sender hung up")
            size -= len(data)
            yield data


def main():
    name, downloads, state_dir = sys.argv[1:4]
    try:
        app = LocalSend(name, downloads, state_dir)
    except (OSError, RuntimeError, ssl.SSLError) as e:
        emit("error", message=str(getattr(e, "strerror", None) or e))
        sys.exit(1)
    signal.signal(signal.SIGTERM, app.quit)
    for line in sys.stdin:
        try:
            app.run(json.loads(line))
        except (ValueError, KeyError, AttributeError) as e:
            print(f"localsend: bad command: {e!r}", file=sys.stderr)
    app.quit()


if __name__ == "__main__":
    main()
