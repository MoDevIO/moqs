#!/usr/bin/env python3
# Reads every game controller's buttons from /dev/input (the user must be in the "input"
# group) and prints one word a line for the shell (services/Games.qml):
#   guide ADDRESS    the Xbox / PS / Home button went down, on the controller with that
#                    Bluetooth address ("-" for one without, as on a cable)
#   guide-up         and came up again
#   a b x y          the face buttons (south, east, west, north, as on an Xbox pad)
#   lb rb start back
#   up down left right   the d-pad or the left stick; repeated while held, as keys do
#   pads N           how many controllers are connected, whenever that changes
#   connected NAME   a controller was plugged in or paired (not those there at start, nor
#                    virtual ones such as Steam's, which have no physical path)
# Other buttons print only presses, never releases. Controllers plugged in later are picked up.
# Steam's virtual pad mirrors the real one; the same word from two pads at once counts once.

import fcntl
import os
import select
import struct
import sys
import time

EV_KEY, EV_ABS = 0x01, 0x03
EVENT = struct.Struct("llHHi")
ABSINFO = struct.Struct("6i")

BUTTONS = {
    0x13C: "guide",  # BTN_MODE
    172: "guide",  # KEY_HOMEPAGE: older kernels' Xbox button over Bluetooth
    0x130: "a",  # BTN_SOUTH
    0x131: "b",  # BTN_EAST
    0x133: "x",  # BTN_NORTH, which xpad gives the X button
    0x134: "y",  # BTN_WEST, which xpad gives the Y button
    0x136: "lb",
    0x137: "rb",
    0x13A: "back",
    0x13B: "start",
    0x220: "up",  # BTN_DPAD_*, on pads that don't use a hat
    0x221: "down",
    0x222: "left",
    0x223: "right",
}
HAT_X, HAT_Y, STICK_X, STICK_Y = 0x10, 0x11, 0x00, 0x01

REPEAT_DELAY, REPEAT_EVERY = 0.4, 0.12
SAME_PRESS = 0.08


def ioc_read(nr, size):
    return (2 << 30) | (size << 16) | (ord("E") << 8) | nr


def bits(fd, ev, count):
    buf = bytearray((count + 7) // 8)
    fcntl.ioctl(fd, ioc_read(0x20 + ev, len(buf)), buf)
    return lambda code: bool(buf[code // 8] & (1 << (code % 8)))


class Pad:
    def __init__(self, path, fd):
        self.path = path
        self.fd = fd
        self.name = self.string(0x06) or "Controller"
        self.virtual = not self.string(0x07)
        # The Bluetooth address, which the kernel gives Bluetooth pads as their unique id.
        self.address = self.string(0x08).upper() or "-"
        self.ranges = {}
        for axis in (STICK_X, STICK_Y):
            info = bytearray(ABSINFO.size)
            try:
                fcntl.ioctl(fd, ioc_read(0x40 + axis, len(info)), info)
                _, lo, hi, *_ = ABSINFO.unpack(info)
                self.ranges[axis] = (lo, hi)
            except OSError:
                pass
        # Direction held on each source ("hat", "stick", "dpad") and on the pad overall.
        self.held = {}
        self.direction = None
        self.next_repeat = 0.0

    # The device's name (nr 0x06), physical path (0x07) or unique id (0x08), "" if none.
    def string(self, nr):
        buf = bytearray(256)
        try:
            fcntl.ioctl(self.fd, ioc_read(nr, len(buf)), buf)
        except OSError:
            return ""
        return buf.split(b"\0")[0].decode(errors="replace").strip()

    def axis_direction(self, code, value):
        if code in (HAT_X, HAT_Y):
            neg, pos = ("left", "right") if code == HAT_X else ("up", "down")
            return "hat" + str(code), neg if value < 0 else pos if value > 0 else None
        lo, hi = self.ranges.get(code, (-32768, 32767))
        mid, half = (lo + hi) / 2, (hi - lo) / 2 or 1
        v = (value - mid) / half
        neg, pos = ("left", "right") if code == STICK_X else ("up", "down")
        # Past half way counts; back under a third lets go, so it doesn't flicker.
        key = "stick" + str(code)
        was = self.held.get(key)
        if abs(v) > 0.5:
            return key, neg if v < 0 else pos
        if was and abs(v) > 0.33:
            return key, was
        return key, None


def is_pad(fd):
    try:
        has_key = bits(fd, EV_KEY, 0x300)
    except OSError:
        return False
    return has_key(0x130) and (has_key(0x13C) or has_key(0x131))


pads = {}
last = {}
started = False


def emit(word, pad):
    now = time.monotonic()
    key = word.split(" ")[0]
    prev = last.get(key)
    if prev and prev[0] is not pad and now - prev[1] < SAME_PRESS:
        return
    last[key] = (pad, now)
    print(word, flush=True)


def scan():
    global started
    seen = set()
    try:
        names = [n for n in os.listdir("/dev/input") if n.startswith("event")]
    except OSError:
        names = []
    changed = False
    for name in names:
        path = "/dev/input/" + name
        seen.add(path)
        if path in pads:
            continue
        try:
            fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
        except OSError:
            continue
        if is_pad(fd):
            pad = pads[path] = Pad(path, fd)
            changed = True
            if started and not pad.virtual:
                print(f"connected {pad.name}", flush=True)
        else:
            os.close(fd)
    for path in [p for p in pads if p not in seen]:
        drop(pads[path])
        changed = True
    if changed:
        print(f"pads {len(pads)}", flush=True)
    started = True


def drop(pad):
    pads.pop(pad.path, None)
    try:
        os.close(pad.fd)
    except OSError:
        pass


def update_direction(pad, now):
    current = next((d for d in pad.held.values() if d), None)
    if current != pad.direction:
        pad.direction = current
        if current:
            emit(current, pad)
            pad.next_repeat = now + REPEAT_DELAY


def read(pad):
    try:
        data = os.read(pad.fd, EVENT.size * 64)
    except BlockingIOError:
        return
    except OSError:
        drop(pad)
        print(f"pads {len(pads)}", flush=True)
        return
    now = time.monotonic()
    for i in range(0, len(data) - EVENT.size + 1, EVENT.size):
        _, _, kind, code, value = EVENT.unpack_from(data, i)
        if kind == EV_KEY and code in BUTTONS:
            word = BUTTONS[code]
            if word in ("up", "down", "left", "right"):
                pad.held["dpad" + word] = word if value else None
                update_direction(pad, now)
            elif word == "guide":
                if value == 1:
                    emit(f"guide {pad.address}", pad)
                elif value == 0:
                    emit("guide-up", pad)
            elif value == 1:
                emit(word, pad)
        elif kind == EV_ABS and code in (HAT_X, HAT_Y, STICK_X, STICK_Y):
            key, direction = pad.axis_direction(code, value)
            pad.held[key] = direction
            update_direction(pad, now)


def main():
    print("pads 0", flush=True)
    next_scan = 0.0
    while True:
        now = time.monotonic()
        if now >= next_scan:
            scan()
            next_scan = now + 2
        wait = next_scan - now
        for pad in pads.values():
            if pad.direction:
                wait = min(wait, max(0, pad.next_repeat - now))
        ready, _, _ = select.select([p.fd for p in pads.values()], [], [], wait)
        by_fd = {p.fd: p for p in pads.values()}
        for fd in ready:
            if fd in by_fd:
                read(by_fd[fd])
        now = time.monotonic()
        for pad in list(pads.values()):
            if pad.direction and now >= pad.next_repeat:
                emit(pad.direction, pad)
                pad.next_repeat = now + REPEAT_EVERY


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        sys.exit(0)
