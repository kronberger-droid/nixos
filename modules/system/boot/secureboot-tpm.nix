# Lanzaboote Secure Boot plus TPM2 auto-unlock of the LUKS root. One module
# rather than two toggles, since the second is worthless without the first:
# the TPM seals the key against PCR 7, which records the Secure Boot state.
# With Secure Boot off, anything booted from a USB stick sees the same PCR 7
# and is handed the key.
#
# PCR 7 says the boot chain is ours. It does not say the disk is. Someone
# with the machine can put their own LUKS volume under the same partition
# label: our signed initrd fails the TPM unlock, asks for a passphrase, takes
# theirs, and runs their root with PCR 7 untouched, from where the TPM hands
# over the key to the real volume. So the key is also sealed against PCR 15
# being all zeros, and `tpm2-measure-pcr` below extends PCR 15 with the
# volume key of whatever gets unlocked. The key is then released once per
# boot, before anything from the disk has run, and never to what runs after.
#
# The crypttab option is the harmless half and is on for every host. The
# protection only exists once the slot is enrolled against both PCRs, which
# is per host and by hand (below). A slot enrolled against 7 alone keeps
# unlocking as before, and stays open to the swap.
#
# Expects the LUKS mapper to be called "nixos-root", which holds for the
# laptops' hand-made layout and for boot/disk-layout.nix alike.
#
# Neither half is finished by a rebuild. Keys have to be enrolled in the
# firmware and the TPM slot added, by hand, in this order:
#   sbctl enroll-keys -m        (firmware in Setup Mode)
#   enable Secure Boot in the firmware, reboot, `sbctl verify`
#   systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto \
#     --tpm2-pcrs=7+15:sha256=0000000000000000000000000000000000000000000000000000000000000000 \
#     /dev/disk/by-partlabel/disk-main-luks
# Enrolling the TPM before Secure Boot is on seals against the wrong PCR 7;
# it fails safe, back to the passphrase prompt, but has to be redone.
#
# Check the measuring half after any boot: `systemd-analyze pcrs 15` must
# not be all zeros. If it is, nothing extended it, the zero-PCR-15 policy is
# always satisfied, and the enrollment protects nothing.
{
  config,
  options,
  pkgs,
  lib,
  inputs,
  ...
}: let
  # boot/ephemeral-root.nix. Asked through `options` since the laptops that
  # predate disk-layout.nix do not have the option at all.
  ephemeralRoot = options ? disk-layout && config.disk-layout.ephemeralRoot;
in {
  imports = [inputs.lanzaboote.nixosModules.lanzaboote];

  boot = {
    # Lanzaboote replaces systemd-boot for Secure Boot. The menu settings
    # (editor off, timeout, generation limit) are boot-systemd.nix's.
    loader.systemd-boot.enable = lib.mkForce false;
    loader.efi.canTouchEfiVariables = false;
    lanzaboote = {
      enable = true;
      # On a tmpfs root /var/lib/sbctl is a bind mount that only exists on
      # the running system. nixos-install signs from inside a chroot where
      # it does not, so name the directory behind it.
      pkiBundle =
        if ephemeralRoot
        then "/persist/var/lib/sbctl"
        else "/var/lib/sbctl";
      inherit (config.boot.loader.systemd-boot) configurationLimit;
    };
    initrd.luks.devices."nixos-root" = {
      crypttabExtraOpts = ["tpm2-device=auto" "tpm2-measure-pcr=yes"];
      # disk-layout.nix sets this through disko, but the laptops predate it
      # and take their LUKS entry from the generated hardware file. Without
      # it the weekly fstrim stopped at dm-crypt and their SSDs never saw a
      # TRIM.
      allowDiscards = true;
      # Skip dm-crypt's kcryptd queues and encrypt inline. Those queues exist
      # for slow rotational disks; on NVMe they only add latency.
      bypassWorkqueues = true;
    };
    initrd.systemd.tpm2.enable = true;
  };

  # TPM2 support for Secure Boot + LUKS auto-unlock
  security.tpm2 = {
    enable = true;
    pkcs11.enable = false;
    tctiEnvironment.enable = true;
  };

  environment.systemPackages = [pkgs.sbctl];
}
