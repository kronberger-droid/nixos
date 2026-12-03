{
  pkgs,
  lib,
  inputs,
  modulesPath,
  ...
}: {
  imports = [
    (modulesPath + "/installer/cd-dvd/installation-cd-graphical-base.nix")
    # Same keyd remaps as the workstations. Was a verbatim copy of that
    # module here, which is how the two would have drifted.
    ../../modules/system/desktop/keyd.nix
    # Substituters and keys, so `nixos-install --flake /nixos-config#<host>`
    # from the live system pulls niri, rio and nushell from the caches
    # instead of building them on a USB stick.
    ../../modules/system/core/nix-caches.nix
  ];

  # ISO image settings
  image = {
    fileName = lib.mkForce "nixos-recovery.iso";
  };
  isoImage = {
    volumeID = lib.mkForce "NIXOS_RECOVERY";
    # Include the flake for reinstallation. `inputs.self` is the flake's own
    # source as nix fetched it: tracked files only. `../..` was the raw
    # directory, which baked whatever sat in the working tree at build time
    # (untracked scratch, `result` links, .claude/worktrees) into an image
    # meant to be handed around.
    contents = [
      {
        source = inputs.self;
        target = "/nixos-config";
      }
    ];
  };

  # SSH into the live system with the usual workstation keys, so a rescue
  # can be driven from another machine instead of the console. The installer
  # profile already enables sshd, with PermitRootLogin "yes" as a mkDefault;
  # what this block changes is turning that root login off, disabling
  # passwords, and putting the keys on the `nixos` live user, which has
  # passwordless sudo. Reachable over the tailnet too once `tailscale up` has
  # run (below); keys only either way.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
  users.users.nixos.openssh.authorizedKeys.keys =
    builtins.attrValues (import ../../modules/shared/ssh-keys.nix);

  # Use sway as the graphical environment
  programs.sway = {
    enable = true;
    wrapperFeatures.gtk = true;
    extraPackages = with pkgs; [
      foot
      dmenu
      grim
      slurp
      wl-clipboard
      brightnessctl
    ];
  };

  # Auto-login to sway for the nixos live user
  services.greetd = {
    enable = true;
    settings.default_session = {
      command = "${pkgs.sway}/bin/sway";
      user = "nixos";
    };
  };

  # Minimal sway config via environment file
  environment.etc."sway/config".text = ''
    # Minimal recovery sway config
    set $mod Mod4
    set $term foot
    set $menu dmenu_path | dmenu | xargs swaymsg exec --

    # Terminal & launcher
    bindsym $mod+Return exec $term
    bindsym $mod+d exec $menu
    bindsym $mod+Shift+q kill
    bindsym $mod+Shift+c reload
    bindsym $mod+Shift+e exec swaynag -t warning -m 'Exit sway?' -B 'Yes' 'swaymsg exit'

    # Navigation (vim-style)
    bindsym $mod+h focus left
    bindsym $mod+j focus down
    bindsym $mod+k focus up
    bindsym $mod+l focus right

    bindsym $mod+Shift+h move left
    bindsym $mod+Shift+j move down
    bindsym $mod+Shift+k move up
    bindsym $mod+Shift+l move right

    # Workspaces
    bindsym $mod+1 workspace 1
    bindsym $mod+2 workspace 2
    bindsym $mod+3 workspace 3
    bindsym $mod+4 workspace 4
    bindsym $mod+5 workspace 5
    bindsym $mod+Shift+1 move container to workspace 1
    bindsym $mod+Shift+2 move container to workspace 2
    bindsym $mod+Shift+3 move container to workspace 3
    bindsym $mod+Shift+4 move container to workspace 4
    bindsym $mod+Shift+5 move container to workspace 5

    # Layout
    bindsym $mod+b splith
    bindsym $mod+v splitv
    bindsym $mod+f fullscreen toggle
    bindsym $mod+space floating toggle
    bindsym $mod+Shift+space focus mode_toggle

    # Resize mode
    mode "resize" {
      bindsym h resize shrink width 10px
      bindsym j resize grow height 10px
      bindsym k resize shrink height 10px
      bindsym l resize grow width 10px
      bindsym Return mode "default"
      bindsym Escape mode "default"
    }
    bindsym $mod+r mode "resize"

    # Screenshots
    bindsym $mod+Shift+s exec grim -g "$(slurp)" - | wl-copy

    # Appearance
    default_border pixel 2
    gaps inner 4
    font pango:monospace 10

    # Status bar
    bar {
      position top
      status_command while date +'%Y-%m-%d %H:%M:%S'; do sleep 1; done
      colors {
        statusline #ffffff
        background #323232
      }
    }

    # Float gparted
    for_window [instance="gpartedbin"] floating enable

    # Auto-start terminal
    exec foot
  '';

  # Shell — nushell + helix as default
  programs.bash.interactiveShellInit = ''
    if [[ $(${pkgs.procps}/bin/ps --no-header --pid=$PPID --format=comm) != "nu" && -z ''${BASH_EXECUTION_STRING} ]]; then
      shopt -s expand_aliases
      exec ${pkgs.nushell}/bin/nu
    fi
  '';

  environment.variables.EDITOR = "hx";

  # Packages — disk tools, networking, recovery essentials
  environment.systemPackages = with pkgs; [
    # Editor & shell
    helix
    nushell

    # Secure Boot + TPM: both laptops are lanzaboote with TPM-unlocked LUKS
    # (modules/profiles/secureboot-laptop.nix), so a broken enrollment or a
    # failed TPM unlock is exactly the rescue this image exists for.
    sbctl
    tpm2-tools
    tpm2-tss

    # The installer for a host of this flake, disko included:
    #   sudo install-host <host> --identity <tarball>
    (pkgs.callPackage ../../pkgs/install-host {})

    # disko alone, to partition a disk from the flake on this stick by hand:
    #   disko --mode destroy,format,mount --flake /nixos-config#<host>
    # Taken from the flake input rather than nixpkgs, so the CLI and the
    # module schema in /nixos-config are always the same disko.
    inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko

    # Disk management (GUI)
    gparted

    # Disk management (CLI)
    parted
    gptfdisk # gdisk, sgdisk, cgdisk
    dosfstools
    e2fsprogs
    btrfs-progs
    xfsprogs
    ntfs3g
    lvm2
    mdadm
    cryptsetup

    # Disk imaging & recovery
    ddrescue
    testdisk # includes photorec

    # Disk health
    smartmontools
    hdparm

    # Filesystem tools
    fuse3
    squashfsTools

    # Networking — diagnostics & transfer
    wget
    curl
    git
    rsync
    openssh
    nmap
    tcpdump
    iperf3
    dig
    whois
    traceroute
    ethtool
    iw # wireless config
    wireguard-tools

    # System info & monitoring
    pciutils
    usbutils
    lshw
    htop
    btop
    lsof
    strace

    # NixOS installation
    nixos-install-tools

    # Clipboard for sway
    wl-clipboard
  ];

  # Enable networking for downloads during install
  # (wireless.enable is already set by the base installer module)
  networking.networkmanager.enable = true;

  # The homeserver cache (nix-caches.nix) is a tailnet address, and it holds
  # the overlay builds the public caches miss. Without it an install compiles
  # rio and friends on the target, which is what OOM-killed and tmpfs-filled
  # the intelNuc install. In-memory state makes the node ephemeral: each boot
  # of the stick logs in afresh and drops off the tailnet once it goes away.
  services.tailscale = {
    enable = true;
    extraDaemonFlags = ["--state=mem:"];
  };

  # Hardware support — broad driver coverage for recovery
  hardware.enableAllFirmware = true;

  nixpkgs.config.allowUnfree = true;

  nix.settings.experimental-features = ["nix-command" "flakes"];
}
