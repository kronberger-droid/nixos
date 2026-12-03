# P14E install checklist

Disk layout is declarative (`modules/system/boot/disk-layout.nix`) and `/` is
a tmpfs (`modules/system/boot/ephemeral-root.nix`): the disk holds `/persist`,
and `/nix`, `/home` and the listed state are bound in from it. This config
only boots on a disk that disko has formatted that way: do not rebuild the old
ext4-root install from it.

Shells: P14E and intelNuc run nu as the login shell. The live stick opens in
nu as well; its commands here are sh, so type `bash` there first (see
`hosts/recovery/INSTALL.md`).

## Before wiping (on the old P14E, nu)

The reinstall destroys the whole disk, `/home` included. Nothing below is
optional, and each step ends in a check: a backup that was never read back
is a hope.

`$dst` is a directory on the external disk, `let dst = "/run/media/kronberger/<label>/P14E"`.
The backup is one tar archive, not a file tree: the disk is not a Linux
filesystem (`findmnt` says `fuseblk`, so NTFS through FUSE), where rsync
failed on the first hard link ("Operation not permitted") and does not
keep owners and modes. Inside an archive they all survive,
whatever the disk is formatted as.

- [ ] Close what writes to home while it is copied: browser, Steam, Zotero,
      Obsidian, and `systemctl --user stop syncthing`
- [ ] Unpushed work, so that it also exists somewhere that is not this
      backup. Lists every repo with commits no remote has:
      ```nu
      glob ~/Projects/**/.git --depth 4 | path dirname | each {|r|
        let n = (git -C $r log --branches --not --remotes --oneline | lines | length)
        if $n > 0 { {repo: $r, unpushed: $n} }
      }
      ```
      Push those, or accept that the archive below is their only copy.
- [ ] Both homes. Caches and build output are left out (`.cargo/build` is
      where cargo's target directory points on these accounts, the registry
      is downloaded crate sources), everything else comes along, Steam
      library and flatpak app data (`~/.var`) included:
      ```nu
      mkdir $dst
      sudo tar -C /home --acls --xattrs -I 'zstd -T0' --exclude=.cache --exclude=target --exclude=node_modules --exclude=.cargo/build --exclude=.cargo/registry -cf $"($dst)/home.tar.zst" kronberger claude
      ```
      As root, since it reads both accounts and records their owners.
- [ ] Check the archive: it reads back whole, has a plausible size, and
      gives up a file:
      ```nu
      zstd -t $"($dst)/home.tar.zst"
      ls $"($dst)/home.tar.zst" | get size
      tar -I zstd -tf $"($dst)/home.tar.zst" | lines | length
      tar -I zstd -xOf $"($dst)/home.tar.zst" kronberger/.ssh/id_ed25519.pub
      ```
- [ ] The keys that are a pain to lose, checked by name in the archive:
      ```nu
      tar -I zstd -tf $"($dst)/home.tar.zst" | lines | where $it =~ '^kronberger/(\.ssh/id_|\.local/state/syncthing/.*pem)'
      ```
      `~/.ssh/id_ed25519` is in `modules/shared/ssh-keys.nix` and on
      GitHub, the Syncthing `cert.pem`/`key.pem` are the device ID in
      `modules/shared/syncthing-devices.nix`.
- [ ] Machine identity. Not in home, so the archive above does not have it,
      and the host key decrypts every agenix secret, the login password
      among them:
      ```nu
      let tmp = (mktemp -d)
      sudo tar -C / -czf $"($tmp)/P14E-identity.tgz" etc/ssh etc/machine-id var/lib/tailscale var/lib/iwd var/lib/bluetooth
      sudo chown kronberger $"($tmp)/P14E-identity.tgz"
      cp $"($tmp)/P14E-identity.tgz" $"($dst)/"
      scp $"($tmp)/P14E-identity.tgz" intelNuc:
      ssh intelNuc "tar -tzf P14E-identity.tgz" | lines | where $it =~ 'ssh_host_ed25519_key$'
      ```
      The last line has to print `etc/ssh/ssh_host_ed25519_key`. Two
      copies on purpose: intelNuc is the one the install pulls from, the
      disk is for when intelNuc is not reachable.
      The host key is P14E's recipient in `secrets/secrets.nix`,
      `/var/lib/tailscale` the tailnet IP in
      `modules/shared/syncthing-devices.nix`. iwd and bluetooth are
      convenience: wifi is up at first boot and nothing needs re-pairing.
- [ ] `sync`, then unmount the disk and unplug it before the stick goes in,
      so disko cannot be pointed at it by mistake

Not backed up, on purpose: the Secure Boot keys (`/var/lib/sbctl`) and the
TPM slot, which the new install makes again; system flatpaks, which the
config reinstalls; and the NetworkManager profiles in `/etc`, which iwd
replaced.

## Switching over

- [ ] Merge this branch, then build and flash the stick from it
      (`hosts/recovery/INSTALL.md`, Stick). From that merge on, do not
      `nixos-rebuild` the old install.

## Partition & install (on the live stick, sh)

The numbered steps are `hosts/recovery/INSTALL.md`; P14E's own parts are
here.

