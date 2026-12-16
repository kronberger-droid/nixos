# intelNuc install checklist

Disk layout is declarative (`modules/system/boot/disk-layout.nix`), so there is
no manual partitioning and no UUIDs to copy back. This config only boots on a
disk that disko has formatted.

Shells: intelNuc, P14E and the live stick all run nu, so the commands here
are nu and anything after `ssh P14E` is parsed by nu (no `>` redirects).

## Before wiping (on the old intelNuc, nu)

- [ ] Push or bundle local-only git branches, or just take all of Projects:
      `rsync -aH --exclude target --exclude node_modules ~/Projects $"($dst)/"`
- [ ] Bulk data to the external disk (`$dst` = its mount point):
      ```nu
      rsync -aH --info=progress2 --exclude steamapps/shadercache --exclude logs ~/.local/share/Steam $"($dst)/"
      rsync -aH ~/.local/share/Terraria ~/.local/share/irrationalgames ~/.local/share/PrismLauncher ~/.config/unity3d ~/Public $"($dst)/"
      ```
      Native Linux games save in `~/.local/share` and `~/.config`, Proton
      games inside `steamapps/compatdata/<appid>/pfx`, which the first line
      covers. `appmanifest_*.acf` must come along or Steam re-downloads.
- [ ] Machine identity, to P14E rather than the external disk, since
      `/var/lib/agenix/identity.txt` decrypts every agenix secret and is the
      only key that can edit the server-only ones. Tar locally, then `scp`; a
      remote `cat > file` would run in nu and fail:
      ```nu
      let tmp = (mktemp -d)
      sudo tar -C / -czf $"($tmp)/intelNuc-identity.tgz" etc/ssh var/lib/agenix var/lib/tailscale var/lib/iwd
      tar -C ~ -czf $"($tmp)/intelNuc-user-identity.tgz" .ssh .local/state/syncthing/cert.pem .local/state/syncthing/key.pem
      scp $"($tmp)/intelNuc-identity.tgz" $"($tmp)/intelNuc-user-identity.tgz" P14E:
      ssh P14E "tar -tzf intelNuc-identity.tgz | lines; tar -tzf intelNuc-user-identity.tgz | lines"
      ```
      The first list has to contain `var/lib/agenix/identity.txt`.
      What each file pins: the agenix identity is intelNuc's recipient in
      `secrets/pq-recipients.nix`; the host key is in
      `modules/shared/host-keys.nix`, for offloading builds;
      `~/.ssh/id_ed25519` is in `modules/shared/ssh-keys.nix` and on GitHub,
      `~/.ssh/id_ed25519_admin` in `modules/shared/ssh-admin-keys.nix`; the
      Syncthing cert is the device ID and
      `/var/lib/tailscale` the tailnet IP, both in
      `modules/shared/syncthing-devices.nix`. Transferring them means the
      config does not change at all. There are no Secure Boot keys to save,
      they are generated on the new install.
- [ ] `nix build .#install-test -L` on P14E: the installer run in a VM
      (`hosts/recovery/INSTALL.md`, Before). Go on only if it passes
- [ ] Build and flash the stick from the same commit
      (`hosts/recovery/INSTALL.md`, Stick)

## Install (on the live stick)

`hosts/recovery/INSTALL.md`, Install, with these lines for steps 3 and 4.
The user tarball rides along for after the first boot:

```nu
scp intelNuc-identity.tgz intelNuc-user-identity.tgz nixos@<live-ip>:     # on P14E
sudo install-host intelNuc --identity ~/intelNuc-identity.tgz             # on the stick
sudo cp ~/intelNuc-user-identity.tgz /mnt/root/                           # before the reboot
```

## First boot

- [ ] Restore the user identity. Syncthing starts with the first login and
      mints a new device ID, so restart it after:
      ```nu
      sudo tar -C ~ -xzf /root/intelNuc-user-identity.tgz
      sudo chown -R kronberger:users ~/.ssh ~/.local/state/syncthing
      systemctl --user restart syncthing
      ```
- [ ] Rest of the first boot: `hosts/recovery/INSTALL.md`, First boot
- [ ] `systemctl hibernate` once, to confirm resume from `/dev/pool/swap`
- [ ] Restore the Steam library and saves from the external disk with Steam
      closed, same paths as backed up, then start it

## Secure Boot + TPM2

`hosts/recovery/INSTALL.md`, Secure Boot + TPM2.

## If the identity was lost

Use the offline copy of `/var/lib/agenix/identity.txt` if there is one: put it
in the tarball, and nothing needs re-keying.

Without it, no single machine can read every secret any more, so `agenix -r`
stops at the first file it cannot open. Re-key in parts:

- [ ] Make a new identity (`hosts/recovery/INSTALL.md`, A new identity) on
      P14E, up to the re-keying. Do that part as follows
- [ ] On P14E, in `secrets/`. It opens the workstation secrets and skips the
      rest:
      ```nu
      for f in (glob *.age | path basename) {
        try { sudo env EDITOR=: agenix -e $f -i /persist/var/lib/agenix/identity.txt } catch { print $"not readable here: ($f)" }
      }
      ```
- [ ] Commit and push that, then the same on the homeserver, in a checkout of
      that commit, with `/var/lib/agenix/identity.txt`. It opens the
      server-only ones
- [ ] `mullvad-wg-key-intelNuc.age` and `rbw-device-id-intelNuc.age` were
      readable by intelNuc alone. Make them again: a new Mullvad device, and
      `rbw register`
