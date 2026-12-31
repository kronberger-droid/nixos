#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# The battery's charge. On the bar only from the warning level down, charging
# or not; the panel always has it. As ram.nu does it.
#
# battery.nu is the other half: it notifies, once per level.

const SUPPLIES = "/sys/class/power_supply"
const WARNING  = "@warning@"
const CRITICAL = "@critical@"

# Empty to full, spread evenly: 0-9% the first, 90% and up the last.
const GLYPHS = ["󱃍" "󰁺" "󰁼" "󰁽" "󰁾" "󰁿" "󰂀" "󰂁" "󰂂" "󰁹"]
const CHARGING = "󰂄"

def main [] {
  let dir = (glob $"($SUPPLIES)/BAT*" | get 0?)
  # A read can fail for a moment around a resume. Without output the bridge
  # leaves the last reading up.
  let now = (try {
    {
      pct: (open --raw ($dir | path join capacity) | str trim | into int)
      status: (open --raw ($dir | path join status) | str trim)
    }
  } catch { null })
  if $now == null { return }

  let charging = $now.status == "Charging"
  let low = $now.pct <= ($WARNING | into int)
  let glyph = if $charging { $CHARGING } else { $GLYPHS | get ([($now.pct // 10) 9] | math min) }
  let reading = $"($now.pct)% ($glyph)"
  print ({
    text: (if $low { $reading } else { "" })
    detail: (if $charging { $reading } else { $"($now.pct)%" })
    tooltip: $"Battery: ($now.pct)%, ($now.status | str lowercase)"
    class: (if $charging or not $low { "" } else if $now.pct <= ($CRITICAL | into int) { "critical" } else { "warning" })
  } | to json --raw)
}
