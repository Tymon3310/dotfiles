#!/usr/bin/env python3
"""
nocturne SDDM helper daemon
Listens on http://127.0.0.1:18293 for power signals from SDDM greeter.
Sets systemd-logind RebootToFirmwareSetup securely, sets a one-time UEFI
BootNext to OpenCore (macOS) on request, and lets the greeter
cancel a running face scan so a typed password doesn't wait for it.
"""
import grp
import hmac
import http.server
import os
import re
import secrets
import signal
import subprocess
import sys
import urllib.parse

PORT = 18293
TOKEN_PATH = "/run/sddm-helper-token"
EXPECTED_TOKEN = ""


def init_token():
    global EXPECTED_TOKEN
    EXPECTED_TOKEN = secrets.token_hex(16)
    try:
        # Create with 0600 from the start so the token is never briefly world-readable
        fd = os.open(TOKEN_PATH, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(EXPECTED_TOKEN)
        try:
            sddm_gid = grp.getgrnam("sddm").gr_gid
            os.chown(TOKEN_PATH, 0, sddm_gid)
            os.chmod(TOKEN_PATH, 0o640)
        except Exception:
            pass  # Fail closed: stays root-only (0600)
    except Exception as e:
        sys.stderr.write(f"Warning: could not write {TOKEN_PATH}: {e}\n")


# path -> whether to boot into firmware setup on next reboot
ROUTES = {"/reboot-uefi": True, "/reboot-normal": False, "/reboot-mac": False, "/shutdown": False}

# OpenCore's ESP on the macOS SSD (/dev/sda1), matched by partition GUID so a
# renumbered boot entry still works.
MAC_ESP_GUID = "fe6212d0-a626-45bd-a2f6-e82bf1a20778"


def cancel_face_scan():
    # SDDM runs one PAM transaction at a time and the greeter can't abort it.
    # Ending the biopass helper makes the face step fail now, so the user can
    # press Enter to submit their typed password immediately.
    subprocess.run(["pkill", "-TERM", "-x", "biopass-helper"], check=False)


def set_reboot_to_firmware(enabled):
    subprocess.run([
        "busctl", "call", "org.freedesktop.login1",
        "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
        "SetRebootToFirmwareSetup", "b", "true" if enabled else "false"
    ], check=False)


def set_boot_next_macos():
    out = subprocess.run(["efibootmgr"], capture_output=True, text=True, check=False).stdout
    for line in out.splitlines():
        m = re.match(r"Boot([0-9A-Fa-f]{4})\*? ", line)
        if m and MAC_ESP_GUID in line.lower():
            subprocess.run(["efibootmgr", "--quiet", "--bootnext", m.group(1)], check=False)
            return True
    sys.stderr.write(f"sddm-uefi-helper: no boot entry on ESP {MAC_ESP_GUID}\n")
    return False


class HelperHandler(http.server.BaseHTTPRequestHandler):
    def check_auth(self):
        if not EXPECTED_TOKEN:
            return False
        header_token = self.headers.get("X-Helper-Token", "").strip()
        return hmac.compare_digest(header_token.encode(), EXPECTED_TOKEN.encode())

    def do_GET(self):
        # State-changing routes are POST-only
        self.send_response(405)
        self.send_header("Allow", "POST")
        self.end_headers()

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if not self.check_auth():
            self.send_response(403)
            self.end_headers()
            self.wfile.write(b"Forbidden")
            return

        if path == "/face-cancel":
            cancel_face_scan()
            self.send_response(204)
            self.end_headers()
        elif path in ROUTES:
            uefi = ROUTES[path]
            set_reboot_to_firmware(uefi)
            if path == "/reboot-mac":
                set_boot_next_macos()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"uefi": true}' if uefi else b'{"uefi": false}')
        else:
            self.send_response(404)
            self.end_headers()

    def log_message(self, format, *args):
        pass


def _terminate(signum, frame):
    # Raise SystemExit so the finally block in main() removes the token file
    sys.exit(0)


def main():
    signal.signal(signal.SIGTERM, _terminate)
    init_token()
    exit_code = 0
    try:
        server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), HelperHandler)
        server.serve_forever()
    except (KeyboardInterrupt, SystemExit):
        pass
    except Exception as e:
        sys.stderr.write(f"sddm-uefi-helper: failed to serve on port {PORT}: {e}\n")
        exit_code = 1
    finally:
        try:
            if os.path.exists(TOKEN_PATH):
                os.remove(TOKEN_PATH)
        except Exception:
            pass
    sys.exit(exit_code)


if __name__ == "__main__":
    main()
