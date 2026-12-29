#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Shows and hides Spotifast's window. The widget is a plain button with no
# status half.
#
# Spotifast lives in the tray (music.nix), and closing its window only hides
# it, so the music plays on.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const SPOTIFAST = "@spotifast@/bin/spotifast"
const SYSTEMCTL = "@systemd@/bin/systemctl"

const APP_ID = "spotifast"

def niri-json [what: string]: nothing -> any {
  let r = (^niri msg -j $what | complete)
  if $r.exit_code == 0 { $r.stdout | from json } else { null }
}

# Fails when no Spotifast is running.
def show []: nothing -> bool {
  (^$SPOTIFAST show | complete).exit_code == 0
}

def main [] {
  let focused = (niri-json "focused-window")
  if $focused != null and $focused.app_id? == $APP_ID {
    ^niri msg action close-window --id $focused.id | complete | ignore
    return
  }

  # Focused through niri when there is a window, which also switches to the
  # workspace it is on.
  let window = (niri-json "windows" | default [] | where app_id? == $APP_ID | get 0?)
  if $window != null {
    ^niri msg action focus-window --id $window.id | complete | ignore
    return
  }

  if (show) { return }
  # Quit from its tray menu, or crashed for good.
  ^$SYSTEMCTL --user restart spotifast.service | complete | ignore
  for _ in 1..20 {
    sleep 250ms
    if (show) { return }
  }
}
