#!/usr/bin/env bash
# Screen-share picker for xdg-desktop-portal-hyprland (custom_picker_binary in
# ~/.config/hypr/xdph.conf). Quickshell shows the picker (sharepicker/) and
# writes the answer to a file; this prints it for xdph. Without a running
# Quickshell it hands over to the stock hyprland-share-picker.

here=$(dirname "$(readlink -f "$0")")
dir="${XDG_RUNTIME_DIR:-/tmp}/qs-share-picker"
mkdir -p "$dir"
id="$$-$(date +%s%N)"
reply="$dir/$id"
trap 'rm -f "$reply" "$reply.tmp"' EXIT

allow=0
for arg in "$@"; do
    [ "$arg" = "--allow-token" ] && allow=1
done

if ! "$here/qs-ipc.sh" call sharepicker open "$id" "$reply" "$allow" \
    "${XDPH_WINDOW_SHARING_LIST:-}" "${XDPH_OUTPUT_SHARING_LIST:-}" "${XDPH_WORKSPACE_SHARING_LIST_V3:-}" >/dev/null 2>&1; then
    trap - EXIT
    exec hyprland-share-picker "$@"
fi

# xdph waits for this process. If Quickshell reloads or dies with the picker
# open, the request is gone and the share is cancelled instead of hanging.
ticks=0
while [ ! -e "$reply" ]; do
    sleep 0.1
    ticks=$((ticks + 1))
    if [ $((ticks % 20)) -eq 0 ] && [ "$("$here/qs-ipc.sh" call sharepicker alive "$id" 2>/dev/null)" != "true" ]; then
        # The answer may be on its way: the picker closes before writing it.
        sleep 1
        [ -e "$reply" ] || exit 0
    fi
done
cat "$reply"
