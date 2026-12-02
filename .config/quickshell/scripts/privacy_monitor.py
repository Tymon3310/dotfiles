#!/usr/bin/env python3
import ctypes
import glob
import json
import os
import select
import signal
import subprocess
import sys
import time

DEVICES = "/dev/video*"
SETTLE = 0.25
BROKERS = {"pipewire", "wireplumber"}


def holders(devices):
    found = set()
    for fd_dir in glob.glob("/proc/[0-9]*/fd"):
        try:
            links = [os.readlink(os.path.join(fd_dir, fd)) for fd in os.listdir(fd_dir)]
        except OSError:
            continue
        if not any(link in devices for link in links):
            continue
        pid_dir = os.path.dirname(fd_dir)
        try:
            with open(os.path.join(pid_dir, "comm"), encoding="utf-8") as source:
                name = source.read().strip()
        except OSError:
            continue
        found.add("pipewire" if name in BROKERS else name)
    return sorted(found)


def report(devices, last):
    now = holders(devices)
    if now != last:
        print(json.dumps({"camera": now}), flush=True)
    return now


def die_with_parent():
    try:
        libc = ctypes.CDLL(None, use_errno=True)
        libc.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
    except Exception:
        pass


def read_burst(stream):
    try:
        data = os.read(stream, 4096)
        if not data:
            return None
        while select.select([stream], [], [], SETTLE)[0]:
            more = os.read(stream, 4096)
            if not more:
                return None
            data += more
        return data
    except Exception:
        return None


def inotifywait(events, *paths):
    return subprocess.Popen(
        ["inotifywait", "-m", "-q", "-e", events, "--format", "%w%f %e", *paths],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        preexec_fn=die_with_parent,
    )


def watch_devices(devices, last):
    """Report holders of `devices` until a camera is added or removed."""
    # /dev is watched separately (open/close there would fire for every
    # /dev/null): a plugged-in camera is picked up, and removing a watched
    # one restarts the watch instead of ending it.
    uses = inotifywait("open,close", *sorted(devices))
    hotplug = inotifywait("create,delete", "/dev")
    held = dict.fromkeys(devices, 0)
    seen = dict(held)
    pending = b""
    try:
        while True:
            ready = select.select([uses.stdout, hotplug.stdout], [], [])[0]
            if hotplug.stdout in ready:
                data = os.read(hotplug.stdout.fileno(), 4096)
                if not data or b"/dev/video" in data:
                    return last
            if uses.stdout in ready:
                burst = read_burst(uses.stdout.fileno())
                if burst is None:
                    return last
                *lines, pending = (pending + burst).split(b"\n")
                for line in lines:
                    path, _, events = line.decode(errors="replace").partition(" ")
                    if path in held:
                        held[path] += 1 if events.startswith("OPEN") else -1
                if held != seen:
                    seen = dict(held)
                    last = report(devices, last)
    finally:
        for proc in (uses, hotplug):
            proc.kill()
            proc.wait()


def main():
    last = None
    while True:
        devices = set(glob.glob(DEVICES))
        if not devices:
            # No camera: nothing can hold one, so skip the /proc scan.
            if last != []:
                print(json.dumps({"camera": []}), flush=True)
                last = []
            time.sleep(3)
            continue
        last = report(devices, last)
        try:
            last = watch_devices(devices, last)
        except FileNotFoundError:
            # No inotifywait: poll instead.
            time.sleep(2)
            last = report(devices, last)
            continue
        time.sleep(SETTLE)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        sys.exit(0)
