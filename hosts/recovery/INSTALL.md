# Installing a host from the recovery stick

The steps every fresh install shares. Each host's own `INSTALL.md` covers
what differs (what to back up, the identity tarball, hardware checks) and
says where it slots in. The installed hosts run nu, and so does a terminal on
the stick (`hosts/recovery/configuration.nix` hands every interactive bash to
nu), so the commands here are nu.

The install itself is one command, `install-host` (`pkgs/install-host`). It
exists since the stick has no disk of its own: its `/`, the upper layer of
`/nix/store` and `/tmp` are all tmpfs, so anything big that is not explicitly
put on the target lands in RAM. On the intelNuc install that was an OOM kill,
then "No space left on device" with a 1T disk mounted. On P14E, with its
tmpfs root, the steps to avoid that had grown to a page, and four of them
went wrong by hand.

## Before: test the installer

`install-host` wipes a disk and runs a few times a year, which is how a
script rots unnoticed. So before an install, on a workstation, from the
commit the stick will be built from:

```nu
nix build .#install-test -L
```

That installs a small host onto a virtual disk with the same script, boots
it, enrolls the TPM and boots again (`tests/install-host.nix` says what it
checks and what it cannot). It is not part of `nix flake check`: it builds
and boots a system, which is wasted on every other change. A failure here is
a failure you did not have with the disk already wiped.

## Stick

Build it from the branch you are about to install, so `/nixos-config` on the
stick carries the current config:

```nu
nix build .#recovery -o result-recovery
udisksctl unmount -b /dev/sdX1
sudo dd if=(glob result-recovery/iso/*.iso | first) of=/dev/sdX bs=4M status=progress oflag=sync
```

## Install

1. [ ] Boot the stick, connect the network (`nmtui`), note the IP from `ip a`.
       Secure Boot has to be off in the firmware, the stick is not signed.
2. [ ] `sudo tailscale up` and open the login URL it prints. This puts the
       homeserver cache in reach, which holds the overlay builds (rio, niri,
       nushell) the public caches miss. Skipping it means compiling those
       on the stick. The node is ephemeral and drops off the tailnet once
       the stick is gone. Check the cache answers:
       ```nu
       curl -s http://[fd7a:115c:a1e0::35:2e61]:5001/nix-cache-info
       ```
3. [ ] Get the host's identity tarball onto the stick (the host's checklist
       says what is in it). The stick has no key another machine would
       accept, so push it from there; the stick's sshd takes the workstation
       keys on the `nixos` user:
       ```nu
       scp <host>-identity.tgz nixos@<live-ip>:
       ```
4. [ ] Install:
       ```nu
       sudo install-host <host> --identity ~/<host>-identity.tgz
       ```
       It shows the disk and asks for the host name before wiping, then
       for the new LUKS passphrase. After that it runs unattended:
       partitioning from the host's disko layout, the bind mounts of a
       tmpfs-root host, build space on the target disk, the identity,
       Secure Boot keys, the build and `nixos-install`. It ends by counting
       the store paths on the disk, and says so if the system is not there.

       `--flake <dir>` installs from a checkout instead of the stick's
       `/nixos-config`, for a fix made after the stick was flashed. Without
       `--identity` the host makes new keys, and has no secrets and no login
       password until its recipient is in `secrets/pq-recipients.nix` and
       they are re-keyed. Make the keys first instead: A new identity,
       below.

       If it fails, `/mnt` stays mounted to look around. `sudo umount -R /mnt`
       before the next try.
5. [ ] `reboot`, pull the stick. The first boot asks for the LUKS
       passphrase.

### By hand

What `install-host` does, for a host without `boot/disk-layout.nix` or a day
the script is the thing that is broken.

- Partition and mount under `/mnt`, with disko
  (`sudo disko --mode destroy,format,mount --flake /nixos-config#<host>`)
  or by hand.
- On a tmpfs-root host, bind `/nix` and `/home` from `/mnt/persist` before
  anything is installed. disko mounts filesystems, not binds:
  ```nu
  sudo mkdir -p /mnt/persist/nix /mnt/persist/home /mnt/nix /mnt/home
  sudo mount --bind /mnt/persist/nix /mnt/nix
  sudo mount --bind /mnt/persist/home /mnt/home
  ```
- Swap, if disko did not turn it on: `sudo swapon /dev/pool/swap`. spectre
  (`hosts/spectre/configuration.nix`) declares a 16G `/swapfile` instead;
  create it now and NixOS adopts it:
  ```nu
  sudo fallocate -l 16G /mnt/swapfile; sudo chmod 600 /mnt/swapfile
  sudo mkswap /mnt/swapfile; sudo swapon /mnt/swapfile
  ```
- Put the build directories on the disk. Builds land in the stick's own
  `/nix/var/nix/builds`, on the RAM-backed `/`, whatever `TMPDIR` says. On a
  tmpfs-root host the scratch directory goes under `/mnt/persist`:
  ```nu
  for d in ["/nix/var/nix/builds" "/tmp"] {
    sudo mkdir -p $"/mnt/scratch($d)" $d
    sudo mount --bind $"/mnt/scratch($d)" $d
  }
  sudo chmod 1777 /tmp      # mkdir made it root-only, and nix evaluates as you
  ```
