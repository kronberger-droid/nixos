# `install-host` end to end, in a VM: the script installs a small host onto
# an empty virtual disk, the VM boots from that disk, the TPM slot is
# enrolled, and it boots again without a passphrase.
#
# The host under test is not one of the real ones (those need secrets and
# hours of closure). It is a bare system on the same modules a real install
# stands on: boot/disk-layout.nix with the tmpfs root of
# boot/ephemeral-root.nix, lanzaboote and the TPM unlock from
# boot/secureboot-tpm.nix, userborn from core/activation.nix. What the test
# pins down is what went wrong, or could have, on the P14E install:
#
#   - the install lands on the disk, not in the tmpfs at /mnt
#   - the identity tarball ends up where the booted system looks for it
#   - the first boot is signed, with no autoGenerateKeys round
#   - / is a tmpfs: a file in /etc is gone after a reboot, one in a
#     persisted directory is not, and uids and the machine-id stay put
#   - the TPM releases the key at boot and refuses it afterwards, which is
#     the whole point of sealing against PCR 15
#
# Not covered: the script evaluating and building a flake on its own (the
# VM has no network, so facts and system are handed in prebuilt, as
# `--facts` and `--system`), Secure Boot enforcement by the firmware, and
# the agenix side of the host key.
#
# Not part of `nix flake check`. Run it before an install:
#   nix build .#install-test
{
  pkgs,
  inputs,
}: let
  lib = pkgs.lib;
  passphrase = "correct horse battery staple";
  luksDevice = "/dev/disk/by-partlabel/disk-main-luks";

  target = inputs.nixpkgs.lib.nixosSystem {
    inherit (pkgs.stdenv.hostPlatform) system;
    specialArgs = {inherit inputs;};
    modules = [
      ({modulesPath, ...}: {
        imports = [
          (modulesPath + "/testing/test-instrumentation.nix")
          (modulesPath + "/profiles/qemu-guest.nix")
          ../modules/system/boot/disk-layout.nix
          ../modules/system/boot/ephemeral-root.nix
          ../modules/system/boot/secureboot-tpm.nix
          ../modules/system/core/activation.nix
          # ephemeral-root.nix sets where the identity lives.
          inputs.agenix.nixosModules.default
          ../modules/system/security/agenix-identity.nix
        ];

        networking.hostName = "testhost";
        disk-layout = {
          device = "/dev/vda";
          swapSize = "512M";
        };
        # disko asks for the passphrase on a real install. Here it reads it.
        disko.devices.disk.main.content.partitions.luks.content.passwordFile = "/tmp/luks-pass";

        boot.initrd.availableKernelModules = ["tpm_tis" "tpm_crb"];

        # sshd is what makes the host key, at the path ephemeral-root.nix
        # gives it. The install restores one; the boot must not replace it.
        services.openssh.enable = true;

        users.users.alice = {
          isNormalUser = true;
          password = "alice";
        };
        # No fixed uid: numbered at first boot, and has to keep the number.
        users.users.drifter = {
          isSystemUser = true;
          group = "drifter";
        };
        users.groups.drifter = {};

        documentation.enable = false;
        system.stateVersion = lib.trivial.release;
      })
    ];
  };

  inherit (target.config.system.build) toplevel installFacts;

  # Installer and target are the same machine, booted from different disks:
  # the same virtual disk as vda, the same emulated TPM.
  common = {
    virtualisation = {
      diskImage = "./target.qcow2";
      diskSize = 10 * 1024;
      memorySize = 3072;
      cores = 4;
      qemu.options = [
        "-chardev socket,id=chrtpm,path=$NIX_BUILD_TOP/swtpm-sock"
        "-tpmdev emulator,id=tpm0,chardev=chrtpm"
        "-device tpm-tis,tpmdev=tpm0"
      ];
    };
  };
