#!@nu@/bin/nu --no-std-lib

# install-host: put one of this flake's hosts on the disk it declares, from
# the recovery stick. Everything between "the stick has booted" and "reboot
# into the new system":
#
#   wipe, partition, format and mount     the host's disko layout
#   bind mounts                           /nix and /home on a tmpfs-root host
#   scratch space on the target disk      the stick's own / and /tmp are RAM
#   machine identity                      host key and machine-id, from a tarball
#   Secure Boot keys                      made now, so the first boot is signed
#   build and install                     evaluated here, built into the target
#
# What differs per host is not in this file. It is read from the host's
# `system.build.installFacts` (modules/system/boot/disk-layout.nix), so the
# installer cannot disagree with the config about where /nix lives.
#
# Not done here: the backup before, and the firmware menu and `enroll-tpm`
# after. hosts/recovery/INSTALL.md has the order.
#
# tests/install-host.nix runs this in a VM, reboot and TPM enrollment
# included. Run it before trusting the script with a real disk:
#   nix build .#install-test

const SCRATCH_TARGETS = ["/nix/var/nix/builds" "/tmp"]
const NIX = [--extra-experimental-features "nix-command flakes"]

def step [msg: string] {
  print $"(ansi green_bold)==>(ansi reset) ($msg)"
}

def note [msg: string] {
  print $"(ansi yellow_bold)   !(ansi reset) ($msg)"
}

def fail [msg: string] {
  error make --unspanned {msg: $msg}
}

def mounted [path: string] {
  (^findmnt -n $path | complete).exit_code == 0
}

# A flake reference from what was typed: a directory becomes `path:`, since
# root will not read a git checkout that belongs to the live user.
def flake-ref [flake: string] {
  if ($flake | path expand | path type) == "dir" {
    $"path:($flake | path expand)"
  } else {
    $flake
  }
}

# Lazy: on a live system something always has a file open in /tmp, and a
# plain umount then fails with "target is busy" after a finished install.
def drop-scratch [scratch: string] {
  for d in $SCRATCH_TARGETS {
    if (mounted $d) { ^umount --lazy $d }
  }
  if ($scratch | path exists) { ^rm -rf $scratch }
}

