#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "$SCRIPT_DIR/sddm_pam_backup" ]; then
    BACKUP_DIR="$SCRIPT_DIR/sddm_pam_backup"
elif [ -d "$SCRIPT_DIR/../system_backups/sddm_pam_backup" ]; then
    BACKUP_DIR="$(cd "$SCRIPT_DIR/../system_backups/sddm_pam_backup" && pwd)"
elif [ -d "$SCRIPT_DIR/../../system_backups/sddm_pam_backup" ]; then
    BACKUP_DIR="$(cd "$SCRIPT_DIR/../../system_backups/sddm_pam_backup" && pwd)"
else
    echo "Error: Backup directory sddm_pam_backup not found!"
    exit 1
fi

echo "=== Restoring SDDM & PAM Backups ==="

if [ "$EUID" -ne 0 ]; then
    echo "Please run with sudo:"
    echo "  sudo $0"
    exit 1
fi

if [ ! -d "$BACKUP_DIR" ]; then
    echo "Error: Backup directory $BACKUP_DIR not found!"
    exit 1
fi

for pamf in "$BACKUP_DIR"/sddm*; do
    if [ -f "$pamf" ]; then
        target="/etc/pam.d/$(basename "$pamf")"
        echo "Restoring $target..."
        cp -pv "$pamf" "$target"
    fi
done

if [ -f "$BACKUP_DIR/sddm.conf" ]; then
    echo "Restoring /etc/sddm.conf..."
    cp -pv "$BACKUP_DIR/sddm.conf" /etc/sddm.conf
fi

if [ -d "$BACKUP_DIR/sddm.conf.d" ]; then
    echo "Restoring /etc/sddm.conf.d..."
    cp -rpv "$BACKUP_DIR/sddm.conf.d"/* /etc/sddm.conf.d/ 2>/dev/null || true
fi

rm -f /etc/sddm.conf.d/zz-nocturne.conf /etc/sddm.conf.d/zz-wayland.conf
if [ -f /etc/systemd/system/sddm-nocturne-helper.service ]; then
    systemctl disable --now sddm-nocturne-helper.service 2>/dev/null || true
    rm -f /etc/systemd/system/sddm-nocturne-helper.service
    systemctl daemon-reload
fi

if [ -f /etc/sddm.conf.d/99-autologin.conf.bak ]; then
    echo "Restoring 99-autologin.conf..."
    mv -v /etc/sddm.conf.d/99-autologin.conf.bak /etc/sddm.conf.d/99-autologin.conf
fi

if [ -f "$BACKUP_DIR/Xsetup" ]; then
    echo "Restoring /usr/share/sddm/scripts/Xsetup..."
    cp -pv "$BACKUP_DIR/Xsetup" /usr/share/sddm/scripts/Xsetup
fi

if [ -f "$BACKUP_DIR/Xstop" ]; then
    echo "Restoring /usr/share/sddm/scripts/Xstop..."
    cp -pv "$BACKUP_DIR/Xstop" /usr/share/sddm/scripts/Xstop
fi

pkill -f "python3 /usr/share/sddm/scripts/sddm-uefi-helper.py" 2>/dev/null || true
rm -f /run/sddm-helper-token

echo ""
echo "=== Restore Complete ==="
