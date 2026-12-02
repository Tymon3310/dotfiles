hl.monitor({
    output = "DP-1",
    mode = "2560x1440@164.96Hz",
    position = "auto-left",
    scale = 1,
    bitdepth = 10,
    supports_wide_color = 0,
    supports_hdr = 0,
})
hl.monitor({
    output = "DP-2",
    mode = "2560x1440@144.00Hz",
    position = "0x-180",
    scale = 1,
    bitdepth = 8,
    supports_wide_color = 0,
    supports_hdr = 0
})
hl.monitor({
    output = "HDMI-A-1",
    mode = "1920x1080@144.00Hz",
    position = "2560x160",
    scale = 1,
    bitdepth = 8,
    supports_wide_color = 0,
    supports_hdr = 0
})
hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = 1,
    supports_wide_color = 0,
    supports_hdr = 0
})

-- A monitor that drops off the bus while asleep comes back as a new output,
-- and Hyprland powers new outputs on, which wakes it again. While the other
-- screens are off (hypridle), a returning one is switched off as well.
hl.on("monitor.added", function(mon)
    for _, other in ipairs(hl.get_monitors()) do
        if other.name ~= mon.name and other.enabled and not other.dpms_status then
            hl.dispatch(hl.dsp.dpms({ action = "off", monitor = mon.name }))
            return
        end
    end
end)