# Install HOST from this stick onto the disk its config names.
def main [
  host: string # name under nixosConfigurations
  --flake: string = "/nixos-config" # flake to install from: a directory or a flake reference
  --identity: path # tarball of etc/ssh, etc/machine-id and var/lib state from the old install
  --facts: path # a prebuilt system.build.installFacts, skips evaluating it
  --system: path # a prebuilt system closure, skips evaluating and building it
  --root: string = "/mnt" # where the target is mounted
  --yes # no questions: the test's switch, not for a real disk
] {
  if (^id -u | str trim) != "0" {
    fail "run as root: sudo install-host <host>"
  }
  if (sys host | get hostname) == $host {
    fail $"this machine is ($host): install-host runs from the recovery stick, not from the system it replaces"
  }
  if (mounted $root) {
    fail $"($root) is already mounted, from an earlier attempt? `umount -R ($root)` first"
  }
  let flake = (flake-ref $flake)

  let facts_file = if $facts != null {
    $facts
  } else {
    step $"evaluating what ($host) needs \(a few minutes\)"
    ^nix ...$NIX build --no-link --print-out-paths $"($flake)#nixosConfigurations.($host).config.system.build.installFacts" | str trim
  }
  let f = (open --raw $facts_file | from json)
  if $f.host != $host {
    fail $"($facts_file) describes ($f.host), not ($host)"
  }
  if not ($f.disk | path exists) {
    fail $"($f.disk) is not here: wrong machine, or the disk's by-id path in the config is stale"
  }

  step $"($host) goes onto ($f.disk), which is wiped"
  ^lsblk -o NAME,SIZE,TYPE,MODEL,MOUNTPOINTS $f.disk
  if not $yes {
    if (input $"Type the host name \(($host)\) to wipe this disk: ") != $host {
      fail "not confirmed, nothing touched"
    }
  }

  step "partitioning, formatting, mounting"
  ^$f.diskoScript --yes-wipe-all-disks

  # disko mounts filesystems. A bind is none, and on a tmpfs root /nix is
  # one: without it the whole install lands in RAM and is gone at reboot.
  for b in $f.binds {
    step $"binding ($b.target) from ($b.source)"
    ^mkdir -p $"($root)($b.source)" $"($root)($b.target)"
    ^mount --bind $"($root)($b.source)" $"($root)($b.target)"
  }

  # disko turns swap on while mounting; this only catches one it skipped.
  for s in $f.swap {
    let active = (^swapon --show=NAME --noheadings | lines | each {|l| $l | str trim })
    if ($s | path expand) not-in $active and $s not-in $active {
      let r = (^swapon $s | complete)
      if $r.exit_code != 0 { note $"swap ($s) not active: ($r.stderr | str trim)" }
    }
  }

  let state = $"($root)($f.stateRoot)"
  let scratch = $"($state)/.install-scratch"
  step $"build space on the target disk \(($scratch)\)"
  for d in $SCRATCH_TARGETS {
    ^mkdir -p $"($scratch)($d)" $d
    ^mount --bind $"($scratch)($d)" $d
  }
  # mkdir made it root's 0755, and nix evaluates as whoever calls it.
  ^chmod 1777 /tmp

  let out = try {
    if $identity != null {
      step $"restoring the machine identity into ($state)"
      ^mkdir -p $state
      ^tar -C $state -xzf $identity
      if not ($"($state)/etc/ssh/ssh_host_ed25519_key" | path exists) {
        fail $"($identity) has no etc/ssh/ssh_host_ed25519_key"
      }
    } else {
      note "no --identity: this install makes new keys. The secrets are encrypted to"
      note "the old one, so the first boot has none of them and no login password."
      note "hosts/recovery/INSTALL.md, A new identity, makes the keys beforehand."
      if not $yes {
        if (input "Type `new` to go on with a new identity: ") != "new" {
          fail "stopped before installing; the disk is formatted and mounted"
        }
      }
    }
    # A tmpfs root has no /etc to keep the id in, and impermanence binds
    # the file before systemd starts, so it has to exist by then.
    let machine_id = $"($state)/etc/machine-id"
    if $f.stateRoot != "" and not ($machine_id | path exists) {
      ^mkdir -p ($machine_id | path dirname)
      ^systemd-id128 new | save --raw $machine_id
    }

    # With the keys in place lanzaboote signs during the install, so there
    # is no unsigned first generation and no rebuild to replace it.
    if $f.pkiBundle != null {
      let bundle = $"($root)($f.pkiBundle)"
      if ($"($bundle)/keys" | path exists) {
        step "Secure Boot keys: kept, they came with the identity"
      } else {
        step $"creating Secure Boot keys in ($bundle)"
        ^mkdir -p $bundle
        ^chmod 700 $bundle
        let conf = $"($scratch)/sbctl.yaml"
        $"keydir: ($bundle)/keys\nguid: ($bundle)/GUID\n" | save --force $conf
        ^sbctl --config $conf --disable-landlock create-keys
      }
    }

    let out = if $system != null {
      $system
    } else {
      # Not `nixos-install --flake`: that evaluates with the store at $root,
      # where a source tree filtered during evaluation (the nushell build
      # makes one) cannot be read back, and it dies on "access to absolute
      # path ... is forbidden in pure eval mode". Evaluated against this
      # stick's own store it works, and the build still goes to the target.
      step $"evaluating ($host) \(a few minutes\)"
      let drv = (^nix ...$NIX eval --raw $"($flake)#nixosConfigurations.($host).config.system.build.toplevel.drvPath" | str trim)
      ^nix ...$NIX copy --derivation --no-check-sigs --to $"local?root=($root)" $drv
      step "building into the target disk"
      let cores = (sys cpu | length)
      ^nix ...$NIX build --store $root --no-link --print-out-paths --max-jobs 1 --cores $cores --extra-substituters "auto?trusted=1" $"($drv)^out" | str trim
    }

    step $"installing ($out)"
    # Prints `chown: invalid user: 'root:root'` for each persisted directory
    # on a tmpfs-root host. Harmless: the chroot has no /etc/passwd before
    # userborn has run once, and the directories are root's already.
    ^nixos-install --root $root --system $out --no-root-passwd --no-channel-copy
    $out
  } catch {|e|
    drop-scratch $scratch
    note $"failed with ($root) still mounted, to look around. `umount -R ($root)` before a retry."
    error make --unspanned {msg: $e.msg}
  }
  drop-scratch $scratch

  # The mistake this guards is an install that went into the tmpfs.
  let paths = (ls $"($root)/nix/store" | length)
  if $paths < 100 {
    fail $"only ($paths) paths in ($root)/nix/store: the system is not on the disk, do not reboot"
  }
  for b in $f.binds {
    if not (mounted $"($root)($b.target)") {
      fail $"($root)($b.target) is not mounted any more, do not reboot"
    }
  }

  step $"($host) is installed: ($paths) store paths on ($f.disk)"
  print "    Next: `reboot`, pull the stick, type the LUKS passphrase."
  print "    Then hosts/recovery/INSTALL.md, First boot."
}
