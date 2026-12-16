# P14E install checklist

Disk layout is declarative (`modules/system/boot/disk-layout.nix`) and `/` is
a tmpfs (`modules/system/boot/ephemeral-root.nix`): the disk holds `/persist`,
and `/nix`, `/home` and the listed state are bound in from it. This config
only boots on a disk that disko has formatted that way.

Shells: P14E and intelNuc run nu as the login shell, and so does the live
stick. Everything here is nu.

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
      sudo tar -C /home --acls --xattrs -I 'zstd -T0' --exclude=.cache --exclude=target --exclude=node_modules --exclude=.cargo/build --exclude=.cargo/registry --exclude=claude/Documents/notes/general-vault -cf $"($dst)/home.tar.zst" kronberger claude
      ```
      As root, since it reads both accounts and records their owners.
      The last exclude is the sandbox's bind mount of the vault: without it
      the vault is archived twice, and the second copy fails to restore
      onto the read-only `.obsidian` there.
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
      and `identity.txt` in it decrypts every secret this host reads, the
      login password among them. From `/persist`, since the keys are not
      under `/` at all:
      ```nu
      let tmp = (mktemp -d)
      sudo tar -C /persist -czf $"($tmp)/P14E-identity.tgz" etc/ssh etc/machine-id var/lib/agenix var/lib/tailscale var/lib/iwd var/lib/bluetooth
      sudo chown kronberger $"($tmp)/P14E-identity.tgz"
      cp $"($tmp)/P14E-identity.tgz" $"($dst)/"
      scp $"($tmp)/P14E-identity.tgz" intelNuc:
      ssh intelNuc "tar -tzf P14E-identity.tgz" | lines | where $it =~ '(ssh_host_ed25519_key|identity.txt)$'
      ```
      The last line has to print `etc/ssh/ssh_host_ed25519_key` and
      `var/lib/agenix/identity.txt`. Two copies on purpose: intelNuc is the
      one the install pulls from, the disk is for when intelNuc is not
      reachable.
      The agenix identity is P14E's recipient in
      `secrets/pq-recipients.nix`, the host key is in
      `modules/shared/host-keys.nix` for offloading builds, and
      `/var/lib/tailscale` is the tailnet IP in
      `modules/shared/syncthing-devices.nix`. iwd and bluetooth are
      convenience: wifi is up at first boot and nothing needs re-pairing.
- [ ] `sync`, then unmount the disk and unplug it before the stick goes in,
      so disko cannot be pointed at it by mistake

Not backed up, on purpose: the Secure Boot keys (`/var/lib/sbctl`) and the
TPM slot, which the new install makes again; system flatpaks, which the
config reinstalls.

## Switching over

- [ ] `nix build .#install-test -L` on intelNuc: the installer run in a VM
      (`hosts/recovery/INSTALL.md`, Before). Go on only if it passes
- [ ] Build and flash the stick from the same commit
      (`hosts/recovery/INSTALL.md`, Stick)

## Install (on the live stick)

`hosts/recovery/INSTALL.md`, Install, with these two lines for steps 3 and 4:

```nu
scp P14E-identity.tgz nixos@<live-ip>:                    # on intelNuc
sudo install-host P14E --identity ~/P14E-identity.tgz     # on the stick
```

The tarball goes under `/mnt/persist`, which is where this host keeps `/etc`
and `/var` state; the script knows that from the config.

## First boot

The first boot asks for the LUKS passphrase: nothing is enrolled in the TPM
yet.

- [ ] `df -hT / /nix /home /persist` says tmpfs for `/` and `pool-persist`
      for the rest, `systemctl --failed` is empty, and `sudo ls /run/secrets`
      has the secrets (the agenix identity was found under `/persist`)
- [ ] Restore home from the external disk (`$src` = the `P14E` directory
      on it), as root so ownership survives. Over ssh mount it by hand,
      udisks only answers a session at the machine:
      ```nu
      udisksctl mount -b /dev/sda1      # over ssh: sudo mount -o ro /dev/sda1 <dir>
      sudo tar -C /home --acls --xattrs -I zstd -xpf $"($src)/home.tar.zst"
      sudo systemctl restart home-manager-kronberger
      ```
      Then log out and in.
- [ ] `git pull` in `~/Projects/nix/nixos` **before any rebuild**. The
      checkout came back from the backup, so it can be older than what the
      stick installed
- [ ] Reboot once and check what the wipe took. `tailscale status` is the
      same node, wifi reconnects on its own, `journalctl --list-boots`
      still has the boots before, the greeter offers the last user
- [ ] `systemctl hibernate` once, to confirm resume from `/dev/pool/swap`
- [ ] Rest of the first boot: `hosts/recovery/INSTALL.md`, First boot

Something that forgot its state after a reboot is missing from the lists in
`ephemeral-root.nix`; the header there has the commands that find it.

## Secure Boot + TPM2

`hosts/recovery/INSTALL.md`, Secure Boot + TPM2. PCR 15 read `31e8542e...`
after boot on this machine, so the unlock is measured and `enroll-tpm` goes
through.

## Hardware quirks

Settled on the first install and unchanged by this one: the UVC camera
(`uvc-camera.nix`), the per-profile panel scale in
`modules/home-manager/desktop/shikane.nix`, and `nix.settings.cores` for the
4c/8t CPU.

## If the identity was lost

- [ ] Make a new one before the install: `hosts/recovery/INSTALL.md`, A new
      identity. intelNuc can re-key everything P14E reads
- [ ] `mullvad-wg-key-P14E.age` and an rbw device ID survive, since intelNuc
      reads them too
