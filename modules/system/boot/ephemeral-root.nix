# Root on a tmpfs, for hosts on boot/disk-layout.nix. Everything under / is
# gone at power-off except what is named here, which lives on the one ext4
# volume at /persist:
#
#   /nix, /home   whole trees, bind-mounted
#   the lists     single directories and files of system state, bound in by
#                 the impermanence module
#
# The point is that the lists are the complete answer to "what on this
# machine is not in the flake". A service that keeps state and is not listed
# loses it at the next boot, which is how a gap shows up: as a service that
# forgot something, the first day, not as cruft found years later.
#
# /home stays whole on purpose. Wiping it too means listing every program's
# state by hand, and a miss there is lost work instead of a re-paired
# bluetooth mouse. The layout does not stand in the way of doing it later:
# it is this file's /home entry replaced by a list, no repartitioning.
#
# Only for a disk that disko formatted with `ephemeralRoot` on; a host does
# not switch into this, it is reinstalled (hosts/P14E/INSTALL.md).
#
# Adding state: `directories` for a service's /var/lib/<name>, checked with
#   findmnt -t tmpfs /        root is the tmpfs
#   sudo du -xsh /            what has been written to it since boot
#   sudo find / -xdev -type f -not -path '/tmp/*' -newer /persist/etc/machine-id
# the last one being the list of files that will not survive.
{inputs, ...}: let
  persist = "/persist";
in {
  imports = [inputs.impermanence.nixosModules.impermanence];

  disk-layout.ephemeralRoot = true;

  fileSystems = {
    # Mounted in the initrd: the ssh host key on it is the agenix identity
    # and decrypts the login password before userborn runs (core/users.nix),
    # and impermanence binds /etc/machine-id from it before systemd starts.
    ${persist} = {
      neededForBoot = true;
      # core/performance.nix sets this on /, which is the tmpfs here.
      options = ["noatime"];
    };
    # nixpkgs marks /nix as needed for boot by its path, and orders both
    # binds after /persist by their device.
    "/nix" = {
      device = "${persist}/nix";
      fsType = "none";
      options = ["bind"];
    };
    "/home" = {
      device = "${persist}/home";
      fsType = "none";
      options = ["bind"];
    };
  };

  # Read from /persist directly instead of through a bind mount over
  # /etc/ssh: agenix needs the key before any bind exists, and one path that
  # is right at every point of the boot beats two that agree later on.
  # age.identityPaths follows this list, after the PQ identity, which is
  # read from /persist for the same reason.
  security.agenixIdentity.path = "${persist}/var/lib/agenix/identity.txt";
  services.openssh.hostKeys = [
    {
      path = "${persist}/etc/ssh/ssh_host_ed25519_key";
      type = "ed25519";
    }
    {
      path = "${persist}/etc/ssh/ssh_host_rsa_key";
      type = "rsa";
      bits = 4096;
    }
  ];

  # passwd, group and shadow, linked into /etc by userborn. Kept so that
  # `passwd` sticks and, more to the point, so that uids do not move: a
  # system user without a fixed uid is numbered in order of creation, and on
  # an empty /etc that order is whatever this boot happened to be, while the
  # files it owns under /persist keep the old number. Same reason for a
  # direct path as the host keys: userborn runs before local-fs.target.
  services.userborn.passwordFilesLocation = "${persist}/var/lib/nixos";

  environment.persistence.${persist} = {
    # Keep the binds out of file managers and `df`.
    hideMounts = true;
    directories = [
      # Logs, and with systemd's own state the timer stamps
      # (Persistent=true), backlight and rfkill levels, coredumps and the
      # random seed.
      "/var/log"
      "/var/lib/systemd"
      # The config userborn applied last, which is how it tells a manual
      # `passwd` from a declarative change.
      "/var/lib/userborn"
      # The same directory passwordFilesLocation names above, bound to the
      # path impermanence checks for when it warns about uids that move.
      "/var/lib/nixos"
      # Secure Boot keys. lanzaboote signs with these on every rebuild
      # (boot/secureboot-tpm.nix points pkiBundle at the /persist path, this
      # entry is for the sbctl CLI, which looks here).
      {
        directory = "/var/lib/sbctl";
        mode = "0700";
      }
      # Node identity: losing it is a new device in the tailnet, with a new
      # IP that modules/shared/syncthing-devices.nix does not know.
      {
        directory = "/var/lib/tailscale";
        mode = "0700";
      }
      # Wifi networks and their PSKs, bluetooth pairings.
      {
        directory = "/var/lib/iwd";
        mode = "0700";
      }
      {
        directory = "/var/lib/bluetooth";
        mode = "0700";
      }
      # System-wide flatpak installs (Steam) and their remotes.
      "/var/lib/flatpak"
      # Printer queues added outside printer.nix, and their job history.
      "/var/lib/cups"
      # Battery history behind the charge estimates.
      "/var/lib/upower"
      # Firmware update history and pending updates.
      "/var/lib/fwupd"
      # Display calibration: the ICC profiles assigned per output.
      "/var/lib/colord"
      # Laptops: what tlp restores after sleep (charge thresholds, radios).
      "/var/lib/tlp"
      # The PIA region list and the port forward it last negotiated.
      "/var/lib/pia-vpn"
      # The user and session tuigreet's --remember offers at the next login.
      # Owned by the greeter, which nixpkgs' tmpfiles rule sets every boot.
      "/var/cache/tuigreet"
      # DynamicUser services keep their state here; systemd insists on 0700.
      {
        directory = "/var/lib/private";
        mode = "0700";
      }
    ];
    files = [
      # The journal directory is named after it, so a new id every boot
      # hides every earlier boot from `journalctl -b -1`.
      "/etc/machine-id"
    ];
  };
}
