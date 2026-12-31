#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# waybar's custom/mpris, reimplemented on playerctl.
#
# waybar ran `waybar-mpris --order SYMBOL:PLAYER --separator '' --autofocus
# --pause <glyph> --play <glyph>` piped through `sd` to rename chromium/chrome
# to Brave. That binary is a singleton with an IPC socket (which is what its
# `--send toggle` talks to), so a second instance produces nothing while waybar
# holds the first. playerctl has no such constraint, which is what let this be
# developed and tested while waybar was still running.
#
# `--follow` blocks and waits even when no player exists, so this stays alive
# and starts emitting when one appears; exactly what `bridge listen` wants.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const PLAYERCTL = "@playerctl@/bin/playerctl"
const BUSCTL = "@systemd@/bin/busctl"

use "@barLib@" *

def render [line: string]: nothing -> string {
  let parts = ($line | split row "|")
  let status = ($parts | get 0? | default "" | str trim)
  let player = ($parts | get 1? | default "" | str trim)
  let instance = ($parts | get 2? | default "" | str trim)

  if ($player | is-empty) {
    return ({text: "", tooltip: "", class: "none"} | to json --raw)
  }

  # waybar piped through `sd '[Cc]hromium|chrome' 'Brave'`, from when Brave was the browser; nushell's own
  # replace does it without the extra dependency, as the other nu ports of
  # waybar's helpers do.
  let name = ($player | str replace --all --regex '[Cc]hromium|chrome' 'Helium')

  # waybar-mpris shows --play while playing and --pause otherwise.
  let symbol = if $status == "Playing" { "" } else { "" }

  {
    text: $"($symbol) ($name)"
    tooltip: $"($name): ($status)"
    class: ($status | str lowercase)
    # For `focus`: the player on show.
    detail: $instance
  } | to json --raw
}

def main [] {
  ^$PLAYERCTL -f '{{status}}|{{playerName}}|{{playerInstance}}' metadata --follow
  | lines
  | each {|line| print (render $line) }
  | ignore
}

# waybar: on-click = --send toggle.
def "main toggle" [] {
  ^$PLAYERCTL play-pause | complete | ignore
}

# waybar: on-click-right = --send player-next, which cycles between *players*.
# playerctl has no direct equivalent, and skipping the track is the more useful
# binding on a right-click, so this deviates deliberately.
def "main next" [] {
  ^$PLAYERCTL next | complete | ignore
}

# Focuses the window of the player the bar shows. Its process owns the window
# or, for a player in a terminal, descends from the one that does. Without a
# window, as with Spotifast in the tray, the player is asked to open one.
def "main focus" [] {
  let instance = (get-var "mpris_detail")
  if $instance == "" { return }
  let name = $"org.mpris.MediaPlayer2.($instance)"

  let windows = (^niri msg -j windows | from json)
  let owner = (^$BUSCTL --user --json=short call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus GetConnectionUnixProcessID s $name | complete)
  if $owner.exit_code != 0 { return }
  let pids = ($windows | get pid)
  mut pid = ($owner.stdout | from json | get data.0)
  while $pid > 1 and $pid not-in $pids { $pid = (parent $pid) }

  # A browser has one process for all its windows. The one playing has the
  # track in its title while that tab is in front; else the one focused last.
  let window_pid = $pid
  let track = (^$PLAYERCTL -p $instance metadata title | complete).stdout | str trim
  let target = ($windows | where pid == $window_pid
    | sort-by --reverse {|w| $track != "" and (($w.title? | default "") has $track) } {|w| $w.focus_timestamp?.secs? | default 0 }
    | get 0?)

  if $target != null {
    ^niri msg action focus-window --id $target.id | complete | ignore
  } else {
    ^$BUSCTL --user call $name /org/mpris/MediaPlayer2 org.mpris.MediaPlayer2 Raise | complete | ignore
  }
}
