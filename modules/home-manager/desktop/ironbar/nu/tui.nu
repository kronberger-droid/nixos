#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Opens a TUI as a popup for the bar's modules: `tui wifi`, `tui audio` and so
# on. A second call closes it again, and so does moving the focus elsewhere.
#
# Each popup has an app-id of its own, `popup-<name>`, and niri.nix's window
# rules place and size it by that. app-id, not title: a TUI's title arrives via
# OSC after the window maps, too late for a rule.
#
# The TUIs go by store path, like every other script here: the bar's
# PATH is whatever the compositor handed systemd, and a bare name that is not
# on it fails inside the freshly spawned terminal, where nothing shows the
# error but the terminal's own splash.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const BOTTOM = "@bottom@/bin/btm"
const POPUPS = {
  # nmtui with the bar's colours, or impala once iwd replaces NetworkManager;
  # ironbar.nix picks.
  wifi: "@wifiTui@"
  audio: "@wiremix@/bin/wiremix"
  bluetooth: "@bluetui@/bin/bluetui"
  calendar: "@calcurse@/bin/calcurse"
}

# How long the terminal gets to open its window before the watcher gives up.
const OPEN_WITHIN = 30sec

use "@barLib@" *

# niri is called bare, as scratchpad.nu does: this only runs inside its
# session.
def close [id: int] {
  ^niri msg action close-window --id $id | complete | ignore
}

# Opens the popup and stays until it is closed, by itself or for losing focus.
def "main watch" [what: string] {
  let app_id = $"popup-($what)"
  let start = (date now)
  mut spawned = false
  mut id: any = null
  mut focused = false

  for line in (^niri msg --json event-stream | lines) {
    # Only once the stream talks, so that the window cannot open unseen.
    if not $spawned {
      spawn-terminal $app_id ($POPUPS | get $what)
      $spawned = true
    }
    let event = ($line | from json)

    if $id == null {
      let window = $event.WindowOpenedOrChanged?.window?
      if $window != null and $window.app_id? == $app_id {
        $id = $window.id
        # niri may report the focus before the window, so it is read off both.
        $focused = $window.is_focused
      } else if (date now) - $start > $OPEN_WITHIN {
        return
      }
      continue
    }

    if $event.WindowClosed?.id? == $id { return }
    if "WindowFocusChanged" in $event {
      if $event.WindowFocusChanged.id == $id {
        $focused = true
      } else if $focused {
        close $id
        return
      }
    }
  }
}

def main [what: string] {
  if $what == "monitor" {
    # Stays open without focus, like niri.nix's Mod+T.
    spawn-terminal sysmonitor $BOTTOM
    return
  }
  if $what not-in $POPUPS {
    error make {msg: $"unknown tui: ($what)"}
  }

  let windows = (^niri msg -j windows | complete)
  let open = (if $windows.exit_code == 0 { $windows.stdout | from json } else { [] }
    | where app_id? == $"popup-($what)")
  if ($open | is-not-empty) {
    close $open.0.id
    return
  }
  detach $env.CURRENT_FILE "watch" $what
}
