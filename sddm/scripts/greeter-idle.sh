#!/bin/sh
# Screens off while the greeter sits idle. KWin starts this inside the
# greeter's session (an argument of its CompositorCommand); the greeter has no
# PowerDevil, so nothing else ever powers the outputs down.
GREETER_IDLE_SECONDS=${GREETER_IDLE_SECONDS:-180}
command -v swayidle >/dev/null || exit 0
exec swayidle -w \
    timeout "$GREETER_IDLE_SECONDS" 'kscreen-doctor --dpms off' \
    resume 'kscreen-doctor --dpms on'
