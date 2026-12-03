# intelNuc install checklist

Disk layout is declarative (`modules/system/boot/disk-layout.nix`), so there is
no manual partitioning and no UUIDs to copy back. This config only boots on a
disk that disko has formatted: do not rebuild the old install from it.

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
- [ ] Machine identity, to P14E rather than the external disk, since the
      host key decrypts every agenix secret. Tar locally, then `scp`; a
      remote `cat > file` would run in nu and fail:
      ```nu
      let tmp = (mktemp -d)
      sudo tar -C / -czf $"($tmp)/intelNuc-identity.tgz" etc/ssh var/lib/tailscale
      tar -C ~ -czf $"($tmp)/intelNuc-user-identity.tgz" .ssh .local/state/syncthing/cert.pem .local/state/syncthing/key.pem
      scp $"($tmp)/intelNuc-identity.tgz" $"($tmp)/intelNuc-user-identity.tgz" P14E:
      ssh P14E "ls intelNuc-*.tgz; tar -tzf intelNuc-user-identity.tgz | lines"
      ```
      What each file pins: the host key is intelNuc's recipient in
      `secrets/secrets.nix`; `~/.ssh/id_ed25519` is in `modules/shared/ssh-keys.nix`
      and on GitHub; the Syncthing cert is the device ID and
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

## If the host key was lost

- [ ] Put the new `/etc/ssh/ssh_host_ed25519_key.pub` into `secrets/secrets.nix`
      and run `agenix -r` on spectre or P14E. They can open every workstation
      secret, but not the server-only ones (encrypted to homeserver + intelNuc
      only, see `secrets.nix`): those re-key as root on the homeserver with its
      host key (`agenix -r -i /etc/ssh/ssh_host_ed25519_key`)
