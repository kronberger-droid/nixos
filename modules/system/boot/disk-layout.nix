# Declarative disk layout via disko, for hosts that import this file:
#
#   ESP (vfat, /boot)
#   LUKS "nixos-root"
#     LVM vg "pool"
#       swap   fixed size, the hibernation resume device
#       root   ext4, everything that is left
#
# With `ephemeralRoot` (set by boot/ephemeral-root.nix, not by hand) the last
# LV is called "persist" and mounted at /persist, and / is a tmpfs:
#
#       swap     as above
#       persist  ext4, holds /nix, /home and the state that module lists
#
# One volume for all three instead of an LV each, so nothing has to guess
# how the disk splits between the store and home.
#
# Nothing here depends on the size of the disk, and nothing is mounted by
# UUID: disko derives the fileSystems, swapDevices and initrd LUKS entries
# from partition labels and LV names, all of which are known before the disk
# is formatted. That is what lets the recovery stick carry an install-ready
# config, where hardware-configuration.nix used to need UUIDs pasted back in
# after partitioning.
#
# LVM sits inside LUKS for the sake of swap. A swapfile on the root fs (what
# spectre does) needs a resume_offset, which only exists once the file
# does; a second LUKS partition would need its own unlock. An LV has a stable
# name, /dev/pool/swap, behind the one passphrase.
#
# The mapper name matches the laptops, so modules/profiles/secureboot-laptop.nix
# and the TPM enrollment steps apply unchanged.
#
# Install, from the recovery stick:
#   sudo install-host <host>
# which runs disko and everything after it (pkgs/install-host), and asks for
# the LUKS passphrase on the way. disko only ever runs when called like
# this; nixos-rebuild never repartitions, and editing this file does nothing
# to a disk that is already formatted.
#
# `system.build.installFacts` at the bottom is what that script reads: the
# few things about this host an installer has to know, taken from the
# evaluated config so that the two cannot drift apart.
#
# This sits on top of the host's hardware-configuration.nix, which stays a
# generated file. Regenerate it with
#   nixos-generate-config --no-filesystems --show-hardware-config
# since the default output declares fileSystems and swapDevices by UUID, and
# those collide with the ones disko derives here.
{
  lib,
  config,
  inputs,
  pkgs,
  ...
}: let
  cfg = config.disk-layout;

  # Binds the installer has to make by hand under /mnt, since disko mounts
  # filesystems only: /nix and /home on a tmpfs root. `nofail` ones are
  # conveniences of the running system (the sandbox's vault view), not
  # something an install writes through. Parents first.
  binds =
    lib.sort (a: b: lib.stringLength a.target < lib.stringLength b.target)
    (lib.mapAttrsToList (_: fs: {
        source = fs.device;
        target = fs.mountPoint;
      })
      (lib.filterAttrs
        (_: fs: lib.elem "bind" fs.options && !(lib.elem "nofail" fs.options))
        config.fileSystems));
in {
  imports = [inputs.disko.nixosModules.disko];

  # No defaults: these are the two facts that differ per machine, and a
  # guessed device is the wrong disk formatted.
  options.disk-layout = {
    device = lib.mkOption {
      type = lib.types.str;
      example = "/dev/disk/by-id/nvme-CT1000P3PSSD8_24344A99EF58";
      description = "Disk to install on. Use a by-id path, nvme0n1 can move.";
    };
    swapSize = lib.mkOption {
      type = lib.types.str;
      example = "20G";
      description = "Size of the swap LV. At least RAM, or hibernation fails when memory is full.";
    };
    ephemeralRoot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Mount / as a tmpfs and the big LV at /persist. Set by importing
        boot/ephemeral-root.nix, which also declares what is kept; on its
        own this leaves a system with no /nix.
      '';
    };
  };

  config.system.build.installFacts = pkgs.writeText "install-facts-${config.networking.hostName}.json" (builtins.toJSON {
    host = config.networking.hostName;
    disk = cfg.device;
    # Wipes, formats and mounts under /mnt. A store path, so building the
    # facts builds the script and its partitioning tools with it.
    diskoScript = "${config.system.build.destroyFormatMount}/bin/disko-destroy-format-mount";
    inherit binds;
    swap = map (s: s.device) config.swapDevices;
    # Where /etc and /var of the installed system are on the target disk:
    # the host key, machine-id and service state go under this.
    stateRoot =
      if cfg.ephemeralRoot
      then "/persist"
      else "";
    # null without lanzaboote, and then no Secure Boot keys are made.
    pkiBundle =
      if config.boot.lanzaboote.enable or false
      then config.boot.lanzaboote.pkiBundle
      else null;
  });

  config.disko.devices = {
    # mode=755: a tmpfs defaults to 1777, and sshd refuses a world-writable
    # /. The size caps stray writes, it is not reserved: an empty tmpfs
    # costs no RAM. /tmp is its own tmpfs (hardware/performance.nix).
    nodev = lib.mkIf cfg.ephemeralRoot {
      "/" = {
        fsType = "tmpfs";
        mountOptions = ["size=2G" "mode=755"];
      };
    };

    disk.main = {
      type = "disk";
      inherit (cfg) device;
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            # 1G, not the 512M intelNuc had: a kernel/initrd pair is ~60M and
            # that ESP filled at 8 generations.
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              # core/esp-permissions.nix forces the same mask on the running
              # system. Repeated here since disko also uses it for the mount
              # that nixos-install writes the random seed through.
              mountOptions = ["fmask=0077" "dmask=0077"];
            };
          };
          luks = {
            size = "100%";
            content = {
              type = "luks";
              name = "nixos-root";
              settings.allowDiscards = true;
              content = {
                type = "lvm_pv";
                vg = "pool";
              };
            };
          };
        };
      };
    };

    lvm_vg.pool = {
      type = "lvm_vg";
      lvs = {
        swap = {
          size = cfg.swapSize;
          content = {
            type = "swap";
            # Sets boot.resumeDevice. It has to be named, since zram is
            # active as swap too and auto-detection would not pick this one.
            resumeDevice = true;
          };
        };
        # disko creates the 100% LV last regardless of attribute order.
        ${
          if cfg.ephemeralRoot
          then "persist"
          else "root"
        } = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint =
              if cfg.ephemeralRoot
              then "/persist"
              else "/";
          };
        };
      };
    };
  };
}
