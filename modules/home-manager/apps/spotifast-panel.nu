#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# Closes Spotifast's window once it loses the focus, which leaves it playing
# in the tray. Not while the marker exists: the desktop entry sets it (see
# music.nix) for a window that is to stay. It goes with the window, so the
# next one from the tray is a panel again.

const NIRI = "@niri@"

def main [] {
  let marker = ($env.XDG_RUNTIME_DIR | path join "spotifast-keep")
  # Its main and mini player windows share the app-id.
  mut ids = []
  mut focused = false

  for line in (^$NIRI msg --json event-stream | lines) {
    let event = ($line | from json)

    if "WindowsChanged" in $event {
      let windows = ($event.WindowsChanged.windows | where app_id? == "spotifast")
      $ids = ($windows | each {|w| $w.id })
      $focused = ($windows | any {|w| $w.is_focused })
    } else if "WindowOpenedOrChanged" in $event {
      let window = $event.WindowOpenedOrChanged.window
      if $window.app_id? == "spotifast" {
        $ids = ($ids | append $window.id | uniq)
        # niri may report the focus before the window.
        if $window.is_focused { $focused = true }
      }
    } else if "WindowClosed" in $event {
      let id = $event.WindowClosed.id
      if $id in $ids {
        $ids = ($ids | where {|i| $i != $id })
        if ($ids | is-empty) {
          $focused = false
          rm -f $marker
        }
      }
    } else if "WindowFocusChanged" in $event {
      let had_focus = $focused
      $focused = ($event.WindowFocusChanged.id in $ids)
      if $had_focus and (not $focused) and (not ($marker | path exists)) {
        for id in $ids {
          ^$NIRI msg action close-window --id $id | complete | ignore
        }
      }
    }
  }
}
