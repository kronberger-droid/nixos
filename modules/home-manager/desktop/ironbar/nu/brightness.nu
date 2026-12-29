#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# The brightness keys: `brightness up` and `brightness down` go to the next
# multiple of 10%. Down stops at 1%, since 0 turns some panels off.
#
# logind writes the value. Sysfs itself is root's, and logind lets whoever
# owns the session set its backlight.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const BUSCTL = "@systemd@/bin/busctl"

const BACKLIGHTS = "/sys/class/backlight"

def step [direction: string] {
  let dir = (glob $"($BACKLIGHTS)/*" | get 0?)
  if $dir == null { return }
  let now = (open --raw ($dir | path join brightness) | str trim | into int)
  let max = (open --raw ($dir | path join max_brightness) | str trim | into int)

  let pct = ($now * 100 / $max | math round | into int)
  let target = if $direction == "up" {
    [(($pct // 10 + 1) * 10) 100] | math min
  } else {
    [((($pct + 9) // 10 - 1) * 10) 1] | math max
  }
  let value = ($target * $max / 100 | math round | into int)

  # `auto` is the caller's session, or the user's graphical one for a caller
  # outside any, which is what niri's children are.
  let args = [
    call org.freedesktop.login1 /org/freedesktop/login1/session/auto
    org.freedesktop.login1.Session SetBrightness ssu
    backlight ($dir | path basename) $value
  ]
  ^$BUSCTL ...$args
}

def "main up" [] { step up }
def "main down" [] { step down }

def main [] { print "usage: brightness (up | down)" }
