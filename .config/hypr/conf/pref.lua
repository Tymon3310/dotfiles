-- Quickshell IPC goes through a helper so the call still reaches the running
-- instance when the shell was started from the real dotfiles path instead of
-- the default ~/.config/quickshell symlink (they register as different
-- instances). See the helper for details.
local QS_IPC = os.getenv("HOME") .. "/.config/quickshell/scripts/qs-ipc.sh"

local pref = {
    TERM = "kitty",
    HEADLESS = "kitty -c ~/.config/kitty/headless.conf --class headless -e",
    BTOP = "kitty --class btop --config ~/.config/kitty/headless.conf -e btop",
    EDITOR = "nvim",
    BROWSER = "zen-twilight",
    FILE_MANAGER = "dolphin",
    SCREENSHOT = QS_IPC .. " call screenshot open",
    RECORD = QS_IPC .. " call screenshot record",
    LOCK = QS_IPC .. " call lock trigger",
    CALCULATOR = "qalculate-qt",
    EMOJI_PICKER = "vicinae vicinae://launch/core/search-emojis",
    CLIP = "vicinae vicinae://launch/clipboard/history",
    LAUNCHER = "vicinae toggle",
    -- Monitors that each get their own block of workspaces (1-20, 21-40...),
    -- in block order. A monitor missing here gets no workspaces of its own.
    MONITOR_ORDER = { "DP-1", "DP-2", "HDMI-A-1" },
}

-- Per-machine overrides, gitignored: conf/pref.local.lua returning e.g.
-- { BROWSER = "firefox" }. Loaded here rather than in custom.lua because the
-- other modules read these values before custom.lua runs.
local local_path = os.getenv("HOME") .. "/.config/hypr/conf/pref.local.lua"
local local_file = io.open(local_path, "r")
if local_file then
    io.close(local_file)
    for key, value in pairs(dofile(local_path)) do
        pref[key] = value
    end
end

return pref
