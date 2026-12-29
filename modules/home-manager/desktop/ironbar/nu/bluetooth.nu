#!@coreutils@/bin/env -S @nu@/bin/nu -n --no-std-lib

# waybar's `bluetooth` module. Its config:
#   format                      "<bt> on"
#   format-off / -disabled      "<bt-off> off"
#   format-connected            "<bt-connected> {device_alias}"
#   format-connected-battery    "<bt-connected> {device_alias} {battery}%"
#
# The battery is on the bar only from LOW down; the tooltip always has it.
#
# Power state comes from D-Bus, not `bluetoothctl show`, carried over from the
# old waybar.nix: BlueZ 5.86 changed `show`'s output so the old grep never
# matched and the toggle only ever powered on. `bluetoothctl` is still fine
# for reading the device list and battery level, which have not moved.

# Binaries by store path; see ironbar.nix for why these are consts and not
# spelled inline at the call sites.
const BLUETOOTHCTL = "@bluez@/bin/bluetoothctl"
const BUSCTL       = "@systemd@/bin/busctl"
const BRIDGE       = "@bridge@"

const LOW = 20

# The adapter's object path, looked up on every call instead of assumed to be
# hci0. When the controller resets (firmware reload, USB re-enumeration) the
# kernel hands it the next free index, so it comes back as hci1 and a fixed
# path reads as "off" until reboot. null when BlueZ has no adapter at all.
def adapter []: nothing -> any {
  let out = (^$BUSCTL --system tree org.bluez --list | complete)
  if $out.exit_code != 0 { return null }
  $out.stdout | lines | where {|l| $l =~ '^/org/bluez/hci\d+$' } | get 0?
}

def powered? []: nothing -> bool {
  let path = (adapter)
  if $path == null { return false }
  let out = (^$BUSCTL --system get-property org.bluez $path org.bluez.Adapter1 Powered | complete)
  ($out.stdout | str trim) == "b true"
}

# "Device CC:98:8B:3D:E3:99 WH-1000XM3" -> {mac, alias}
def connected []: nothing -> list {
  let out = (^$BLUETOOTHCTL devices Connected | complete)
  if $out.exit_code != 0 { return [] }
  $out.stdout
  | lines
  | where {|l| $l | str starts-with "Device " }
  | each {|l|
      let parts = ($l | split row " ")
      {mac: ($parts | get 1), alias: ($parts | skip 2 | str join " ")}
    }
}

# "Battery Percentage: 0x46 (70)" -> 70
def battery [mac: string]: nothing -> any {
  let out = (^$BLUETOOTHCTL info $mac | complete)
  if $out.exit_code != 0 { return null }
  let line = ($out.stdout | lines | where {|l| $l | str contains "Battery Percentage" } | get 0?)
  if $line == null { return null }
  let m = ($line | parse --regex '\((?<pct>\d+)\)' | get 0?)
  if $m == null { null } else { $m.pct | into int }
}

# waybar refreshed on a signal; the bar has none, so the new state is pushed
# straight to it. Without this the 5s interval makes a
# right-click look like it did nothing, which is what it looked like.
#
# BlueZ settles the Powered property a moment after bluetoothctl returns, so
# this waits for the value to actually change rather than reading it back
# immediately and pushing the old one.
def refresh [] {
  ^$BRIDGE push bluetooth (status-json)
}

def status-json []: nothing -> string {
  if (not (powered?)) {
    return ({text: "\u{f00b2}", tooltip: "Bluetooth off", class: "off"} | to json --raw)
  }

  let devs = (connected)

  if ($devs | is-empty) {
    return ({text: "\u{f00af}", tooltip: "Bluetooth on, nothing connected", class: "on"} | to json --raw)
  }

  let devs = ($devs | insert batt {|d| battery $d.mac })
  let batt = ($devs | get batt | compact | append 100 | math min)
  let text = if $batt > $LOW {
    $"\u{f00b1}"
  } else {
    $"\u{f00b1} ($batt)%"
  }

  {
    text: $text
    tooltip: ($devs | each {|x| if $x.batt == null { $x.alias } else { $"($x.alias): ($x.batt)%" } } | str join "\n")
    class: (if $batt > $LOW { "connected" } else { "warning" })
  } | to json --raw
}

def main [] {
  print (status-json)
}

def "main toggle" [] {
  let was = (powered?)
  if $was {
    ^$BLUETOOTHCTL power off | complete | ignore
  } else {
    ^$BLUETOOTHCTL power on | complete | ignore
  }

  for _ in 1..20 {
    if (powered?) != $was { break }
    sleep 50ms
  }
  refresh
}
