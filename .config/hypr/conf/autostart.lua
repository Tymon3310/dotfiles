local pref = require("conf.pref")
local SCRIPTS = os.getenv("HOME") .. "/.config/hypr/scripts"

hl.on("hyprland.start", function()
    -- The systemd user manager (and xdg-desktop-portal with it) outlives a
    -- Hyprland session. A frontend activated while no Wayland session existed
    -- never exports ScreenCast, so screen sharing silently breaks. Re-import the
    -- env and restart the frontend so it picks up xdph on every login.
    hl.exec_cmd("sh -c 'dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE && systemctl --user restart xdg-desktop-portal'")

    hl.exec_cmd("xrandr --output DP-1 --primary")

    hl.exec_cmd("/usr/lib/polkit-kde-authentication-agent-1")
    hl.exec_cmd("/usr/lib/pam_kwallet_init")

    hl.exec_cmd("hyprpaper")
    hl.exec_cmd(SCRIPTS .. "/gtk.sh")
    hl.exec_cmd("hypridle")
    hl.exec_cmd("wl-paste --watch cliphist store")
    -- Hyprland closing each query socket logs a warning; HyprlandService is the
    -- only socket user, so muting the category hides nothing else.
    -- GEMINI_API_KEY lives only in ~/private/quickshell.env (not sourced by zsh).
    -- Something leaks fds while locked as a sleeping monitor reconnects; at the
    -- default soft limit of 1024 that killed the lock screen within hours.
    hl.exec_cmd("sh -c \"ulimit -n 65536; [ -f \\\"$HOME/private/quickshell.env\\\" ] && . \\\"$HOME/private/quickshell.env\\\"; exec quickshell --log-rules 'quickshell.io.socket.warning=false'\"")
    hl.exec_cmd("kbuildsycoca6 --noincremental")
    hl.exec_cmd("playerctld daemon")
    hl.exec_cmd("vicinae server")
    hl.exec_cmd("wl-clip-persist --clipboard regular")
    hl.exec_cmd("hyprsunset")

    hl.exec_cmd(pref.BTOP, { workspace = "special:btop silent" })
end)
