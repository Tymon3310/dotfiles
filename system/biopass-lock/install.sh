#!/bin/sh
# sudo system/biopass-lock/install.sh: installs and starts the socket.
set -eu
[ "$(id -u)" = 0 ] || { echo "run it with sudo" >&2; exit 1; }
here=$(dirname "$(readlink -f "$0")")
install -Dm 755 -v "$here/biopass-lock.py" /usr/local/libexec/biopass-lock
install -m 644 -v "$here/biopass-lock.socket" "$here/biopass-lock@.service" /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now biopass-lock.socket