- [ ] Steps 1 and 2: network, `tailscale up`
- [ ] Step 3: `sudo disko --mode destroy,format,mount --flake /nixos-config#P14E`
      and set the LUKS passphrase when asked. `findmnt -R /mnt` shows a
      tmpfs at `/mnt`, ext4 at `/mnt/persist`, vfat at `/mnt/boot`
- [ ] Put `/nix` and `/home` on the disk. disko mounts filesystems, not the
      two binds, and without this the whole install goes into the tmpfs
      and is gone at reboot:
      ```sh
      sudo mkdir -p /mnt/persist/nix /mnt/persist/home /mnt/nix /mnt/home
      sudo mount --bind /mnt/persist/nix /mnt/nix
      sudo mount --bind /mnt/persist/home /mnt/home
      findmnt /mnt/nix          # SOURCE ends in [/nix], on /dev/mapper/pool-persist
      ```
- [ ] Steps 4 and 5: `swapon /dev/pool/swap`, build dir bind mounts, with
      the scratch directory at `/mnt/persist/scratch` instead of
      `/mnt/scratch`, which is RAM here
- [ ] Step 6: bring the identity back into `/mnt/persist`, not `/mnt/etc`.
      Push the tarball from intelNuc (`scp P14E-identity.tgz nixos@<live-ip>:`),
      then on the stick:
      ```sh
      sudo tar -C /mnt/persist -xzf ~/P14E-identity.tgz
      sudo ls -l /mnt/persist/etc/ssh/ssh_host_ed25519_key   # 600 root:root
      cat /mnt/persist/etc/machine-id                        # 32 hex digits
      ```
      Before installing: agenix decrypts with this key, so without it the
      first boot has none of its secrets and no login password. With no
      tarball, at least `systemd-id128 new | sudo tee /mnt/persist/etc/machine-id`.
- [ ] Set `boot.lanzaboote.autoGenerateKeys.enable = true` in
      `/nixos-config/hosts/P14E/configuration.nix` for the install (see
      Secure Boot below)
- [ ] Step 7: `sudo nixos-install --flake /nixos-config#P14E --max-jobs 1 --cores 8 --no-root-passwd`
- [ ] Step 8: drop the scratch space (`/mnt/persist/scratch`)

## First boot

The first boot asks for the LUKS passphrase: nothing is enrolled in the TPM
yet.

- [ ] `findmnt /` says tmpfs; `findmnt /nix /home` both on `pool-persist`
- [ ] `systemctl --failed` is empty, and `ls -l /run/secrets` has the
      secrets (the host key was found under `/persist`)
- [ ] Restore home from the external disk (`$src` = the `P14E` directory
      on it), as root so ownership survives, then log out and in:
      `sudo tar -C /home --acls --xattrs -I zstd -xpf $"($src)/home.tar.zst"`
- [ ] Reboot once and check what the wipe took. `tailscale status` is the
      same node, wifi reconnects on its own, `journalctl -b -1` shows the
      boot before, `id kronberger` is still 1000
- [ ] `systemctl hibernate` once, to confirm resume from `/dev/pool/swap`
- [ ] Rest of the first boot: `hosts/recovery/INSTALL.md`, First boot

Something that forgot its state after a reboot is missing from the lists in
`ephemeral-root.nix`; the header there has the commands that find it.

## Secure Boot + TPM2 (lanzaboote)

The install goes through unsigned, and `generate-sb-keys.service` creates the
keys on the first boot. They land in `/persist/var/lib/sbctl`. The order
below matters: the TPM seals against PCR 7, the Secure Boot state.

- [ ] Drop `autoGenerateKeys` again, rebuild once (`nixos-rebuild switch`),
      so lanzaboote signs with the new keys; `sbctl verify` should list
      everything as signed
- [ ] Reboot into firmware setup, put Secure Boot into Setup Mode
- [ ] `sudo sbctl enroll-keys -m`
- [ ] Reboot into firmware setup, enable Secure Boot; `sbctl status` after
      boot should say enabled, user mode
- [ ] Check that unlocking is measured, before relying on it:
      `systemd-analyze pcrs 15` must **not** be all zeros. If it is, stop
      here and enroll nothing against PCR 15: the policy below would always
      hold and protect nothing (`boot/secureboot-tpm.nix` has the why)
- [ ] Only now enroll, against Secure Boot state and an untouched PCR 15:
      ```nu
      sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs=7+15:sha256=0000000000000000000000000000000000000000000000000000000000000000 /dev/disk/by-partlabel/disk-main-luks
      ```
- [ ] Reboot: no passphrase prompt. Keep the passphrase, it is the fallback
      after firmware updates change PCR 7.

## Hardware quirks

Settled on the first install and unchanged by this one: the UVC camera
(`uvc-camera.nix`), the per-profile panel scale in
`modules/home-manager/desktop/shikane.nix`, and `nix.settings.cores` for the
4c/8t CPU.

## If the host key was lost

- [ ] Put the new `/persist/etc/ssh/ssh_host_ed25519_key.pub` into
      `secrets/secrets.nix` and run `agenix -r` on intelNuc