in
  pkgs.testers.runNixOSTest {
    name = "install-host";

    nodes.installer = {pkgs, ...}: {
      imports = [common];

      # Its own root on a second, small disk, so that the target is vda
      # both now and when it boots on its own.
      virtualisation = {
        emptyDiskImages = [1024];
        rootDevice = "/dev/vdb";
        fileSystems."/".autoFormat = true;
      };

      nix = {
        enable = true;
        settings = {
          substituters = lib.mkForce [];
          experimental-features = ["nix-command" "flakes"];
        };
      };

      environment.systemPackages = [
        (pkgs.callPackage ../pkgs/install-host {})
        pkgs.sbctl
      ];

      # No network in here: what gets installed has to be in the store
      # already. The facts pull in the disko script.
      system.extraDependencies = [toplevel installFacts];
    };

    nodes.target = {
      imports = [common];
      virtualisation = {
        useBootLoader = true;
        useEFIBoot = true;
        useDefaultFilesystems = false;
        efi.keepVariables = false;
        # Never mounted: the disk brings its own config. The option just
        # has to be set.
        fileSystems."/" = {
          device = "/dev/disk/by-label/unused";
          fsType = "ext4";
        };
      };
    };

    testScript = ''
      import os
      import subprocess
      import time

      tpm_dir = os.environ["NIX_BUILD_TOP"]
      os.mkdir(f"{tpm_dir}/swtpm")


      def start_tpm():
          """A fresh swtpm on the same state: PCRs reset, the seed stays."""
          sock = f"{tpm_dir}/swtpm-sock"
          if os.path.exists(sock):
              os.unlink(sock)
          proc = subprocess.Popen([
              "${pkgs.swtpm}/bin/swtpm", "socket",
              "--tpmstate", f"dir={tpm_dir}/swtpm",
              "--ctrl", f"type=unixio,path={tpm_dir}/swtpm-sock",
              "--terminate",
              "--tpm2",
          ])
          for _ in range(50):
              if os.path.exists(sock):
                  return
              if proc.poll() is not None:
                  raise Exception("swtpm did not start")
              time.sleep(0.1)
          raise Exception("swtpm made no socket")


      def boot_target(passphrase):
          start_tpm()
          target.start()
          if passphrase is not None:
              target.wait_for_console_text("Please enter passphrase")
              target.send_console(passphrase + "\n")
          # Short of the default hour: a prompt nobody answers must fail.
          target.wait_for_unit("multi-user.target", timeout=600)


      def pcr15():
          return target.succeed("cat /sys/class/tpm/tpm0/pcr-sha256/15").strip()


      start_tpm()
      installer.start()
      installer.wait_for_unit("multi-user.target")
      installer.succeed("udevadm settle")

      with subtest("install-host puts the system on the disk"):
          installer.succeed("echo -n '${passphrase}' > /tmp/luks-pass")
          installer.succeed(
              "mkdir -p /root/id/etc/ssh /root/id/var/lib/tailscale",
              "ssh-keygen -q -t ed25519 -N ''' -f /root/id/etc/ssh/ssh_host_ed25519_key",
              "systemd-id128 new > /root/id/etc/machine-id",
              "echo node > /root/id/var/lib/tailscale/tailscaled.state",
              "tar -C /root/id -czf /root/identity.tgz etc var",
          )
          installer.succeed(
              "install-host testhost --yes --identity /root/identity.tgz"
              " --facts ${installFacts} --system ${toplevel} >&2"
          )

      with subtest("on the disk, not in the tmpfs, and the scratch is gone"):
          assert "tmpfs" == installer.succeed("findmnt -no FSTYPE /mnt").strip()
          assert "pool-persist" in installer.succeed("findmnt -no SOURCE /mnt/nix")
          assert "pool-persist" in installer.succeed("findmnt -no SOURCE /mnt/home")
          installer.succeed("test -e /mnt/persist/nix/store/$(basename ${toplevel})")
          installer.fail("test -e /mnt/persist/.install-scratch")
          installer.fail("findmnt /tmp")
          installer.succeed("test -d /mnt/persist/var/lib/sbctl/keys/db")

      host_key = installer.succeed("cat /root/id/etc/ssh/ssh_host_ed25519_key.pub").strip()
      machine_id = installer.succeed("cat /root/id/etc/machine-id").strip()

      with subtest("a second run refuses a mounted target"):
          installer.fail("install-host testhost --yes --facts ${installFacts} --system ${toplevel} >&2")

      installer.succeed("umount -R /mnt", "swapoff -a", "vgchange -an pool", "sync")
      installer.shutdown()

      target.state_dir = installer.state_dir

      with subtest("first boot: passphrase, tmpfs root, restored identity"):
          boot_target("${passphrase}")
          assert "tmpfs" == target.succeed("findmnt -no FSTYPE /").strip()
          assert "pool-persist" in target.succeed("findmnt -no SOURCE /nix")
          assert "pool-persist" in target.succeed("findmnt -no SOURCE /home")
          assert machine_id == target.succeed("cat /etc/machine-id").strip()
          target.wait_for_unit("sshd.service")
          assert host_key == target.succeed("cat /persist/etc/ssh/ssh_host_ed25519_key.pub").strip()
          assert "node" == target.succeed("cat /var/lib/tailscale/tailscaled.state").strip()
          target.succeed("swapon --show | grep -q dm-")
          target.succeed("id alice")

      with subtest("the first boot is signed already"):
          verify = target.succeed("sbctl verify 2>&1 || true")
          print(verify)
          assert "BOOTX64.EFI is signed" in verify, verify
          entry = [line for line in verify.splitlines() if "nixos-generation-1" in line]
          assert entry and "is signed" in entry[0], verify

      drifter = target.succeed("id -u drifter").strip()
      target.succeed("touch /etc/gone-after-reboot /var/lib/bluetooth/kept")

      with subtest("the unlock is measured, and enroll-tpm seals against it"):
          assert pcr15().strip("0") != "", "PCR 15 is zero after an unlock"
          target.fail("enroll-tpm >&2")
          target.succeed("PASSWORD='${passphrase}' enroll-tpm --allow-no-secure-boot >&2")

      target.shutdown()

      with subtest("second boot: no passphrase, and only what is listed survived"):
          boot_target(None)
          target.fail("test -e /etc/gone-after-reboot")
          target.succeed("test -e /var/lib/bluetooth/kept")
          assert machine_id == target.succeed("cat /etc/machine-id").strip()
          assert drifter == target.succeed("id -u drifter").strip()
          assert host_key == target.succeed("cat /persist/etc/ssh/ssh_host_ed25519_key.pub").strip()
          boots = int(target.succeed("journalctl --list-boots --no-pager -q | wc -l"))
          assert boots >= 2, f"journal knows {boots} boot(s), the first one is gone"

      with subtest("after the unlock the TPM refuses the key"):
          assert pcr15().strip("0") != ""
          enroll = "timeout 120 systemd-cryptenroll --tpm2-device=auto --wipe-slot=tpm2"
          # Unlocking through the TPM, with the 7+15 slot the only one
          # there: PCR 15 is no longer zero, so the key stays sealed.
          target.fail(f"{enroll} --unlock-tpm2-device=auto --tpm2-pcrs=7 ${luksDevice} >&2")
          # Control. With a slot sealed against PCR 7 alone (put there with
          # the passphrase) the very same unlock works, so the refusal
          # above was the PCR 15 policy and not a TPM this VM cannot use.
          # It also puts the real policy back.
          target.succeed(f"PASSWORD='${passphrase}' {enroll} --tpm2-pcrs=7 ${luksDevice} >&2")
          target.succeed(
              f"{enroll} --unlock-tpm2-device=auto --tpm2-pcrs=7+15:sha256={'0' * 64} ${luksDevice} >&2"
          )
    '';
  }