- The identity tarball into `/mnt` (`/mnt/persist` on a tmpfs root) before
  the first boot: `sudo tar -C /mnt -xzf <host>-identity.tgz`. Without
  `var/lib/agenix/identity.txt` from it, agenix decrypts nothing.
- Install in three parts. `nixos-install --flake` fails on the workstation
  configs with "access to absolute path '/nix/store/...-source/.cargo' is
  forbidden in pure eval mode": it evaluates with the store rooted at `/mnt`,
  and the nushell build reads back a source tree it filtered during that
  evaluation, which nix then looks for in the stick's own store.
  ```nu
  let drv = (nix eval --raw "path:/nixos-config#nixosConfigurations.<host>.config.system.build.toplevel.drvPath")
  sudo nix copy --derivation --no-check-sigs --to "local?root=/mnt" $drv
  let out = (sudo nix build --store /mnt --no-link --print-out-paths --max-jobs 1 --cores 8 --extra-substituters "auto?trusted=1" $"($drv)^out")
  sudo nixos-install --system $out --no-root-passwd
  ```
  `--no-root-passwd` since userborn only creates accounts at boot: the root
  password prompt at the end fails with "cannot determine your username"
  otherwise, after the install is already complete.
- Drop the scratch space, so it does not ship with the new system:
  `sudo umount /nix/var/nix/builds /tmp`, then remove the directory.

## A new identity

For a new host, or one whose old keys are gone. A host that makes its own on
the first boot cannot decrypt its login password, and nobody can log in to
fix that. So make the keys on intelNuc before the install:

```nu
let d = (mktemp -d)
mkdir $"($d)/etc/ssh" $"($d)/var/lib/agenix"
ssh-keygen -q -t ed25519 -N "" -C root@<host> -f $"($d)/etc/ssh/ssh_host_ed25519_key"
rage-keygen --pq -o $"($d)/var/lib/agenix/identity.txt"
open $"($d)/etc/ssh/ssh_host_ed25519_key.pub"
tar --owner=0 --group=0 -C $d -czf <host>-identity.tgz etc/ssh var/lib/agenix
rm -r $d
```

- [ ] The `age1pq1...` line `rage-keygen` printed goes into
      `secrets/pq-recipients.nix`, the ssh key into
      `modules/shared/host-keys.nix`. A new host also has to be named in
      `secrets/secrets.nix`
- [ ] Re-key on intelNuc, in `secrets/`:
      `sudo agenix -r -i /var/lib/agenix/identity.txt`
- [ ] Commit, push, and build the stick from that commit
- [ ] Deploy the homeserver, which takes builds from the new host key
- [ ] Install with `--identity <host>-identity.tgz`

The host is a new device to Tailscale: log it in, and put its new address in
`modules/shared/syncthing-devices.nix`.

## First boot

- Wi-Fi: on an iwd host (intelNuc, P14E) the saved networks come with the
  identity tarball, from `/var/lib/iwd`; otherwise log in at the machine and
  connect with `impala`, which the bar opens. With NetworkManager (spectre)
  use `nmtui`, its profiles are not part of the config. Ethernet comes up on
  its own, and tailscale with it.
- rbw: a host with `secrets/rbw-device-id-<host>.age` comes up as the
  device Bitwarden already knows, so `rbw login` and `rbw sync` are all it
  takes. A host without one registers once, then stores its ID so it never
  has to again:
  ```nu
  rbw register     # API key client_id + secret: web vault, Security > Keys
  cd ~/Projects/nix/nixos/secrets    # agenix reads ./secrets.nix
  open ~/.local/share/rbw/device_id | agenix -e rbw-device-id-<host>.age
  ```
  Then `git add` it and rebuild: the plain file is swapped for the link
  (home-manager keeps the old one as a backup).
  The recipients are already in `secrets/secrets.nix` for intelNuc and P14E;
  a new host needs its line there first.
- If the `kronberger` login fails, check `systemctl status
  decrypt-user-password`: userborn creates the account from the hash it
  writes, and skips the account if it is missing.

## Secure Boot + TPM2 (lanzaboote hosts)

`install-host` made the Secure Boot keys before installing, so the boot
files are signed from the first boot. What is left is telling the firmware
and the TPM, in this order: the TPM seals against PCR 7, the Secure Boot
state, and enrolled before Secure Boot is on it seals against the wrong one.

- [ ] `sudo sbctl verify`: the bootloader and every
      `EFI/Linux/nixos-generation-*.efi` are signed. `EFI/nixos/kernel-*.efi`
      is listed as not signed and that is correct, the signed entry carries
      its hash
- [ ] `systemctl reboot --firmware-setup`, put Secure Boot into Setup Mode
      ("reset to setup mode", "clear keys"), leave it off
- [ ] `sudo sbctl status` says Setup Mode enabled, then
      `sudo sbctl enroll-keys -m`. `-m` keeps Microsoft's keys, which some
      firmware needs to boot at all
- [ ] Reboot into firmware setup, enable Secure Boot; `sbctl status` after
      boot says Secure Boot enabled
- [ ] `sudo enroll-tpm`. It refuses with Secure Boot off, and when the
      unlock is not being measured (`boot/secureboot-tpm.nix` has the why)
- [ ] Reboot: no passphrase prompt. Keep the passphrase, it is the fallback
      after firmware updates change PCR 7
