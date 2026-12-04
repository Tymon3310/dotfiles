#!/usr/bin/python3 -I
# One connection to /run/biopass-lock.sock: check the face of the account
# that connected (its uid comes from the kernel, so nobody can test someone
# else's face) and reply "ok" or "fail". Hanging up cancels the scan.
import pwd
import select
import socket
import struct
import subprocess
import sys

conn = socket.socket(fileno=0)
_, uid, _ = struct.unpack("3i", conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i")))
if uid == 0:
    conn.sendall(b"fail\n")
    sys.exit(0)

helper = subprocess.Popen(
    ["/usr/bin/biopass-helper", "auth", "-u", pwd.getpwuid(uid).pw_name, "--service", "login"],
    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

# Only a full close counts as cancel; POLLHUP is reported without asking.
watch = select.poll()
watch.register(conn, 0)
while helper.poll() is None:
    if watch.poll(100):
        helper.terminate()
        helper.wait()
        sys.exit(0)

conn.sendall(b"ok\n" if helper.returncode == 0 else b"fail\n")
