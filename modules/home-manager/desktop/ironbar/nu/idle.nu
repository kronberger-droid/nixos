#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# waybar's built-in `idle_inhibitor`, which eww has no equivalent for.
#
# waybar holds a Wayland idle-inhibitor while activated. A script cannot hold
# one itself (an inhibit lives exactly as long as the client holding it), so
# idle-inhibit.service in session-services.nix runs a holder (a D-Bus
# ScreenSaver inhibit, the one niri honours), and this toggles the unit.
# Only the compositor's idle state is affected: swayidle keeps running, so
# its before-sleep hook still locks when the lid closes. Note that
# wayland-pipewire-idle-inhibit.service still runs too, so audio playback
# keeps inhibiting idle independently of this toggle.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const BRIDGE    = "@bridge@"
const SYSTEMCTL = "@systemd@/bin/systemctl"

def inhibited? []: nothing -> bool {
  (^$SYSTEMCTL --user is-active idle-inhibit.service | complete).exit_code == 0
}

# No text while off, which hides it on the bar; `detail` is its row in the panel.
def status-json []: nothing -> string {
  if (inhibited?) {
    {text: "\u{f06e}", detail: "on", tooltip: "Idle inhibited", class: "activated"}
  } else {
    {text: "", detail: "off", tooltip: "Idle not inhibited", class: "deactivated"}
  } | to json --raw
}

def refresh [] {
  ^$BRIDGE push idle (status-json)
}

def main [] { print (status-json) }

def "main toggle" [] {
  if (inhibited?) {
    ^$SYSTEMCTL --user stop idle-inhibit.service | complete | ignore
  } else {
    ^$SYSTEMCTL --user start idle-inhibit.service | complete | ignore
  }
  refresh
}
